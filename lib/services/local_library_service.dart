import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/library_doc.dart';
import '../models/music_models.dart';

/// 本地收藏（红心）与本地歌单存储。
///
/// 口径（PRD §4.7）：红心**只写本地**，云端「我喜欢」完全不碰；
/// 登录后云端那一份只读合并进展示，取消收藏只删本地这一条。
/// 因此这里除了「收藏了哪些」，还要记一份「本地取消过的 key」，
/// 否则用户取消掉一首云端也有的歌，下次合并又会被云端那条顶回来。
///
/// 存储结构（2026-12-30 起）：单个 key `local_library_v2`，内容见
/// `lib/models/library_doc.dart`——带 `schemaVersion` / `deviceId`，每条带
/// `updatedAt` + `deviceId` + `deleted`。旧的三个裸 key 只读、不删、不再写，
/// 首次启动时自动迁移过来（只补不覆盖）。
///
/// 对外 API 与迁移前完全一致，界面层不需要改。
class LocalLibraryService extends ChangeNotifier {
  LocalLibraryService._();

  static final LocalLibraryService instance = LocalLibraryService._();

  /// 新结构（唯一写入目标）。
  static const keyV2 = 'local_library_v2';

  /// 旧结构三个 key：只读迁移，保留不删（等 v2 稳定后另开清理任务）。
  static const _legacyLikedKey = 'local_liked_songs';
  static const _legacyUnlikedKey = 'local_unliked_keys';
  static const _legacyPlaylistsKey = 'local_playlists';

  /// 收藏顺序 = 最近收藏在前。
  final List<Song> _likedSongs = <Song>[];
  final Set<String> _likedKeys = <String>{};
  final Set<String> _unlikedKeys = <String>{};

  /// 本地歌单：顺序 = 创建时间倒序（最新在前）。
  final List<LocalPlaylist> _playlists = <LocalPlaylist>[];

  /// —— 同步所需的元信息（不进 UI） ——
  /// 收藏条目与建议时间：key -> updatedAt。
  final Map<String, int> _likedAt = <String, int>{};
  final Map<String, int> _unlikedAt = <String, int>{};
  final Map<String, int> _playlistAt = <String, int>{};

  /// 歌单内歌曲的更新时间：playlistId -> (key -> updatedAt)。
  final Map<String, Map<String, int>> _songAt = <String, Map<String, int>>{};

  /// 条目"最后是谁改的"：同步合并要求胜出条目保留自己的 deviceId，
  /// 否则同一台机器每次 `buildDoc()` 都把它改成本机号，另一台设备就会
  /// 每轮同步都把它算成"更新"，形成永远收敛不了的假更新。
  final Map<String, String> _likedDev = <String, String>{};
  final Map<String, String> _unlikedDev = <String, String>{};
  final Map<String, String> _playlistDev = <String, String>{};
  final Map<String, Map<String, String>> _songDev =
      <String, Map<String, String>>{};

  /// 墓碑：已删除的歌单 / 歌单内已移除的歌。
  final List<PlaylistEntry> _deletedPlaylists = <PlaylistEntry>[];
  final Map<String, List<SongEntry>> _songTombs = <String, List<SongEntry>>{};

  String _deviceId = '';

  bool _loaded = false;
  Future<void>? _loading;
  Future<void>? _writeChain;

  /// 本机一次性生成的设备号（跨设备同步用来打破时间戳相同的情况）。
  String get deviceId => _deviceId;

  /// 本地已加载完成（UI 可用的前提）。
  Future<void> get ready => ensureLoaded();

  bool get isLoaded => _loaded;

  int get likedCount => _likedSongs.length;

  /// —— 墓碑与体积观测（只读，给诊断页显示用）——
  ///
  /// 2026-12-30 收口口径（审计 A-3 本阶段不做清理）：墓碑是删除的传播凭据，
  /// 现在**一律不清理**，但要在诊断页看得见它的增长，等触发条件到了再动手。
  /// 这三个 getter 只数数，不参与任何合并/清理逻辑。
  int get playlistTombstoneCount => _deletedPlaylists.length;

  int get songTombstoneCount =>
      _songTombs.values.fold<int>(0, (sum, tombs) => sum + tombs.length);

  /// 本地"取消过收藏"的记录（key 级墓碑，别被当成"还收藏着"）。
  int get unlikedRecordCount => _unlikedKeys.length;

  /// 当前 v2 文档编码后的字节数（同步文件的主体；不含 `app` / `exportedAt`）。
  ///
  /// 用它观察 C-1 触发线 1（大 JSON 塞在 prefs 里）：每切一次歌/收藏一首，
  /// 整个 key 都要重写一遍，体积就是那份成本。
  int get libraryPayloadBytes =>
      utf8.encode(jsonEncode(buildDoc().toJson())).length;

  List<Song> get likedSongs => List<Song>.unmodifiable(_likedSongs);

  Set<String> get unlikedKeys => Set<String>.unmodifiable(_unlikedKeys);

  static String keyOf(Song song) {
    final source = song.source.name;
    final hash = song.hash.trim().toLowerCase();
    if (hash.isNotEmpty) return '$source|$hash';
    return '$source|id:${song.id}';
  }

  bool isLiked(Song song) => isKeyLiked(keyOf(song));

  /// 云端那条是否被用户在本地明确取消过（合并展示时要跳过）。
  bool isLocallyUnliked(Song song) => isKeyUnliked(keyOf(song));

  bool isKeyLiked(String key) => _likedKeys.contains(key);

  bool isKeyUnliked(String key) => _unlikedKeys.contains(key);

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    final pending = _loading;
    if (pending != null) return pending;
    final future = _load();
    _loading = future;
    return future;
  }

  Future<void> _load() async {
    var migratedFromLegacy = false;
    var needRewrite = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final doc = LibraryDoc.tryDecode(prefs.getString(keyV2));
      if (doc != null) {
        _adoptDoc(doc);
        if (_deviceId.isEmpty) {
          _deviceId = _newDeviceId();
          needRewrite = true;
        }
      } else {
        // 读不到 v2：优先尝试旧三个 key（首次升级路径）。
        migratedFromLegacy = _loadLegacy(prefs);
        if (_deviceId.isEmpty) _deviceId = _newDeviceId();
        needRewrite = migratedFromLegacy || prefs.getString(keyV2) != null;
      }
    } catch (_) {
      // 存储损坏时退回「空收藏」，不要阻塞启动。
      if (_deviceId.isEmpty) _deviceId = _newDeviceId();
    } finally {
      _loaded = true;
      _loading = null;
      notifyListeners();
    }
    if (needRewrite) {
      // 迁移结果立刻落盘；失败不影响本次会话可用，下次启动会再试。
      try {
        await _persist();
      } catch (_) {}
    }
  }

  /// 返回是否读到了旧数据（决定是否需要立刻写 v2）。
  bool _loadLegacy(SharedPreferences prefs) {
    var found = false;
    final now = DateTime.now().millisecondsSinceEpoch;

    final rawLiked = prefs.getString(_legacyLikedKey);
    if (rawLiked != null) {
      found = true;
      try {
        final list = jsonDecode(rawLiked);
        if (list is List) {
          for (final item in list) {
            if (item is! Map) continue;
            final map = Map<String, dynamic>.from(item);
            final song = Song.fromCache(map);
            if (song.hash.isEmpty && song.id.isEmpty) continue;
            final key = keyOf(song);
            if (_likedKeys.add(key)) {
              _likedSongs.add(song);
              _likedAt[key] = now;
            }
          }
        }
      } catch (_) {}
    }

    final rawUnliked = prefs.getString(_legacyUnlikedKey);
    if (rawUnliked != null) {
      found = true;
      try {
        final list = jsonDecode(rawUnliked);
        if (list is List) {
          for (final item in list.whereType<String>()) {
            if (_unlikedKeys.add(item)) _unlikedAt[item] = now;
          }
        }
      } catch (_) {}
    }

    final rawPlaylists = prefs.getString(_legacyPlaylistsKey);
    if (rawPlaylists != null) {
      found = true;
      try {
        final list = jsonDecode(rawPlaylists);
        if (list is List) {
          for (final item in list) {
            if (item is! Map) continue;
            final playlist = LocalPlaylist.fromCache(
              Map<String, dynamic>.from(item),
            );
            if (playlist.id.isEmpty) continue;
            _playlists.add(playlist);
            _playlistAt[playlist.id] = now;
            final at = <String, int>{};
            for (final song in playlist.songs) {
              at[keyOf(song)] = now;
            }
            _songAt[playlist.id] = at;
          }
        }
      } catch (_) {}
    }
    return found;
  }

  void _adoptDoc(LibraryDoc doc) {
    _deviceId = doc.deviceId;

    for (final entry in doc.liked) {
      if (entry.deleted || entry.song == null) continue;
      final song = Song.fromCache(entry.song!);
      if (song.hash.isEmpty && song.id.isEmpty) continue;
      final key = entry.key.isEmpty ? keyOf(song) : entry.key;
      if (_likedKeys.add(key)) {
        _likedSongs.add(song);
        _likedAt[key] = entry.updatedAt;
        _likedDev[key] = entry.deviceId;
      }
    }

    for (final entry in doc.unliked) {
      if (entry.deleted) continue;
      if (_unlikedKeys.add(entry.key)) {
        _unlikedAt[entry.key] = entry.updatedAt;
        _unlikedDev[entry.key] = entry.deviceId;
      }
    }

    for (final entry in doc.playlists) {
      if (entry.deleted) {
        _deletedPlaylists.add(entry);
        continue;
      }
      final songs = <Song>[];
      final at = <String, int>{};
      final dev = <String, String>{};
      final tombs = <SongEntry>[];
      for (final songEntry in entry.songs) {
        if (songEntry.deleted) {
          tombs.add(songEntry);
          continue;
        }
        if (songEntry.song == null) continue;
        final song = Song.fromCache(songEntry.song!);
        if (song.hash.isEmpty && song.id.isEmpty) continue;
        songs.add(song);
        final songKey = songEntry.key.isEmpty ? keyOf(song) : songEntry.key;
        at[songKey] = songEntry.updatedAt;
        dev[songKey] = songEntry.deviceId;
      }
      _playlists.add(
        LocalPlaylist(
          id: entry.id,
          name: entry.name,
          createdAtMs: entry.createdAtMs,
          songs: songs,
        ),
      );
      _playlistAt[entry.id] = entry.updatedAt;
      _playlistDev[entry.id] = entry.deviceId;
      _songAt[entry.id] = at;
      _songDev[entry.id] = dev;
      if (tombs.isNotEmpty) _songTombs[entry.id] = tombs;
    }
  }

  static String _newDeviceId() {
    final random = Random.secure().nextInt(0xFFFFFF);
    return 'dev_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}'
        '_${random.toRadixString(36)}';
  }

  /// 当前本地库的完整文档快照（跨设备同步直接用它，别在同步层重新拼）。
  LibraryDoc buildDoc() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final liked = <SongEntry>[
      for (final song in _likedSongs)
        SongEntry(
          key: keyOf(song),
          updatedAt: _likedAt[keyOf(song)] ?? now,
          deviceId: _likedDev[keyOf(song)] ?? _deviceId,
          song: song.toCache(),
        ),
    ];
    final unliked = <KeyEntry>[
      for (final key in _unlikedKeys)
        KeyEntry(
          key: key,
          updatedAt: _unlikedAt[key] ?? now,
          deviceId: _unlikedDev[key] ?? _deviceId,
        ),
    ];
    final playlists = <PlaylistEntry>[
      for (final playlist in _playlists)
        PlaylistEntry(
          id: playlist.id,
          name: playlist.name,
          createdAtMs: playlist.createdAtMs,
          updatedAt: _playlistAt[playlist.id] ?? playlist.createdAtMs,
          deviceId: _playlistDev[playlist.id] ?? _deviceId,
          songs: <SongEntry>[
            for (final song in playlist.songs)
              SongEntry(
                key: keyOf(song),
                updatedAt:
                    _songAt[playlist.id]?[keyOf(song)] ??
                    playlist.createdAtMs,
                deviceId:
                    _songDev[playlist.id]?[keyOf(song)] ?? _deviceId,
                song: song.toCache(),
              ),
            ...?_songTombs[playlist.id],
          ],
        ),
      ..._deletedPlaylists,
    ];
    return LibraryDoc(
      deviceId: _deviceId,
      updatedAt: now,
      liked: liked,
      unliked: unliked,
      playlists: playlists,
    );
  }

  /// 切换收藏，返回切换后的状态（true = 已收藏）。
  Future<bool> toggle(Song song) async {
    await ensureLoaded();
    final key = keyOf(song);
    final now = DateTime.now().millisecondsSinceEpoch;
    final liked = !_likedKeys.contains(key);
    if (liked) {
      _likedSongs.removeWhere((item) => keyOf(item) == key);
      _likedSongs.insert(0, song);
      _likedKeys.add(key);
      _likedAt[key] = now;
      _likedDev[key] = _deviceId;
      if (_unlikedKeys.remove(key)) {
        _unlikedAt.remove(key);
        _unlikedDev.remove(key);
      }
    } else {
      _likedSongs.removeWhere((item) => keyOf(item) == key);
      _likedKeys.remove(key);
      _likedAt.remove(key);
      _likedDev.remove(key);
      _unlikedKeys.add(key);
      _unlikedAt[key] = now;
      _unlikedDev[key] = _deviceId;
    }
    notifyListeners();
    try {
      await _persist();
    } catch (_) {
      // 落盘失败就把内存状态回滚，避免界面显示已收藏但重启后消失。
      if (liked) {
        _likedKeys.remove(key);
        _likedAt.remove(key);
        _likedDev.remove(key);
        _likedSongs.removeWhere((item) => keyOf(item) == key);
      } else {
        _likedKeys.add(key);
        _likedAt[key] = now;
        _likedDev[key] = _deviceId;
        _unlikedKeys.remove(key);
        _unlikedAt.remove(key);
        _unlikedDev.remove(key);
      }
      notifyListeners();
      rethrow;
    }
    return liked;
  }

  /// 把合并结果整体应用回本地库（批 2 的 `applyMerged`）。
  ///
  /// 只在用户确认过预览之后调用；内部是"整体替换内存 → 落盘"，
  /// 不做增量写，避免合并结果与内存状态出现半更新。
  Future<void> applyMerged(LibraryDoc doc) async {
    await ensureLoaded();
    _likedSongs.clear();
    _likedKeys.clear();
    _unlikedKeys.clear();
    _playlists.clear();
    _likedAt.clear();
    _unlikedAt.clear();
    _playlistAt.clear();
    _songAt.clear();
    _likedDev.clear();
    _unlikedDev.clear();
    _playlistDev.clear();
    _songDev.clear();
    _deletedPlaylists.clear();
    _songTombs.clear();
    if (doc.deviceId.isNotEmpty && _deviceId.isEmpty) {
      _deviceId = doc.deviceId;
    }
    _adoptDoc(doc);
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() {
    final prev = _writeChain;
    final next = prev == null
        ? Future<void>.sync(_writeNow)
        : prev.then((_) => _writeNow(), onError: (_) => _writeNow());
    final tail = next.catchError((Object _) {});
    _writeChain = tail;
    tail.whenComplete(() {
      if (identical(_writeChain, tail)) _writeChain = null;
    });
    return next;
  }

  Future<void> _writeNow() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = buildDoc().encode();
    final previous = prefs.getString(keyV2);
    try {
      if (!await prefs.setString(keyV2, encoded)) {
        throw StateError('无法保存本地数据');
      }
    } catch (_) {
      // 写入被拒绝时把进程内缓存还原，避免内存与真实落盘状态脱节。
      try {
        if (previous == null) {
          await prefs.remove(keyV2);
        } else {
          await prefs.setString(keyV2, previous);
        }
      } catch (_) {}
      rethrow;
    }
  }

  // ---------------- 本地歌单 ----------------

  List<LocalPlaylist> get playlists => List<LocalPlaylist>.unmodifiable(
    List<LocalPlaylist>.of(_playlists)
      ..sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs)),
  );

  LocalPlaylist? playlistById(String id) {
    for (final playlist in _playlists) {
      if (playlist.id == id) return playlist;
    }
    return null;
  }

  /// 新建歌单，可同时带入一批歌；同名不合并（用户自己起的名自己认）。
  Future<LocalPlaylist> createPlaylist(
    String name, {
    List<Song> songs = const <Song>[],
  }) async {
    await ensureLoaded();
    final now = DateTime.now();
    final playlist = LocalPlaylist(
      id: 'lp_${now.microsecondsSinceEpoch}',
      name: name.trim().isEmpty ? '未命名歌单' : name.trim(),
      createdAtMs: now.millisecondsSinceEpoch,
      songs: <Song>[],
    );
    _addSongs(playlist, songs);
    _playlists.add(playlist);
    _playlistAt[playlist.id] = now.millisecondsSinceEpoch;
    _playlistDev[playlist.id] = _deviceId;
    notifyListeners();
    await _persist();
    return playlist;
  }

  /// 往本地歌单里加歌（按「音源 + hash」去重），返回真正新增的条数。
  Future<int> addSongsToPlaylist(String id, List<Song> songs) async {
    await ensureLoaded();
    final playlist = playlistById(id);
    if (playlist == null) throw StateError('歌单不存在，可能已被删除');
    final added = _addSongs(playlist, songs);
    if (added > 0) {
      _touchPlaylist(playlist);
      notifyListeners();
      await _persist();
    }
    return added;
  }

  Future<void> removeSongFromPlaylist(String id, Song song) async {
    await ensureLoaded();
    final playlist = playlistById(id);
    if (playlist == null) return;
    final key = keyOf(song);
    final before = playlist.songs.length;
    final removed = playlist.songs.firstWhere(
      (item) => keyOf(item) == key,
      orElse: () => song,
    );
    playlist.songs.removeWhere((item) => keyOf(item) == key);
    if (playlist.songs.length == before) return;
    // 未收藏过的歌也要留下墓碑，否则同步后会被别的设备带回来。
    _tombstoneSong(playlist.id, key, removed);
    _touchPlaylist(playlist);
    notifyListeners();
    await _persist();
  }

  Future<void> renamePlaylist(String id, String name) async {
    await ensureLoaded();
    final playlist = playlistById(id);
    if (playlist == null) return;
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed == playlist.name) return;
    playlist.name = trimmed;
    _touchPlaylist(playlist);
    notifyListeners();
    await _persist();
  }

  Future<void> deletePlaylist(String id) async {
    await ensureLoaded();
    final playlist = playlistById(id);
    if (playlist == null) return;
    _playlists.remove(playlist);
    _playlistAt.remove(id);
    _songAt.remove(id);
    _playlistDev.remove(id);
    _songDev.remove(id);
    final tombs = _songTombs.remove(id);
    _deletedPlaylists.add(
      PlaylistEntry(
        id: id,
        name: playlist.name,
        createdAtMs: playlist.createdAtMs,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        deviceId: _deviceId,
        deleted: true,
        songs: tombs,
      ),
    );
    notifyListeners();
    await _persist();
  }

  int _addSongs(LocalPlaylist playlist, List<Song> songs) {
    final existing = <String>{for (final song in playlist.songs) keyOf(song)};
    final now = DateTime.now().millisecondsSinceEpoch;
    final at = _songAt.putIfAbsent(playlist.id, () => <String, int>{});
    final dev = _songDev.putIfAbsent(playlist.id, () => <String, String>{});
    var added = 0;
    for (final song in songs) {
      final key = keyOf(song);
      if (existing.add(key)) {
        playlist.songs.add(song);
        at[key] = now;
        dev[key] = _deviceId;
        added++;
      }
    }
    return added;
  }

  void _touchPlaylist(LocalPlaylist playlist) {
    _playlistAt[playlist.id] = DateTime.now().millisecondsSinceEpoch;
    _playlistDev[playlist.id] = _deviceId;
  }

  void _tombstoneSong(String playlistId, String key, Song song) {
    final tombs = _songTombs.putIfAbsent(playlistId, () => <SongEntry>[]);
    tombs.removeWhere((entry) => entry.key == key);
    tombs.add(
      SongEntry(
        key: key,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        deviceId: _deviceId,
        deleted: true,
      ),
    );
    _songAt[playlistId]?.remove(key);
    _songDev[playlistId]?.remove(key);
  }
}

/// 本地歌单：只存在本机，不写任何云端。
class LocalPlaylist {
  LocalPlaylist({
    required this.id,
    required this.name,
    required this.createdAtMs,
    required this.songs,
  });

  final String id;
  String name;
  final int createdAtMs;
  final List<Song> songs;

  int get songCount => songs.length;

  String? get coverUrl => songs.isEmpty ? null : songs.first.coverUrl;

  Map<String, dynamic> toCache() => {
    'id': id,
    'name': name,
    'createdAtMs': createdAtMs,
    'songs': [for (final song in songs) song.toCache()],
  };

  factory LocalPlaylist.fromCache(Map<String, dynamic> json) {
    final rawSongs = json['songs'];
    final songs = <Song>[];
    if (rawSongs is List) {
      for (final item in rawSongs) {
        if (item is! Map) continue;
        songs.add(Song.fromCache(Map<String, dynamic>.from(item)));
      }
    }
    return LocalPlaylist(
      id: (json['id'] as String?)?.trim() ?? '',
      name: (json['name'] as String?)?.trim() ?? '未命名歌单',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      songs: songs,
    );
  }
}
