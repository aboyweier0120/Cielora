import 'platform_keys.dart';

/// 插件音源的通用曲目标识。
///
/// 底座原有的 [Song] 模型带着酷狗专属字段（`hash` / `album_audio_id`），
/// 插件拿不到这些字段，因此插件侧统一用 [TrackRef] 表达一首歌：
/// 谁给的（[sourceId]）、来自哪个平台（[platform]）、平台内的 id（[songId]）。
///
/// 本文件刻意不 import 任何模型，避免与 `music_models.dart` 形成循环依赖；
/// `Song` 侧的桥接由 `music_models.dart` 单向依赖本文件完成。
class TrackRef {
  const TrackRef({
    required this.sourceId,
    required this.platform,
    required this.songId,
    required this.title,
    required this.artist,
    this.album,
    this.coverUrl,
    this.duration,
    this.qualities = const <Quality>{},
    this.extra = const <String, dynamic>{},
  });

  /// 提供这条结果的插件 id。
  final String sourceId;

  /// 平台标识。
  final PlatformKey platform;

  /// 平台内的歌曲 id（插件自己认得的那个 id）。
  final String songId;

  final String title;
  final String artist;
  final String? album;
  final String? coverUrl;
  final Duration? duration;

  /// 该条结果声称支持的音质。
  final Set<Quality> qualities;

  /// 插件自行附加的字段（例如某些平台需要额外 token），透传不解析。
  final Map<String, dynamic> extra;

  /// 用于跨源去重的指纹：忽略大小写、括号补充说明、空白与标点。
  String get fingerprint => '${_normalize(title)}|${_normalize(artist)}';

  /// 同一首歌在同一平台内是否指向同一条记录。
  bool samePlatformTrack(TrackRef other) =>
      platform == other.platform && songId == other.songId;

  /// 平台内的最高可用音质。
  Quality? get bestQuality {
    if (qualities.isEmpty) return null;
    return qualities.reduce((a, b) => a.rank >= b.rank ? a : b);
  }

  TrackRef copyWith({
    String? sourceId,
    PlatformKey? platform,
    String? songId,
    String? title,
    String? artist,
    String? album,
    String? coverUrl,
    Duration? duration,
    Set<Quality>? qualities,
    Map<String, dynamic>? extra,
  }) {
    return TrackRef(
      sourceId: sourceId ?? this.sourceId,
      platform: platform ?? this.platform,
      songId: songId ?? this.songId,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      coverUrl: coverUrl ?? this.coverUrl,
      duration: duration ?? this.duration,
      qualities: qualities ?? this.qualities,
      extra: extra ?? this.extra,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'sourceId': sourceId,
    'platform': platform.key,
    'songId': songId,
    'title': title,
    'artist': artist,
    if (album != null) 'album': album,
    if (coverUrl != null) 'coverUrl': coverUrl,
    if (duration != null) 'durationMs': duration!.inMilliseconds,
    if (qualities.isNotEmpty)
      'qualities': qualities.map((q) => q.key).toList(growable: false),
    if (extra.isNotEmpty) 'extra': extra,
  };

  factory TrackRef.fromJson(Map<String, dynamic> json) {
    final platform =
        PlatformKey.tryParse(json['platform']) ?? PlatformKey.local;
    return TrackRef(
      sourceId: (json['sourceId'] ?? '').toString(),
      platform: platform,
      songId: (json['songId'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      artist: (json['artist'] ?? '').toString(),
      album: json['album']?.toString(),
      coverUrl: json['coverUrl']?.toString(),
      duration: _parseDuration(json['durationMs'] ?? json['duration']),
      qualities: Quality.parseAll(json['qualities']),
      extra: json['extra'] is Map
          ? Map<String, dynamic>.from(json['extra'] as Map)
          : const <String, dynamic>{},
    );
  }

  static Duration? _parseDuration(Object? raw) {
    if (raw == null) return null;
    if (raw is int) {
      // 约定：>= 100000 视为毫秒，否则视为秒。
      return Duration(milliseconds: raw >= 100000 ? raw : raw * 1000);
    }
    if (raw is double) {
      return Duration(milliseconds: (raw * 1000).round());
    }
    final text = raw.toString().trim();
    if (text.isEmpty) return null;
    final number = int.tryParse(text);
    if (number != null) {
      return Duration(milliseconds: number >= 100000 ? number : number * 1000);
    }
    final parts = text.split(':');
    if (parts.length >= 2) {
      final minutes = int.tryParse(parts[0]) ?? 0;
      final seconds = double.tryParse(parts[1]) ?? 0;
      return Duration(milliseconds: ((minutes * 60 + seconds) * 1000).round());
    }
    return null;
  }

  static String _normalize(String input) {
    var text = input.toLowerCase();
    // 去掉 (Live) /（伴奏）/【Remix】 这类括号补充
    text = text.replaceAll(RegExp(r'[\(（\[【].*?[\)）\]】]'), '');
    // 去掉空白与常见标点
    text = text.replaceAll(RegExp(r'''[\s\-_·,，.。!！?？\'"“”‘’、/\\]+'''), '');
    return text;
  }

  @override
  String toString() =>
      'TrackRef(${platform.key}:$songId $title - $artist @$sourceId)';
}
