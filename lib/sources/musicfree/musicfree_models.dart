/// MusicFree 插件协议 ↔ Cielora 内部模型的映射。
///
/// 协议来自 MusicFree 的公开类型定义（`types/music.d.ts` / `plugin.d.ts`）：
/// - `MusicItem { platform, id, title, artist, album, artwork, duration, qualities?, alias? }`
/// - `SearchResult { isEnd?, data: MusicItem[] }`
/// - `MediaSource { url, headers?, userAgent?, quality?, size? }`
/// - `QualityKey = 'low' | 'standard' | 'high' | 'super'`
///
/// 这里不引入任何第三方模型，全部手工转换，避免和 MusicFree 的 GPL 代码产生纠葛。
library;

import '../music_source.dart';
import '../platform_keys.dart';
import '../source_collection.dart';
import '../track_ref.dart';

/// MusicFree 插件 `platform` 字段常见的取值，映射到 Cielora 的平台枚举。
const Map<String, PlatformKey> kMusicFreePlatforms = <String, PlatformKey>{
  'kw': PlatformKey.kw,
  'kuwo': PlatformKey.kw,
  'kg': PlatformKey.kg,
  'kugou': PlatformKey.kg,
  'tx': PlatformKey.tx,
  'qq': PlatformKey.tx,
  'qqmusic': PlatformKey.tx,
  'wy': PlatformKey.wy,
  'netease': PlatformKey.wy,
  'neteasecloudmusic': PlatformKey.wy,
  'mg': PlatformKey.mg,
  'migu': PlatformKey.mg,
  'sd': PlatformKey.sd,
  'soda': PlatformKey.sd,
  // 社区插件里常见直接写中文平台名
  '汽水': PlatformKey.sd,
  '汽水音乐': PlatformKey.sd,
  '网易': PlatformKey.wy,
  '网易云': PlatformKey.wy,
  '网易云音乐': PlatformKey.wy,
  'QQ': PlatformKey.tx,
  'QQ音乐': PlatformKey.tx,
  'qq音乐': PlatformKey.tx,
  '酷狗': PlatformKey.kg,
  '酷我': PlatformKey.kw,
  '咪咕': PlatformKey.mg,
  'local': PlatformKey.local,
};

/// 把插件自报的平台串映射成枚举。认不出来的一律当 [PlatformKey.other]，
/// 原始串保留在 `TrackRef.extra['mfPlatform']` 里，不会丢信息。
PlatformKey platformForMf(Object? raw) {
  final key = raw?.toString().trim().toLowerCase() ?? '';
  if (key.isEmpty) return PlatformKey.other;
  return kMusicFreePlatforms[key] ??
      PlatformKey.tryParse(key) ??
      PlatformKey.other;
}

/// 单个音质 → MusicFree 的 QualityKey。
String mfQualityFor(Quality quality) => switch (quality) {
  Quality.q128 => 'low',
  Quality.q320 => 'high',
  Quality.flac => 'super',
  Quality.flac24bit => 'super',
};

/// MusicFree 的 QualityKey → Cielora 音质。
Quality? qualityForMf(Object? raw) {
  final key = raw?.toString().trim().toLowerCase() ?? '';
  return switch (key) {
    'low' || '128k' || '128' => Quality.q128,
    'standard' || '192k' || '192' => Quality.q320,
    'high' || '320k' || '320' => Quality.q320,
    'super' || 'flac' || 'lossless' => Quality.flac,
    'flac24bit' || 'hires' || 'hi-res' => Quality.flac24bit,
    _ => null,
  };
}

/// 插件 json 里的音质列表 → 音质集合。
Set<Quality> qualitiesFromMf(Object? raw) {
  final result = <Quality>{};
  if (raw is Iterable) {
    for (final item in raw) {
      final quality = qualityForMf(item);
      if (quality != null) result.add(quality);
    }
  } else {
    final single = qualityForMf(raw);
    if (single != null) result.add(single);
  }
  return result;
}

/// 把 `MusicItem` 转成 [TrackRef]。
///
/// [raw] 原样塞进 `extra['mfItem']`：取链（getMediaSource）和取歌词都要求把
/// 原始对象再传回插件，自己重新拼必然出错（各插件额外字段五花八门）。
TrackRef trackFromMfItem(
  Map<String, dynamic> raw, {
  required String sourceId,
  required Set<Quality> fallbackQualities,
  String? fallbackPlatform,
}) {
  final platformRaw = raw['platform']?.toString() ?? '';
  final qualities = qualitiesFromMf(raw['qualities']);
  final durationRaw = raw['duration'];
  // 榜单/歌单接口返回的条目经常缺 platform 字段，插件自己取链时会读它，
  // 缺了就走错分支（实测汽水插件会直接抛「后端返回异常」）。用插件自述的
  // 平台串回填，保证回传给 getMediaSource 的 item 结构完整。
  final item = <String, dynamic>{...raw};
  if (platformRaw.isEmpty &&
      fallbackPlatform != null &&
      fallbackPlatform.isNotEmpty) {
    item['platform'] = fallbackPlatform;
  }
  return TrackRef(
    sourceId: sourceId,
    platform: platformForMf(
      platformRaw.isEmpty ? fallbackPlatform : platformRaw,
    ),
    songId: (raw['id'] ?? '').toString(),
    title: (raw['title'] ?? '').toString(),
    artist: (raw['artist'] ?? '').toString(),
    album: raw['album']?.toString(),
    // 只认 `artwork` 会漏掉一大半插件：实测榜单/歌单详情返回的条目里
    // 封面字段是 `coverImg` / `picUrl` / `img` 的都有，于是整页行封面全灰。
    // 集合条目那边早就用 `_coverOf` 挨个试，曲目这边漏了同一份兜底。
    coverUrl: _coverOf(raw),
    duration: _durationFrom(durationRaw),
    qualities: qualities.isEmpty ? fallbackQualities : qualities,
    extra: <String, dynamic>{
      'mfItem': item,
      if (platformRaw.isNotEmpty) 'mfPlatform': platformRaw,
      if (raw['alias'] != null) 'mfAlias': raw['alias'],
    },
  );
}

/// 从 [TrackRef] 取回原始 `MusicItem`。缺失时用基础字段兜底拼一个。
Map<String, dynamic> mfItemFromTrack(TrackRef track) {
  final raw = track.extra['mfItem'];
  if (raw is Map) return Map<String, dynamic>.from(raw);
  return <String, dynamic>{
    'platform': track.extra['mfPlatform'] ?? track.platform.key,
    'id': track.songId,
    'title': track.title,
    'artist': track.artist,
    if (track.album != null) 'album': track.album,
    if (track.coverUrl != null) 'artwork': track.coverUrl,
    if (track.duration != null) 'duration': track.duration!.inMilliseconds,
  };
}

Duration? _durationFrom(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    final value = raw.toInt();
    if (value <= 0) return null;
    // MusicFree 里 duration 一般是毫秒；小于 100000 的按秒兜底。
    return Duration(milliseconds: value >= 100000 ? value : value * 1000);
  }
  return Duration(seconds: int.tryParse(raw.toString()) ?? 0);
}

/// 解析 `search()` 的返回。
///
/// 协议要求 `{ data, isEnd }`，但社区里不少插件直接返回数组，两种都接。
({List<TrackRef> tracks, bool hasMore}) parseMfSearchResult(
  Object? raw, {
  required String sourceId,
  required Set<Quality> fallbackQualities,
  String? fallbackPlatform,
}) {
  List<dynamic> data = const <dynamic>[];
  var isEnd = true;
  if (raw is List) {
    data = raw;
  } else if (raw is Map) {
    final list = raw['data'] ?? raw['list'] ?? raw['songs'];
    if (list is List) data = list;
    isEnd = raw['isEnd'] != false;
  }

  final tracks = <TrackRef>[];
  for (final item in data) {
    if (item is! Map) continue;
    final map = Map<String, dynamic>.from(item);
    if ((map['id'] ?? '').toString().isEmpty) continue;
    tracks.add(
      trackFromMfItem(
        map,
        sourceId: sourceId,
        fallbackQualities: fallbackQualities,
        fallbackPlatform: fallbackPlatform,
      ),
    );
  }
  return (tracks: tracks, hasMore: !isEnd);
}

/// 解析 `getMediaSource()` 的返回。
ResolvedUrl? parseMfMediaSource(Object? raw, Quality quality) {
  String? url;
  Map<String, String> headers = const <String, String>{};
  if (raw is String) {
    url = raw;
  } else if (raw is Map) {
    url = raw['url']?.toString();
    final rawHeaders = raw['headers'];
    if (rawHeaders is Map) {
      headers = <String, String>{
        for (final entry in rawHeaders.entries)
          if (entry.value != null) '${entry.key}': '${entry.value}',
      };
    }
    final userAgent = raw['userAgent']?.toString();
    if (userAgent != null &&
        userAgent.isNotEmpty &&
        !headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      headers = <String, String>{...headers, 'User-Agent': userAgent};
    }
  }
  if (url == null || url.trim().isEmpty) return null;
  return ResolvedUrl(url: url.trim(), quality: quality, headers: headers);
}

/// 解析 `getLyric()` 的返回。
LyricPayload? parseMfLyric(Object? raw) {
  if (raw == null) return null;
  if (raw is String) {
    return raw.trim().isEmpty ? null : LyricPayload(lrc: raw);
  }
  if (raw is Map) {
    final lrc = raw['rawLrc']?.toString() ?? raw['lrc']?.toString();
    final translation = raw['translation']?.toString();
    final roma = raw['romanization']?.toString() ?? raw['roma']?.toString();
    final payload = LyricPayload(
      lrc: lrc,
      translation: translation,
      roma: roma,
    );
    return payload.isEmpty ? null : payload;
  }
  return null;
}

/// 插件方法缺失（例如只实现了搜索没实现歌词）时统一成「不支持」而不是「报错」。
SourceFailure mfUnsupported(String method, {String? sourceId}) => SourceFailure(
  SourceFailureKind.unsupportedPlatform,
  '该音源未实现 $method',
  sourceId: sourceId,
);

// ---------------------------------------------------------------- 集合类解析

/// 集合条目里各插件用的封面字段名不统一，挨个试。
String? _coverOf(Map<String, dynamic> raw) {
  for (final key in const <String>[
    'artwork',
    'coverImg',
    'coverUrl',
    'cover',
    'picUrl',
    'img',
    'image',
    'avatar',
  ]) {
    final value = raw[key]?.toString();
    if (value != null && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

/// 解析 `getTopLists()` / `getRecommendSheetTags()` 这类「分组 + 条目」的返回。
///
/// 兼容三种形态：
/// - `[{title, data: [...]}]`（协议标准）
/// - `{data: [{title, data: [...]}]}`
/// - `[{id, title}]`（没有分组）
List<SourceCollectionGroup> parseMfCollectionGroups(
  Object? raw, {
  required String sourceId,
  required SourceCollectionKind kind,
}) {
  Object? body = raw;
  if (body is Map) {
    body = body['data'] ?? body['list'] ?? body['groups'];
  }
  if (body is! List) return const <SourceCollectionGroup>[];

  // 没有 title/data 的分组结构时，整体当成一组
  final hasGroups = body.any(
    (item) => item is Map && item['data'] is List && item['title'] != null,
  );

  if (!hasGroups) {
    final items = <SourceCollection>[];
    for (final item in body) {
      final map = SourceCollection.asMap(item);
      if (map == null) continue;
      final id = (map['id'] ?? map['listId'] ?? '').toString();
      if (id.isEmpty) continue;
      items.add(_collectionFromMap(map, sourceId: sourceId, kind: kind));
    }
    if (items.isEmpty) return const <SourceCollectionGroup>[];
    return <SourceCollectionGroup>[
      SourceCollectionGroup(title: '', items: items),
    ];
  }

  final groups = <SourceCollectionGroup>[];
  for (final group in body) {
    if (group is! Map) continue;
    final title = group['title']?.toString() ?? '';
    final list = group['data'];
    if (list is! List) continue;
    final items = <SourceCollection>[];
    for (final item in list) {
      final map = SourceCollection.asMap(item);
      if (map == null) continue;
      final id = (map['id'] ?? map['listId'] ?? '').toString();
      if (id.isEmpty) continue;
      items.add(_collectionFromMap(map, sourceId: sourceId, kind: kind));
    }
    if (items.isNotEmpty) {
      groups.add(SourceCollectionGroup(title: title, items: items));
    }
  }
  return groups;
}

SourceCollection _collectionFromMap(
  Map<String, dynamic> map, {
  required String sourceId,
  required SourceCollectionKind kind,
}) {
  return SourceCollection(
    id: (map['id'] ?? map['listId'] ?? '').toString(),
    title: (map['title'] ?? map['name'] ?? '').toString(),
    kind: kind,
    sourceId: sourceId,
    description: map['description']?.toString() ?? map['desc']?.toString(),
    coverUrl: _coverOf(map),
    subtitle: map['artist']?.toString() ?? map['period']?.toString(),
    raw: map,
  );
}

/// 解析歌单列表（`getRecommendSheetsByTag` / 搜索 `sheet` 的返回）。
List<SourceCollection> parseMfCollections(
  Object? raw, {
  required String sourceId,
  required SourceCollectionKind kind,
}) {
  Object? body = raw;
  if (body is Map) {
    body = body['data'] ?? body['list'] ?? body['sheets'];
  }
  if (body is! List) return const <SourceCollection>[];

  final items = <SourceCollection>[];
  for (final item in body) {
    final map = SourceCollection.asMap(item);
    if (map == null) continue;
    final id = (map['id'] ?? map['sheetId'] ?? '').toString();
    if (id.isEmpty) continue;
    items.add(_collectionFromMap(map, sourceId: sourceId, kind: kind));
  }
  return items;
}

/// 解析集合详情（`getTopListDetail` / `getMusicSheetInfo` / `getArtistWorks` …）。
///
/// 曲目列表字段各插件不统一：`musicList` / `data` / `songs` / `list` 都见过。
TrackPage? parseMfTrackPage(
  Object? raw, {
  required String sourceId,
  required Set<Quality> fallbackQualities,
  String? fallbackPlatform,
}) {
  if (raw == null) return null;

  Object? body = raw;
  String? name;
  String? coverUrl;
  String? description;
  var hasMore = false;

  if (body is Map) {
    final map = Map<String, dynamic>.from(body);
    name = map['title']?.toString() ?? map['name']?.toString();
    coverUrl = _coverOf(map);
    description = map['description']?.toString();
    hasMore = map['isEnd'] == false;

    final list =
        map['musicList'] ??
        map['data'] ??
        map['songs'] ??
        map['list'] ??
        map['works'];
    if (list is Map) {
      // 有些插件把曲目再包一层 {data: [...]}
      body = list['data'] ?? list['list'] ?? const <Object?>[];
    } else {
      body = list ?? const <Object?>[];
    }
  }

  if (body is! List) return null;

  final tracks = <TrackRef>[];
  for (final item in body) {
    final map = SourceCollection.asMap(item);
    if (map == null) continue;
    if ((map['id'] ?? '').toString().isEmpty) continue;
    // 歌手里嵌的专辑项会被当成曲目，这里只要带 title 的条目
    if ((map['title'] ?? '').toString().isEmpty) continue;
    tracks.add(
      trackFromMfItem(
        map,
        sourceId: sourceId,
        fallbackQualities: fallbackQualities,
        fallbackPlatform: fallbackPlatform,
      ),
    );
  }

  return TrackPage(
    tracks: tracks,
    name: name,
    coverUrl: coverUrl,
    description: description,
    hasMore: hasMore,
  );
}
