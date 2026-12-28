import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import 'music_source.dart';
import 'lx/lx_source.dart';
import 'lx/lx_store.dart';
import 'musicfree/musicfree_source.dart';
import 'platform_keys.dart';
import 'plugin_manifest.dart';
import 'source_collection.dart';
import 'source_flavor.dart';
import 'source_settings.dart';
import 'source_store.dart';
import 'track_ref.dart';

/// 一次聚合搜索的结果。
class AggregatedSearch {
  const AggregatedSearch({
    required this.tracks,
    required this.byPlatform,
    required this.failures,
    required this.duplicates,
  });

  /// 去重合并后的曲目（多源同曲只保留一条，音质取并集）。
  final List<TrackRef> tracks;

  /// 按平台分组的原始结果。
  final Map<PlatformKey, List<TrackRef>> byPlatform;

  /// 各源失败原因，用于界面提示「哪些源没响应」。
  final List<SourceFailure> failures;

  /// 被去重掉的其他源同曲，用于「换源播放」。
  final Map<String, List<TrackRef>> duplicates;

  bool get isEmpty => tracks.isEmpty;

  static const AggregatedSearch empty = AggregatedSearch(
    tracks: <TrackRef>[],
    byPlatform: <PlatformKey, List<TrackRef>>{},
    failures: <SourceFailure>[],
    duplicates: <String, List<TrackRef>>{},
  );
}

/// 音源聚合层：负责多源并发、去重合并、取链兜底与直链缓存。
///
/// 上层只跟它打交道，不需要知道装了几个插件、哪个插件坏了。
class SourceManager {
  SourceManager({
    required SourceStore store,
    LxSourceStore? lxStore,
    Dio? dio,
    String? pluginStorageRoot,
    this.onLog,
  }) : _store = store,
       _lxStore = lxStore,
       _dio = dio ?? defaultDio(),
       _pluginStorageRoot = pluginStorageRoot;

  /// 插件自带的榜单 / 歌单接口偶尔会返回编码乱掉的页面，统一走一份宽松的 Dio。
  static Dio defaultDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 12),
        followRedirects: true,
        maxRedirects: 5,
        headers: <String, dynamic>{
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36',
        },
        validateStatus: (status) => status != null && status < 500,
        responseType: ResponseType.plain,
      ),
    );
  }

  /// 插件自身打的日志转发到这里（接到应用日志里，方便用户排查）。
  final void Function(String level, String message)? onLog;

  final SourceStore _store;
  final LxSourceStore? _lxStore;
  final Dio _dio;

  /// 插件私有存储的根目录（每个插件一个 JSON 文件）。
  ///
  /// 传 null 时退化为系统临时目录，只适合测试；正式运行由
  /// [SourceRuntime] 传入应用支持目录。
  final String? _pluginStorageRoot;

  final Map<String, MusicSource> _sources = <String, MusicSource>{};

  /// 被判为「非音乐」的源 id 集合。
  ///
  /// 这些源仍然会实例化（设置页要能对它们点「检测」），但**不参与搜索、榜单、
  /// 发现页和跨平台取链**——DJ 串烧、电台、听书类插件既搜不到歌又取不到地址，
  /// 混在候选里只会拖慢搜索、把结果搞乱。
  final Set<String> _nonMusicIds = <String>{};

  /// 真正参与业务（搜索/榜单/取链候选）的源。
  Iterable<MusicSource> get _musicSources =>
      _sources.values.where((s) => !_nonMusicIds.contains(s.id));

  /// 洛雪取链源：只在 MusicFree 取不到地址时兜底，不参与搜索与榜单。
  final List<LxSource> _lxSources = <LxSource>[];

  List<LxSource> get lxSources => List<LxSource>.unmodifiable(_lxSources);

  /// 取链兜底是否可用（设置页/播放页据此给不同的失败提示）。
  bool get hasLxFallback => _lxSources.any((s) => s.isReady);

  List<InstalledPlugin> _installed = const <InstalledPlugin>[];

  /// 直链缓存：直链有时效，缓存要短。
  final Map<String, _CachedUrl> _urlCache = <String, _CachedUrl>{};
  static const Duration _urlTtl = Duration(minutes: 4);

  /// 跨平台兜底的总预算：播放请求前面已经等过一轮，这里不能再无限等。
  static const Duration crossPlatformTimeout = Duration(seconds: 10);

  /// 单源超时，避免一个坏源拖慢整个搜索。
  static const Duration _sourceTimeout = Duration(seconds: 15);

  List<MusicSource> get sources => _musicSources.toList(growable: false);

  /// 含非音乐源在内的全部实例（设置页检测、平台标签回填用）。
  List<MusicSource> get allSources => _sources.values.toList(growable: false);

  List<InstalledPlugin> get installed => _installed;

  /// 用户在「线路首选音源」里指定的平台→插件映射。
  SourceRouting? _routing;

  void applyRouting(SourceRouting? routing) => _routing = routing;

  /// 某个平台可用的源，按「用户指定的首选 → 插件顺序」排好。
  List<MusicSource> orderedSourcesFor(PlatformKey platform) {
    final ready = _musicSources
        .where(
          (source) => source.isReady && source.platforms.contains(platform),
        )
        .toList(growable: false);
    final preferredId = _routing?.preferredFor(platform.key);
    if (preferredId == null) return ready;
    final index = ready.indexWhere((source) => source.id == preferredId);
    if (index <= 0) return ready;
    return <MusicSource>[
      ready[index],
      for (final source in ready)
        if (source.id != preferredId) source,
    ];
  }

  /// 各平台当前可用的音质。
  Map<PlatformKey, Set<Quality>> get coverage {
    final result = <PlatformKey, Set<Quality>>{};
    for (final source in _musicSources) {
      if (!source.isReady) continue;
      for (final platform in source.platforms) {
        result
            .putIfAbsent(platform, () => <Quality>{})
            .addAll(source.qualities);
      }
    }
    return result;
  }

  /// 重新加载插件列表并实例化音源。
  Future<void> reload() async {
    await disposeAll();
    _installed = _store.load();
    await SourceFlavorClassifier.load();
    _nonMusicIds.clear();

    for (final plugin in _installed) {
      if (!plugin.enabled) continue;
      final flavor = SourceFlavorClassifier.of(plugin.manifest);
      if (flavor.flavor == SourceFlavor.nonMusic) {
        // 记下但不当业务源。仍在下面实例化，设置页「检测」才点得动。
        _nonMusicIds.add(plugin.id);
      }
      final source = _instantiate(plugin.manifest);
      if (source == null) continue;
      try {
        await source.init().timeout(_sourceTimeout);
        _sources[source.id] = source;
      } on SourceFailure {
        await source.dispose();
      } catch (_) {
        await source.dispose();
      }
    }

    // LX 取链源：脚本体量小、启动快，串行初始化，失败的跳过不影响 MusicFree。
    _lxSources.clear();
    final lxStore = _lxStore;
    if (lxStore != null) {
      for (final record in lxStore.load()) {
        if (!record.enabled) continue;
        final lx = LxSource(
          id: record.id,
          script: record.script,
          sourceUrl: record.sourceUrl,
          storagePath: LxSource.defaultStoragePath(
            _pluginStorageRoot ?? Directory.systemTemp.path,
            record.id,
          ),
          onLog: onLog == null
              ? null
              : (level, message) => onLog!(level, '[LX] $message'),
        );
        try {
          await lx.init().timeout(_sourceTimeout);
          _lxSources.add(lx);
        } catch (error) {
          onLog?.call('warn', 'LX 源 ${record.id} 初始化失败：$error');
          await lx.dispose();
        }
      }
    }
  }

  MusicSource? _instantiate(PluginManifest manifest) {
    switch (manifest.type) {
      case SourceType.musicFree:
        final script = manifest.config['script'];
        final scriptUrl = manifest.config['scriptUrl']?.toString();
        return MusicFreeSource(
          manifest: manifest,
          script: script is String ? script : '',
          scriptUrl: scriptUrl,
          storageRoot: _pluginStorageRoot ?? Directory.systemTemp.path,
          onLog: onLog == null
              ? null
              : (level, message) =>
                    onLog!(level, '[${manifest.name}] $message'),
        );
      case SourceType.lxScript:
        // 洛雪脚本运行时在 M2 接入：先只做取址兜底，不参与搜索。
        return null;
    }
  }

  Future<void> disposeAll() async {
    for (final source in _sources.values) {
      await source.dispose();
    }
    _sources.clear();
    for (final lx in _lxSources) {
      await lx.dispose();
    }
    _lxSources.clear();
    _urlCache.clear();
  }

  // ---------------------------------------------------------------- 搜索

  /// 指定单个插件的单曲搜索。
  ///
  /// 搜索结果页是「选一个音源看它的结果」，不是混排，所以这里按 sourceId 直派。
  Future<SearchResult> searchInSource(
    String sourceId,
    String keyword, {
    int page = 1,
    int limit = 30,
  }) async {
    final source = _sources[sourceId];
    if (source == null || !source.isReady) {
      throw SourceFailure(
        SourceFailureKind.notReady,
        '这个音源还没准备好',
        sourceId: sourceId,
      );
    }
    final platform = source.platforms.isEmpty
        ? PlatformKey.kw
        : source.platforms.first;
    return source
        .search(platform, keyword.trim(), page: page, limit: limit)
        .timeout(_sourceTimeout);
  }

  /// 指定单个插件的集合类搜索（专辑 / 歌手 / 歌单）。
  Future<List<SourceCollection>> searchCollectionsInSource(
    String sourceId,
    SourceSearchScope scope,
    String keyword, {
    int page = 1,
  }) async {
    final source = _sources[sourceId];
    if (source == null || !source.isReady) {
      throw SourceFailure(
        SourceFailureKind.notReady,
        '这个音源还没准备好',
        sourceId: sourceId,
      );
    }
    return source
        .searchCollections(scope, keyword.trim(), page: page)
        .timeout(_sourceTimeout);
  }

  /// 多源并发搜索 + 去重合并。
  ///
  /// [platforms] 为空表示所有可用平台。
  Future<AggregatedSearch> search(
    String keyword, {
    Set<PlatformKey>? platforms,
    int page = 1,
    int limit = 30,
  }) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return AggregatedSearch.empty;

    final tasks = <Future<SearchResult>>[];
    final taskMeta = <_SearchTask>[];

    for (final source in _musicSources) {
      if (!source.isReady) continue;
      for (final platform in source.platforms) {
        if (platforms != null && !platforms.contains(platform)) continue;
        taskMeta.add(_SearchTask(source, platform));
        tasks.add(
          source
              .search(platform, trimmed, page: page, limit: limit)
              .timeout(_sourceTimeout),
        );
      }
    }

    if (tasks.isEmpty) {
      return const AggregatedSearch(
        tracks: <TrackRef>[],
        byPlatform: <PlatformKey, List<TrackRef>>{},
        failures: <SourceFailure>[
          SourceFailure(SourceFailureKind.notReady, '还没有可用的音源插件'),
        ],
        duplicates: <String, List<TrackRef>>{},
      );
    }

    final failures = <SourceFailure>[];
    final raw = <TrackRef>[];
    final results = await Future.wait(
      tasks.map((task) async {
        try {
          return await task;
        } catch (error) {
          failures.add(_asFailure(error));
          return null;
        }
      }),
    );

    for (final result in results) {
      if (result == null) continue;
      raw.addAll(result.tracks);
    }

    return _merge(raw, failures);
  }

  /// 去重：同指纹只保留音质最高 / 优先级最前的一条，音质取并集。
  AggregatedSearch _merge(List<TrackRef> raw, List<SourceFailure> failures) {
    final byPlatform = <PlatformKey, List<TrackRef>>{};
    final kept = <String, TrackRef>{};
    final order = <String>[];
    final duplicates = <String, List<TrackRef>>{};

    for (final track in raw) {
      byPlatform.putIfAbsent(track.platform, () => <TrackRef>[]).add(track);

      final key = '${track.platform.key}:${track.fingerprint}';
      final existing = kept[key];
      if (existing == null) {
        kept[key] = track;
        order.add(key);
        continue;
      }

      // 保留音质更高的那条，同时把音质合并进去
      final merged = _better(existing, track);
      kept[key] = merged;
      duplicates
          .putIfAbsent(merged.fingerprint, () => <TrackRef>[])
          .add(identical(merged, track) ? existing : track);
    }

    final ordered = <TrackRef>[for (final key in order) kept[key]!];
    // 主推平台优先：网易云 → QQ音乐 → 汽水，其余保持插件返回顺序。
    final sorted = List<TrackRef>.of(ordered)
      ..sort((a, b) => a.platform.priority.compareTo(b.platform.priority));

    return AggregatedSearch(
      tracks: sorted,
      byPlatform: byPlatform,
      failures: failures,
      duplicates: duplicates,
    );
  }

  TrackRef _better(TrackRef a, TrackRef b) {
    final mergedQualities = <Quality>{...a.qualities, ...b.qualities};
    // 同一条歌在多个源都搜到时：音质优先，其次才是用户指定的平台首选源。
    final preferredId = _routing?.preferredFor(a.platform.key);
    final both = <TrackRef>[a, b]
      ..sort((x, y) {
        final rankX =
            (x.bestQuality?.rank ?? 0) * 10 +
            (x.sourceId == preferredId ? 3 : 0);
        final rankY =
            (y.bestQuality?.rank ?? 0) * 10 +
            (y.sourceId == preferredId ? 3 : 0);
        return rankY.compareTo(rankX);
      });
    return both.first.copyWith(qualities: mergedQualities);
  }

  // ---------------------------------------------------------------- 取链

  /// 解析播放地址。
  ///
  /// 策略：同源逐级降音质 → 换源（用歌名+歌手在其他源重新搜一次）→ 抛错。
  Future<ResolvedUrl> resolve(
    TrackRef track, {
    Quality quality = Quality.q320,
    bool allowCrossSource = true,
  }) async {
    final cached = _readCache(track, quality);
    if (cached != null) return cached;

    final failures = <SourceFailure>[];

    final direct = await _resolveFromSource(track, quality, failures);
    if (direct != null) {
      _writeCache(track, direct);
      return direct;
    }

    // 同平台 LX 取链源：MusicFree 插件取不到地址，多半是平台接口要签名或被限流，
    // 而 LX 脚本就是专干这件事的。它只认同平台的曲目 id，所以不跨平台使用。
    final lxSame = await _resolveFromLx(track, quality, failures);
    if (lxSame != null) {
      _writeCache(track, lxSame);
      return lxSame;
    }

    if (allowCrossSource) {
      final bridged = await _resolveFromOtherSources(track, quality, failures);
      if (bridged != null) {
        _writeCache(track, bridged);
        return bridged;
      }
      // 各插件覆盖的平台不一样（汽水源只覆盖汽水、念心只覆盖酷我），
      // 只换源不换平台的话，网易云曲目一旦源端挂了就彻底播不了，
      // 所以最后再跨平台按「歌名 + 歌手」找同一首歌。
      final crossPlatform = await _resolveFromOtherPlatforms(
        track,
        quality,
        failures,
      );
      if (crossPlatform != null) {
        _writeCache(track, crossPlatform);
        return crossPlatform;
      }
    }

    final last = failures.isEmpty ? null : failures.last;
    final detail = failures.isEmpty
        ? ''
        : '（${failures.map((f) => f.message).toSet().take(3).join(' / ')}）';
    throw SourceFailure(
      last?.kind ?? SourceFailureKind.noCopyright,
      '${last == null ? '没有音源能解析这首歌' : '所有音源都解析失败'}$detail',
      sourceId: track.sourceId,
    );
  }

  Future<ResolvedUrl?> _resolveFromSource(
    TrackRef track,
    Quality quality,
    List<SourceFailure> failures,
  ) async {
    final source = _sources[track.sourceId];
    if (source == null || !source.isReady) {
      failures.add(
        SourceFailure(
          SourceFailureKind.notReady,
          '提供该结果的音源已停用',
          sourceId: track.sourceId,
        ),
      );
      return null;
    }

    for (final candidate in quality.downgradeChain()) {
      if (!source.qualities.contains(candidate)) continue;
      try {
        return await source
            .resolve(track.platform, track, candidate)
            .timeout(_sourceTimeout);
      } catch (error) {
        failures.add(_asFailure(error, sourceId: source.id));
      }
    }
    return null;
  }

  /// 用 LX 取链源解析同平台的曲目。
  ///
  /// 多个 LX 脚本都声明了同一平台时按导入顺序依次试，谁先出地址用谁；
  /// 音质同样逐级降，但降级上限不超过该脚本声明的范围。
  Future<ResolvedUrl?> _resolveFromLx(
    TrackRef track,
    Quality quality,
    List<SourceFailure> failures,
  ) async {
    if (_lxSources.isEmpty) return null;
    for (final lx in _lxSources) {
      if (!lx.isReady) continue;
      final declared = lx.declared[track.platform];
      if (declared == null || !declared.canResolveUrl) continue;
      for (final candidate in quality.downgradeChain()) {
        if (declared.qualities.isNotEmpty &&
            !declared.qualities.contains(candidate)) {
          continue;
        }
        try {
          return await lx
              .resolve(track.platform, track, candidate)
              .timeout(_sourceTimeout);
        } catch (error) {
          failures.add(_asFailure(error, sourceId: lx.id));
        }
      }
    }
    return null;
  }

  /// 换源：用「歌名 + 歌手」在其它源重新搜，命中同指纹记录再取链。
  Future<ResolvedUrl?> _resolveFromOtherSources(
    TrackRef track,
    Quality quality,
    List<SourceFailure> failures,
  ) async {
    final query = '${track.title} ${track.artist}'.trim();

    for (final source in orderedSourcesFor(track.platform)) {
      if (source.id == track.sourceId) continue;
      if (!source.isReady) continue;

      try {
        final result = await source
            .search(track.platform, query, page: 1, limit: 10)
            .timeout(_sourceTimeout);
        final match = result.tracks.where(
          (t) => t.fingerprint == track.fingerprint,
        );
        if (match.isEmpty) continue;

        final bridged = match.first;
        for (final candidate in quality.downgradeChain()) {
          if (!source.qualities.contains(candidate)) continue;
          try {
            return await source
                .resolve(bridged.platform, bridged, candidate)
                .timeout(_sourceTimeout);
          } catch (error) {
            failures.add(_asFailure(error, sourceId: source.id));
          }
        }
      } catch (error) {
        failures.add(_asFailure(error, sourceId: source.id));
      }
    }
    return null;
  }

  /// 跨平台兜底：同平台的源都不行时，拿「歌名 + 歌手」去别的平台的源找同一首歌。
  ///
  /// 多个源并发搜索，谁先按指纹命中就用谁，最多等 [crossPlatformTimeout]。
  Future<ResolvedUrl?> _resolveFromOtherPlatforms(
    TrackRef track,
    Quality quality,
    List<SourceFailure> failures,
  ) async {
    final query = '${track.title} ${track.artist}'.trim();
    if (query.isEmpty) return null;

    final probes = <Future<({MusicSource source, TrackRef bridge})>>[];
    for (final source in _musicSources) {
      if (!source.isReady) continue;
      if (source.id == track.sourceId) continue;
      for (final platform in source.platforms) {
        if (platform == track.platform) continue;
        probes.add(() async {
          final result = await source
              .search(platform, query, page: 1, limit: 10)
              .timeout(crossPlatformTimeout);
          final match = result.tracks.where(
            (t) => t.fingerprint == track.fingerprint,
          );
          if (match.isEmpty) {
            throw StateError('没有同曲目');
          }
          return (source: source, bridge: match.first);
        }());
      }
    }
    if (probes.isEmpty) return null;

    final first = Completer<({MusicSource source, TrackRef bridge})?>();
    var pending = probes.length;
    void settle(({MusicSource source, TrackRef bridge})? hit) {
      if (first.isCompleted) return;
      if (hit != null) {
        first.complete(hit);
        return;
      }
      if (--pending <= 0) first.complete(null);
    }

    for (final probe in probes) {
      probe.then<void>(
        (hit) => settle(hit),
        onError: (Object _) => settle(null),
      );
    }

    final hit = await first.future.timeout(
      crossPlatformTimeout,
      onTimeout: () => null,
    );
    if (hit == null) return null;

    for (final candidate in quality.downgradeChain()) {
      if (!hit.source.qualities.contains(candidate)) continue;
      try {
        return await hit.source
            .resolve(hit.bridge.platform, hit.bridge, candidate)
            .timeout(_sourceTimeout);
      } catch (error) {
        failures.add(_asFailure(error, sourceId: hit.source.id));
      }
    }
    return null;
  }

  // ---------------------------------------------------------------- 歌词  /// 取歌词，失败了自动换源。
  Future<LyricPayload?> lyric(TrackRef track) async {
    final primary = _sources[track.sourceId];
    if (primary != null && primary.isReady) {
      try {
        final payload = await primary
            .lyric(track.platform, track)
            .timeout(_sourceTimeout);
        if (payload != null && !payload.isEmpty) return payload;
      } catch (_) {
        // 落到下面换源
      }
    }

    for (final source in orderedSourcesFor(track.platform)) {
      if (source.id == track.sourceId) continue;
      if (!source.isReady) continue;
      try {
        final payload = await source
            .lyric(track.platform, track)
            .timeout(_sourceTimeout);
        if (payload != null && !payload.isEmpty) return payload;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  // ---------------------------------------------------------------- 集合类

  /// 所有已启用插件里支持榜单的那些。
  List<MusicSource> get topListSources => _musicSources
      .where((s) => s.isReady && s.supportsTopLists)
      .toList(growable: false);

  /// 能提供「集合类内容」的插件（榜单或推荐任一能力即可）。
  ///
  /// 浏览器按插件分组展示，所以这里不做跨插件聚合——每个插件的榜单名
  /// 高度重叠（热歌榜/新歌榜），混在一起用户根本分不清是哪家的。
  List<MusicSource> get catalogSources => _musicSources
      .where(
        (s) => s.isReady && (s.supportsTopLists || s.supportsRecommendSheets),
      )
      .toList(growable: false);

  /// 单个插件的榜单分组（不聚合，保留插件自己的分组标题）。
  Future<List<SourceCollectionGroup>> topListsOfSource(
    MusicSource source,
  ) async {
    if (!source.isReady || !source.supportsTopLists) {
      return const <SourceCollectionGroup>[];
    }
    return source.topLists().timeout(_sourceTimeout);
  }

  /// 单个插件的推荐分类分组（含 pinned 每日推荐）。
  Future<List<SourceCollectionGroup>> tagsOfSource(MusicSource source) async {
    if (!source.isReady || !source.supportsRecommendSheets) {
      return const <SourceCollectionGroup>[];
    }
    return source.recommendSheetTags().timeout(_sourceTimeout);
  }

  /// 聚合所有插件的榜单，条目上带 sourceId，取详情时按它派发。
  Future<List<SourceCollectionGroup>> topLists() async {
    final groups = <SourceCollectionGroup>[];
    for (final source in topListSources) {
      try {
        final sourceGroups = await source.topLists().timeout(_sourceTimeout);
        for (final group in sourceGroups) {
          final items = <SourceCollection>[
            for (final item in group.items) item.copyWith(sourceId: source.id),
          ];
          if (items.isEmpty) continue;
          groups.add(
            SourceCollectionGroup(
              title: group.title.isEmpty
                  ? source.name
                  : '${group.title} · ${source.name}',
              items: items,
            ),
          );
        }
      } catch (_) {
        // 单个插件取不到榜单不影响其它插件
      }
    }
    return groups;
  }

  /// 取某个集合的详情，按 [collection.sourceId] 派发。
  Future<TrackPage?> collectionDetail(
    SourceCollection collection, {
    int page = 1,
  }) async {
    final source = _sources[collection.sourceId ?? ''];
    if (source == null || !source.isReady) return null;
    return switch (collection.kind) {
      SourceCollectionKind.topList => source.topListDetail(
        collection,
        page: page,
      ),
      SourceCollectionKind.sheet => source.sheetInfo(collection, page: page),
      SourceCollectionKind.album => source.albumInfo(collection),
      SourceCollectionKind.artist => source.artistWorks(collection, page: page),
      SourceCollectionKind.tag => null,
    };
  }

  /// 推荐分类（含每日推荐）聚合。
  Future<List<SourceCollectionGroup>> recommendSheetTags() async {
    final groups = <SourceCollectionGroup>[];
    for (final source in _musicSources) {
      if (!source.isReady || !source.supportsRecommendSheets) continue;
      try {
        final sourceGroups = await source.recommendSheetTags().timeout(
          _sourceTimeout,
        );
        for (final group in sourceGroups) {
          final items = <SourceCollection>[
            for (final item in group.items) item.copyWith(sourceId: source.id),
          ];
          if (items.isEmpty) continue;
          groups.add(SourceCollectionGroup(title: group.title, items: items));
        }
      } catch (_) {
        continue;
      }
    }
    return groups;
  }

  /// 某个推荐分类下的歌单（同一分类可能被多个插件支持，合并展示）。
  Future<List<SourceCollection>> recommendSheets(SourceCollection tag) async {
    final source = _sources[tag.sourceId ?? ''];
    if (source == null || !source.isReady) return const <SourceCollection>[];
    try {
      final items = await source.recommendSheets(tag).timeout(_sourceTimeout);
      return <SourceCollection>[
        for (final item in items) item.copyWith(sourceId: source.id),
      ];
    } catch (_) {
      return const <SourceCollection>[];
    }
  }

  // ---------------------------------------------------------------- 缓存

  String _cacheKey(TrackRef track, Quality quality) =>
      '${track.platform.key}:${track.songId}:${quality.key}';

  ResolvedUrl? _readCache(TrackRef track, Quality quality) {
    final key = _cacheKey(track, quality);
    final cached = _urlCache[key];
    if (cached == null) return null;
    if (DateTime.now().difference(cached.at) > _urlTtl) {
      _urlCache.remove(key);
      return null;
    }
    return cached.url;
  }

  void _writeCache(TrackRef track, ResolvedUrl url) {
    _urlCache[_cacheKey(track, url.quality)] = _CachedUrl(url, DateTime.now());
  }

  void invalidate(TrackRef track) {
    _urlCache.removeWhere((key, _) => key.startsWith('${track.platform.key}:'));
  }

  SourceFailure _asFailure(Object error, {String? sourceId}) {
    if (error is SourceFailure) return error;
    if (error is TimeoutException) {
      return SourceFailure(
        SourceFailureKind.timeout,
        '音源响应超时',
        sourceId: sourceId,
      );
    }
    return SourceFailure(
      SourceFailureKind.unknown,
      '$error',
      sourceId: sourceId,
    );
  }
}

class _SearchTask {
  const _SearchTask(this.source, this.platform);

  final MusicSource source;
  final PlatformKey platform;
}

class _CachedUrl {
  const _CachedUrl(this.url, this.at);

  final ResolvedUrl url;
  final DateTime at;
}
