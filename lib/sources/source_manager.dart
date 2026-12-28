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

/// 一次取链命中：地址 + 是哪条链路给的（用于失败计数与日志）。
typedef ResolvedHit = ({ResolvedUrl url, String sourceId});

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

  /// 某个平台可用的源，按「用户指定的首选 → 最近少失败的 → 插件顺序」排好。
  ///
  /// 会话内连续取链失败的源会被排到队尾：用户点歌时先撞上一个已知取不到
  /// 地址的源，只会白白多等几秒。
  List<MusicSource> orderedSourcesFor(PlatformKey platform) {
    final ready = _musicSources
        .where(
          (source) => source.isReady && source.platforms.contains(platform),
        )
        .toList();
    if (_recentFailures.isNotEmpty) {
      // 稳定排序：失败次数少的在前，次数相同保持插件顺序。
      final indexed = <(int, MusicSource)>[
        for (var i = 0; i < ready.length; i++)
          (_recentFailures[ready[i].id] ?? 0, ready[i]),
      ];
      indexed.sort((a, b) {
        final byFailures = a.$1.compareTo(b.$1);
        if (byFailures != 0) return byFailures;
        return ready.indexOf(a.$2).compareTo(ready.indexOf(b.$2));
      });
      ready
        ..clear()
        ..addAll(indexed.map((item) => item.$2));
    }
    final preferredId = _routing?.preferredFor(platform.key);
    if (preferredId == null) return List<MusicSource>.unmodifiable(ready);
    final index = ready.indexWhere((source) => source.id == preferredId);
    if (index <= 0) return List<MusicSource>.unmodifiable(ready);
    return List<MusicSource>.unmodifiable(<MusicSource>[
      ready[index],
      for (final source in ready)
        if (source.id != preferredId) source,
    ]);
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

  /// 单次点歌允许的最长取链时间。
  ///
  /// 用户实测「绿点源点播等 30 秒还在转圈」的根因：老链路把「同源 3 档 ×15s
  /// → 洛雪 2 脚本 ×3 档 ×15s → 逐源换源 → 跨平台」全串行，最坏是分钟级。
  /// 这里给整条链路一个总预算，超时立刻带着「试过哪些源」失败，别让用户干等。
  static const Duration resolveBudget = Duration(seconds: 10);

  /// 主链路（同源 + 同平台洛雪）跑到这会儿还没结果，就并行发起换源/跨平台对冲。
  static const Duration _hedgeDelay = Duration(milliseconds: 2200);

  /// 取链单步上限：原来的 15 秒太长，一个死源就能吃掉整份预算。
  static const Duration _resolveStepTimeout = Duration(seconds: 5);

  /// 换源搜索的单步上限。
  static const Duration _searchStepTimeout = Duration(seconds: 4);

  /// 跨平台探针最多同时打几个（每个探针 = 一次插件搜索，落在独立 isolate 里）。
  static const int _maxCrossProbes = 6;

  /// 会话内连续取链失败次数：连败的源排到队尾，别让每次点歌都先撞同一堵墙。
  final Map<String, int> _recentFailures = <String, int>{};

  /// 上一条取链链路（用于串行化：快速连点时只让最新那条真正干活）。
  Future<void>? _resolveGate;

  /// 每个源最近连续失败了几次（设置页 / 诊断用，不落盘）。
  Map<String, int> get recentFailures =>
      Map<String, int>.unmodifiable(_recentFailures);

  void _noteFailure(String? sourceId) {
    if (sourceId == null || sourceId.isEmpty) return;
    _recentFailures[sourceId] = (_recentFailures[sourceId] ?? 0) + 1;
  }

  void _noteSuccess(String sourceId) => _recentFailures.remove(sourceId);

  /// 剩余预算内的单步超时；预算已经不够就返回 null（不再发起新尝试）。
  Duration? _stepTimeout(DateTime deadline, Duration cap) {
    final left = deadline.difference(DateTime.now());
    if (left <= const Duration(milliseconds: 300)) return null;
    return left < cap ? left : cap;
  }

  String _sourceLabel(String? sourceId) {
    if (sourceId == null || sourceId.isEmpty) return '';
    final plugin = _sources[sourceId];
    if (plugin != null) return plugin.name;
    for (final lx in _lxSources) {
      if (lx.id == sourceId) return lx.name;
    }
    return sourceId;
  }

  /// 把失败摊成一句话：最多三个源，同名只留一条。
  String _failureDigest(List<SourceFailure> failures) {
    if (failures.isEmpty) return '';
    final parts = <String>[];
    for (final failure in failures) {
      final label = _sourceLabel(failure.sourceId);
      final text = label.isEmpty
          ? failure.message
          : '$label ${failure.message}';
      if (parts.contains(text)) continue;
      parts.add(text);
      if (parts.length >= 3) break;
    }
    return parts.join(' / ');
  }

  /// 解析播放地址。
  ///
  /// 策略：同源与同平台洛雪**并行**逐级降质 → 2.2 秒还没结果就并行发起
  /// 「换源」与「跨平台」对冲 → 谁先拿到地址用谁；总时长不超过 [budget]。
  ///
  /// [cancelled] 由调用方传入（通常是「这一次播放请求已经被下一次点歌取代」）。
  /// 快速连点切歌时老请求必须尽快收手，否则每个被放弃的请求都会继续打满
  /// 十几个插件 isolate，CPU 被吃光，界面直接「未响应」。
  Future<ResolvedUrl> resolve(
    TrackRef track, {
    Quality quality = Quality.q320,
    bool allowCrossSource = true,
    Duration budget = resolveBudget,
    bool Function()? cancelled,
  }) async {
    final cached = _readCache(track, quality);
    if (cached != null) return cached;
    if (cancelled?.call() == true) {
      throw const SourceFailure(SourceFailureKind.unknown, '已取消本次播放');
    }

    // 串行化：快速连点时上一条请求已被 cancel 标记，250ms 内就会收手，
    // 这里等它一下再开工，避免十几个插件 isolate 被同时点名（界面未响应）。
    final previous = _resolveGate;
    final release = Completer<void>();
    _resolveGate = release.future;
    if (previous != null) {
      await previous.timeout(
        const Duration(milliseconds: 600),
        onTimeout: () {},
      );
    }
    try {
      if (cancelled?.call() == true) {
        throw const SourceFailure(SourceFailureKind.unknown, '已取消本次播放');
      }
      return await _resolveChain(
        track,
        quality: quality,
        allowCrossSource: allowCrossSource,
        budget: budget,
        cancelled: cancelled,
      );
    } finally {
      release.complete();
    }
  }

  Future<ResolvedUrl> _resolveChain(
    TrackRef track, {
    required Quality quality,
    required bool allowCrossSource,
    required Duration budget,
    bool Function()? cancelled,
  }) async {
    final startedAt = DateTime.now();
    final failures = <SourceFailure>[];
    final deadline = startedAt.add(budget);
    final outcome = Completer<ResolvedHit?>();

    void fail(SourceFailure failure) {
      _noteFailure(failure.sourceId);
      if (failures.length < 16) failures.add(failure);
    }

    void settle(ResolvedHit hit) {
      if (outcome.isCompleted) return;
      if (cancelled?.call() == true) return;
      _writeCache(track, hit.url);
      _noteSuccess(hit.sourceId);
      outcome.complete(hit);
      onLog?.call(
        'debug',
        '取链成功 ${track.title} · ${hit.sourceId} · '
            '${hit.url.quality.label} · '
            '${DateTime.now().difference(startedAt).inMilliseconds}ms',
      );
    }

    final primary = () async {
      final attempts = <Future<ResolvedHit?>>[
        _resolveFromSource(track, quality, fail, deadline, cancelled),
        _resolveFromLx(track, quality, fail, deadline, cancelled),
      ];
      for (final future in attempts) {
        future.then<void>((hit) {
          if (hit != null) settle(hit);
        }, onError: (Object _) {});
      }
      await Future.wait<void>(
        attempts.map((f) => f.then<void>((_) {}, onError: (Object _) {})),
      );
    }();

    final hedge = () async {
      if (!allowCrossSource) return;
      await Future<void>.delayed(_hedgeDelay);
      if (outcome.isCompleted || cancelled?.call() == true) return;
      final bridged = await _resolveFromOtherSources(
        track,
        quality,
        fail,
        deadline,
        cancelled,
      );
      if (bridged != null) {
        settle(bridged);
        return;
      }
      if (outcome.isCompleted || cancelled?.call() == true) return;
      final cross = await _resolveFromOtherPlatforms(
        track,
        quality,
        fail,
        deadline,
        cancelled,
      );
      if (cross != null) settle(cross);
    }();

    var pending = 2;
    void done() {
      if (--pending <= 0 && !outcome.isCompleted) outcome.complete(null);
    }

    // 被取消时别等满预算：老请求每多活 250ms 就多占一份 CPU。
    if (cancelled != null) {
      void watchCancel() {
        Timer(const Duration(milliseconds: 250), () {
          if (outcome.isCompleted) return;
          if (cancelled()) {
            outcome.complete(null);
            return;
          }
          watchCancel();
        });
      }

      watchCancel();
    }

    // 两条路都自己吞异常（异常已经记进 failures），这里只等「谁先成」。
    unawaited(
      primary.then<void>((_) {}, onError: (Object _) {}).whenComplete(done),
    );
    unawaited(
      hedge.then<void>((_) {}, onError: (Object _) {}).whenComplete(done),
    );

    ResolvedHit? hit;
    try {
      hit = await outcome.future.timeout(budget);
    } on TimeoutException {
      final detail = _failureDigest(failures);
      onLog?.call(
        'warning',
        '取链超时 ${track.title} · ${budget.inSeconds}s · '
            '尝试 ${failures.length} 次 · $detail',
      );
      throw SourceFailure(
        SourceFailureKind.timeout,
        '取链超过 ${budget.inSeconds} 秒未成功'
        '${detail.isEmpty ? '' : '：$detail'}',
        sourceId: track.sourceId,
      );
    }

    if (hit != null) return hit.url;

    if (cancelled?.call() == true) {
      throw const SourceFailure(SourceFailureKind.unknown, '已取消本次播放');
    }

    final detail = _failureDigest(failures);
    final last = failures.isEmpty ? null : failures.last;
    onLog?.call(
      'warning',
      '取链失败 ${track.title} · 尝试 ${failures.length} 次 · $detail',
    );
    throw SourceFailure(
      last?.kind ?? SourceFailureKind.noCopyright,
      '${failures.isEmpty ? '没有音源能解析这首歌' : '所有音源都解析失败'}'
      '${detail.isEmpty ? '' : '：$detail'}',
      sourceId: track.sourceId,
    );
  }

  Future<ResolvedHit?> _resolveFromSource(
    TrackRef track,
    Quality quality,
    void Function(SourceFailure) fail,
    DateTime deadline,
    bool Function()? cancelled,
  ) async {
    final source = _sources[track.sourceId];
    if (source == null || !source.isReady) {
      fail(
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
      if (cancelled?.call() == true) return null;
      final step = _stepTimeout(deadline, _resolveStepTimeout);
      if (step == null) return null;
      try {
        final url = await source
            .resolve(track.platform, track, candidate)
            .timeout(step);
        return (url: url, sourceId: source.id);
      } catch (error) {
        fail(_asFailure(error, sourceId: source.id));
      }
    }
    return null;
  }

  /// 用 LX 取链源解析同平台的曲目。
  ///
  /// 多个 LX 脚本都声明了同一平台时按导入顺序依次试，谁先出地址用谁；
  /// 音质同样逐级降，但降级上限不超过该脚本声明的范围。
  Future<ResolvedHit?> _resolveFromLx(
    TrackRef track,
    Quality quality,
    void Function(SourceFailure) fail,
    DateTime deadline,
    bool Function()? cancelled,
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
        if (cancelled?.call() == true) return null;
        final step = _stepTimeout(deadline, _resolveStepTimeout);
        if (step == null) return null;
        try {
          final url = await lx
              .resolve(track.platform, track, candidate)
              .timeout(step);
          return (url: url, sourceId: lx.id);
        } catch (error) {
          fail(_asFailure(error, sourceId: lx.id));
        }
      }
    }
    return null;
  }

  /// 换源：用「歌名 + 歌手」在其它源重新搜，命中同指纹记录再取链。
  Future<ResolvedHit?> _resolveFromOtherSources(
    TrackRef track,
    Quality quality,
    void Function(SourceFailure) fail,
    DateTime deadline,
    bool Function()? cancelled,
  ) async {
    final query = '${track.title} ${track.artist}'.trim();
    if (query.isEmpty) return null;

    for (final source in orderedSourcesFor(track.platform)) {
      if (source.id == track.sourceId) continue;
      if (!source.isReady) continue;
      if (cancelled?.call() == true) return null;
      final searchStep = _stepTimeout(deadline, _searchStepTimeout);
      if (searchStep == null) return null;

      try {
        final result = await source
            .search(track.platform, query, page: 1, limit: 10)
            .timeout(searchStep);
        final match = result.tracks.where(
          (t) => t.fingerprint == track.fingerprint,
        );
        if (match.isEmpty) continue;

        final bridged = match.first;
        for (final candidate in quality.downgradeChain()) {
          if (!source.qualities.contains(candidate)) continue;
          if (cancelled?.call() == true) return null;
          final step = _stepTimeout(deadline, _resolveStepTimeout);
          if (step == null) return null;
          try {
            final url = await source
                .resolve(bridged.platform, bridged, candidate)
                .timeout(step);
            return (url: url, sourceId: source.id);
          } catch (error) {
            fail(_asFailure(error, sourceId: source.id));
          }
        }
      } catch (error) {
        fail(_asFailure(error, sourceId: source.id));
      }
    }
    return null;
  }

  /// 跨平台兜底：同平台的源都不行时，拿「歌名 + 歌手」去别的平台的源找同一首歌。
  ///
  /// 多个源并发搜索，谁先按指纹命中就用谁，最多等 [_searchStepTimeout]。
  Future<ResolvedHit?> _resolveFromOtherPlatforms(
    TrackRef track,
    Quality quality,
    void Function(SourceFailure) fail,
    DateTime deadline,
    bool Function()? cancelled,
  ) async {
    final query = '${track.title} ${track.artist}'.trim();
    if (query.isEmpty) return null;

    final searchCap = _stepTimeout(deadline, _searchStepTimeout);
    if (searchCap == null) return null;

    // 参与跨平台探针的源按「最近少失败」排，且数量封顶：一次点歌同时打
    // 十几个插件 isolate 会把 CPU 吃满（快速切歌时表现成界面未响应）。
    final ordered = _musicSources.toList()
      ..sort(
        (a, b) =>
            (_recentFailures[a.id] ?? 0).compareTo(_recentFailures[b.id] ?? 0),
      );

    final probes = <Future<({MusicSource source, TrackRef bridge})>>[];
    for (final source in ordered) {
      if (probes.length >= _maxCrossProbes) break;
      if (!source.isReady) continue;
      if (source.id == track.sourceId) continue;
      if (cancelled?.call() == true) return null;
      for (final platform in source.platforms) {
        if (platform == track.platform) continue;
        if (probes.length >= _maxCrossProbes) break;
        probes.add(() async {
          final result = await source
              .search(platform, query, page: 1, limit: 10)
              .timeout(searchCap);
          final match = result.tracks.where(
            (t) => t.fingerprint == track.fingerprint,
          );
          if (match.isEmpty) throw StateError('没有同曲目');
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

    final hit = await first.future.timeout(searchCap, onTimeout: () => null);
    if (hit == null) return null;

    for (final candidate in quality.downgradeChain()) {
      if (!hit.source.qualities.contains(candidate)) continue;
      final step = _stepTimeout(deadline, _resolveStepTimeout);
      if (step == null) return null;
      try {
        final url = await hit.source
            .resolve(hit.bridge.platform, hit.bridge, candidate)
            .timeout(step);
        return (url: url, sourceId: hit.source.id);
      } catch (error) {
        fail(_asFailure(error, sourceId: hit.source.id));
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
