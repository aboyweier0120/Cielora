import 'dart:convert';

/// 本地库 v2 的数据结构（2026-12-30 定稿）。
///
/// 为什么要版本号：旧的三个裸 key（`local_liked_songs` / `local_unliked_keys`
/// / `local_playlists`）没有结构版本，加字段就没法迁移，而项目刚做过一次
/// 数据目录搬迁，用户数据已经落在新目录里，不能再冒第二次"看不见"的风险。
///
/// 为什么每条都要 `updatedAt` + `deviceId` + `deleted`：
/// 跨设备同步时，删除也必须能传播出去。只把条目从列表里抹掉的话，
/// 另一台设备同步上来会把它带回来（"删掉的歌自己复活"）。
/// 所以删除写的是墓碑（`deleted: true`），靠时间戳 + 设备号决定谁赢。
///
/// 这个文件同时供"本地库落盘"和"同步文件"复用：同步文件和本地库同构，
/// 只是多 `app` / `exportedAt` 两个字段，序列化同一个类两次即可，不要写两套。
const int kLibrarySchemaVersion = 1;

/// 同步文件里 `app` 字段的固定值，用于识别"这是 Cielora 的同步文件"。
const String kLibraryAppTag = 'cielora';

/// 收藏 / 取消收藏 / 歌单内歌曲共用的条目接口。
///
/// 合并（`lib/services/library_merge.dart`）只关心这四项元信息，
/// 不关心 `song` 内容，所以抽一个接口让三类条目共用同一套比较规则。
abstract class LibraryEntry {
  String get key;
  int get updatedAt;
  String get deviceId;
  bool get deleted;
}

/// 收藏 / 取消收藏 / 歌单内歌曲共用的条目。
class SongEntry implements LibraryEntry {
  SongEntry({
    required this.key,
    required this.updatedAt,
    required this.deviceId,
    this.deleted = false,
    this.song,
  });

  /// `音源|hash小写`，与 [LocalLibraryService.keyOf] 同一套规则。
  final String key;
  final int updatedAt;
  final String deviceId;
  final bool deleted;

  /// `Song.toCache()` 的原始 map；墓碑条目没有歌曲内容（`deleted: true` 时为 null）。
  final Map<String, dynamic>? song;

  SongEntry copyWith({bool? deleted, int? updatedAt}) => SongEntry(
    key: key,
    updatedAt: updatedAt ?? this.updatedAt,
    deviceId: deviceId,
    deleted: deleted ?? this.deleted,
    song: song,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'key': key,
    'updatedAt': updatedAt,
    'deviceId': deviceId,
    if (deleted) 'deleted': true,
    if (song != null) 'song': song,
  };

  factory SongEntry.fromJson(Map<String, dynamic> json) {
    final rawSong = json['song'];
    return SongEntry(
      key: (json['key'] as String?)?.trim() ?? '',
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      deviceId: (json['deviceId'] as String?)?.trim() ?? '',
      deleted: json['deleted'] == true,
      song: rawSong is Map
          ? Map<String, dynamic>.from(rawSong)
          : null,
    );
  }
}

/// 取消过收藏的 key（没有歌曲内容，只有 key 与元信息）。
class KeyEntry implements LibraryEntry {
  KeyEntry({
    required this.key,
    required this.updatedAt,
    required this.deviceId,
    this.deleted = false,
  });

  final String key;
  final int updatedAt;
  final String deviceId;
  final bool deleted;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'key': key,
    'updatedAt': updatedAt,
    'deviceId': deviceId,
    if (deleted) 'deleted': true,
  };

  factory KeyEntry.fromJson(Map<String, dynamic> json) => KeyEntry(
    key: (json['key'] as String?)?.trim() ?? '',
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    deviceId: (json['deviceId'] as String?)?.trim() ?? '',
    deleted: json['deleted'] == true,
  );
}

/// 一个本地歌单；`songs` 里允许出现墓碑条目。
class PlaylistEntry {
  PlaylistEntry({
    required this.id,
    required this.name,
    required this.createdAtMs,
    required this.updatedAt,
    required this.deviceId,
    this.deleted = false,
    List<SongEntry>? songs,
  }) : songs = songs ?? <SongEntry>[];

  final String id;
  String name;
  final int createdAtMs;
  int updatedAt;
  final String deviceId;
  bool deleted;
  final List<SongEntry> songs;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'createdAtMs': createdAtMs,
    'updatedAt': updatedAt,
    'deviceId': deviceId,
    if (deleted) 'deleted': true,
    'songs': <Map<String, dynamic>>[for (final song in songs) song.toJson()],
  };

  factory PlaylistEntry.fromJson(Map<String, dynamic> json) {
    final rawSongs = json['songs'];
    return PlaylistEntry(
      id: (json['id'] as String?)?.trim() ?? '',
      name: (json['name'] as String?)?.trim() ?? '未命名歌单',
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      deviceId: (json['deviceId'] as String?)?.trim() ?? '',
      deleted: json['deleted'] == true,
      songs: rawSongs is List
          ? <SongEntry>[
              for (final item in rawSongs)
                if (item is Map)
                  SongEntry.fromJson(Map<String, dynamic>.from(item)),
            ]
          : <SongEntry>[],
    );
  }
}

/// 本地库 / 同步文件的完整文档。
class LibraryDoc {
  LibraryDoc({
    required this.deviceId,
    required this.updatedAt,
    List<SongEntry>? liked,
    List<KeyEntry>? unliked,
    List<PlaylistEntry>? playlists,
    this.schemaVersion = kLibrarySchemaVersion,
  }) : liked = liked ?? <SongEntry>[],
       unliked = unliked ?? <KeyEntry>[],
       playlists = playlists ?? <PlaylistEntry>[];

  final int schemaVersion;
  String deviceId;
  int updatedAt;
  final List<SongEntry> liked;
  final List<KeyEntry> unliked;
  final List<PlaylistEntry> playlists;

  bool get isEmpty =>
      liked.isEmpty && unliked.isEmpty && playlists.isEmpty;

  /// 本地库落盘格式（即 `local_library_v2` 这个 key 的值）。
  Map<String, dynamic> toJson() => <String, dynamic>{
    'schemaVersion': schemaVersion,
    'deviceId': deviceId,
    'updatedAt': updatedAt,
    'liked': <Map<String, dynamic>>[for (final e in liked) e.toJson()],
    'unliked': <Map<String, dynamic>>[for (final e in unliked) e.toJson()],
    'playlists': <Map<String, dynamic>>[
      for (final e in playlists) e.toJson(),
    ],
  };

  /// 同步文件格式：与 [toJson] 同构，多 `app` 与 `exportedAt`。
  Map<String, dynamic> toSyncJson({required int exportedAt}) =>
      <String, dynamic>{
        'app': kLibraryAppTag,
        ...toJson(),
        'exportedAt': exportedAt,
      };

  String encode() => jsonEncode(toJson());

  factory LibraryDoc.fromJson(Map<String, dynamic> json) {
    List<T> parseList<T>(
      Object? raw,
      T Function(Map<String, dynamic>) convert,
    ) {
      if (raw is! List) return <T>[];
      return <T>[
        for (final item in raw)
          if (item is Map) convert(Map<String, dynamic>.from(item)),
      ];
    }

    return LibraryDoc(
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ??
          kLibrarySchemaVersion,
      deviceId: (json['deviceId'] as String?)?.trim() ?? '',
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      liked: parseList(json['liked'], SongEntry.fromJson),
      unliked: parseList(json['unliked'], KeyEntry.fromJson),
      playlists: parseList(json['playlists'], PlaylistEntry.fromJson),
    );
  }

  /// 解析失败返回 null（调用方按"没有 v2 数据"处理，不要覆盖用户数据）。
  static LibraryDoc? tryDecode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return LibraryDoc.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }
}
