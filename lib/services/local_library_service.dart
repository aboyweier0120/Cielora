import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/music_models.dart';

/// 本地收藏（红心）存储。
///
/// 口径（PRD §4.7）：红心**只写本地**，云端「我喜欢」完全不碰；
/// 登录后云端那一份只读合并进展示，取消收藏只删本地这一条。
/// 因此这里除了「收藏了哪些」，还要记一份「本地取消过的 key」，
/// 否则用户取消掉一首云端也有的歌，下次合并又会被云端那条顶回来。
///
/// key 由「音源 + hash（为空时退回 id）」组成，同音源同一首才算同一首；
/// 不同音源提供同一首歌时各存一条，避免误删别人家的收藏。
class LocalLibraryService extends ChangeNotifier {
  LocalLibraryService._();

  static final LocalLibraryService instance = LocalLibraryService._();

  static const _likedKey = 'local_liked_songs';
  static const _unlikedKey = 'local_unliked_keys';
  static const _playlistsKey = 'local_playlists';

  /// 收藏顺序 = 最近收藏在前。
  final List<Song> _likedSongs = <Song>[];
  final Set<String> _likedKeys = <String>{};
  final Set<String> _unlikedKeys = <String>{};

  /// 本地歌单：顺序 = 创建时间倒序（最新在前）。
  final List<LocalPlaylist> _playlists = <LocalPlaylist>[];

  bool _loaded = false;
  Future<void>? _loading;
  Future<void>? _writeChain;

  /// 本地已加载完成（UI 可用的前提）。
  Future<void> get ready => ensureLoaded();

  bool get isLoaded => _loaded;

  int get likedCount => _likedSongs.length;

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
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawLiked = prefs.getString(_likedKey);
      if (rawLiked != null) {
        final list = jsonDecode(rawLiked);
        if (list is List) {
          for (final item in list) {
            if (item is! Map) continue;
            final map = Map<String, dynamic>.from(item);
            final song = Song.fromCache(map);
            if (song.hash.isEmpty && song.id.isEmpty) continue;
            final key = keyOf(song);
            if (_likedKeys.add(key)) _likedSongs.add(song);
          }
        }
      }
      final rawUnliked = prefs.getString(_unlikedKey);
      if (rawUnliked != null) {
        final list = jsonDecode(rawUnliked);
        if (list is List) {
          _unlikedKeys.addAll(list.whereType<String>());
        }
      }
      final rawPlaylists = prefs.getString(_playlistsKey);
      if (rawPlaylists != null) {
        final list = jsonDecode(rawPlaylists);
        if (list is List) {
          for (final item in list) {
            if (item is! Map) continue;
            final playlist = LocalPlaylist.fromCache(
              Map<String, dynamic>.from(item),
            );
            if (playlist.id.isNotEmpty) _playlists.add(playlist);
          }
        }
      }
    } catch (_) {
      // 存储损坏时退回「空收藏」，不要阻塞启动。
    } finally {
      _loaded = true;
      _loading = null;
      notifyListeners();
    }
  }

  /// 切换收藏，返回切换后的状态（true = 已收藏）。
  Future<bool> toggle(Song song) async {
    await ensureLoaded();
    final key = keyOf(song);
    final liked = !_likedKeys.contains(key);
    if (liked) {
      _likedSongs.removeWhere((item) => keyOf(item) == key);
      _likedSongs.insert(0, song);
      _likedKeys.add(key);
      _unlikedKeys.remove(key);
    } else {
      _likedSongs.removeWhere((item) => keyOf(item) == key);
      _likedKeys.remove(key);
      _unlikedKeys.add(key);
    }
    notifyListeners();
    try {
      await _persist();
    } catch (_) {
      // 落盘失败就把内存状态回滚，避免界面显示已收藏但重启后消失。
      if (liked) {
        _likedKeys.remove(key);
        _likedSongs.removeWhere((item) => keyOf(item) == key);
      } else {
        _likedKeys.add(key);
        _unlikedKeys.remove(key);
      }
      notifyListeners();
      rethrow;
    }
    return liked;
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
    final liked = jsonEncode([for (final song in _likedSongs) song.toCache()]);
    final unliked = jsonEncode(_unlikedKeys.toList(growable: false));
    final playlists = jsonEncode([
      for (final playlist in _playlists) playlist.toCache(),
    ]);
    final okLiked = await prefs.setString(_likedKey, liked);
    final okUnliked = await prefs.setString(_unlikedKey, unliked);
    final okPlaylists = await prefs.setString(_playlistsKey, playlists);
    if (!okLiked || !okUnliked || !okPlaylists) {
      throw StateError('无法保存本地收藏');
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
    playlist.songs.removeWhere((item) => keyOf(item) == key);
    if (playlist.songs.length == before) return;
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
    notifyListeners();
    await _persist();
  }

  Future<void> deletePlaylist(String id) async {
    await ensureLoaded();
    final before = _playlists.length;
    _playlists.removeWhere((item) => item.id == id);
    if (_playlists.length == before) return;
    notifyListeners();
    await _persist();
  }

  int _addSongs(LocalPlaylist playlist, List<Song> songs) {
    final existing = <String>{for (final song in playlist.songs) keyOf(song)};
    var added = 0;
    for (final song in songs) {
      final key = keyOf(song);
      if (existing.add(key)) {
        playlist.songs.add(song);
        added++;
      }
    }
    return added;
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
