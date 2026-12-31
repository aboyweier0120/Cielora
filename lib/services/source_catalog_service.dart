import 'dart:async';

import '../sources/catalog_aggregator.dart';
import '../sources/music_source.dart';
import '../sources/source_collection.dart';
import '../sources/source_runtime.dart';

/// 一个插件一次拿到的榜单与推荐分类。
///
/// 这里保留「这家插件到底给了什么」的原始结果，聚合（同名榜单合并成桶）
/// 在 [SourceCatalogService] 里做，页面只消费聚合后的桶。
class SourceCatalogData {
  const SourceCatalogData({
    required this.source,
    required this.tops,
    required this.tags,
  });

  final MusicSource source;
  final List<SourceCollection> tops;
  final List<SourceCollection> tags;
}

/// 一次「问遍所有插件要榜单/推荐分类」的结果。
///
/// [error] 非空表示这一屏没有内容可摆（没有源 / 源都没给榜单 / 取数整体失败），
/// 文案已经准备好，页面直接展示，不要自己再拼一句。
class CatalogSnapshot {
  const CatalogSnapshot({
    this.sources = const <MusicSource>[],
    this.rankBuckets = const <CatalogBucket>[],
    this.tagBuckets = const <CatalogBucket>[],
    this.dailyAvailable = false,
    this.error,
  });

  final List<MusicSource> sources;
  final List<CatalogBucket> rankBuckets;
  final List<CatalogBucket> tagBuckets;

  /// 推荐分类里是否有「每日推荐」这类入口。
  final bool dailyAvailable;

  final String? error;

  bool get isEmpty => rankBuckets.isEmpty && tagBuckets.isEmpty;
}

/// 源目录取数：问每个插件要「榜单」与「推荐分类」，再跨源聚合成桶。
///
/// 抽出来之前这段逻辑长在 `SourceCatalogPage` 里，发现页要按源对照时
/// 只能自己再写一遍取数。现在两个页面订阅同一份结果：同一趟请求出两份
/// 视图，也共享 [CatalogCache] 的 30 分钟缓存，不会重复打插件。
class SourceCatalogService {
  SourceCatalogService._();

  static final SourceCatalogService instance = SourceCatalogService._();

  /// 单个插件的一次调用最多等这么久：某家插件卡住时不能拖着整页转圈。
  static const Duration sourceTimeout = Duration(seconds: 8);

  /// 正在飞的那一趟。两个页面同时首屏时只发一次请求。
  Future<CatalogSnapshot>? _inflight;

  /// 取一次源目录。[force] 会清空缓存重新问一遍（刷新按钮）。
  ///
  /// 不抛异常：失败与空结果都落成 [CatalogSnapshot.error]，页面只按文案渲染。
  Future<CatalogSnapshot> load({bool force = false}) {
    if (force) {
      CatalogCache.clear();
      _inflight = null;
    }
    final pending = _inflight;
    if (pending != null) return pending;
    final future = _compute();
    _inflight = future;
    // 失败也要把 inflight 清掉，否则下一次刷新会一直拿到那个失败 future。
    future.whenComplete(() {
      if (identical(_inflight, future)) _inflight = null;
    });
    return future;
  }

  /// 音源增删后让下一次 [load] 重新问插件（设置页导入/关闭时调用）。
  void invalidate() {
    _inflight = null;
    CatalogCache.clear();
  }

  Future<CatalogSnapshot> _compute() async {
    final List<MusicSource> sources;
    try {
      sources = await SourceRuntime.catalogSources();
    } catch (error) {
      return CatalogSnapshot(error: SourceRuntime.describeError(error));
    }
    if (sources.isEmpty) {
      return const CatalogSnapshot(
        error: '还没有可用的音源插件。\n到「设置 → 音源」里粘贴插件地址导入后再回来。',
      );
    }

    // 并发问每一家（同一插件内部仍是串行），失败的那家直接跳过。
    final results = await Future.wait(
      sources.map(_fetchSource),
    );
    final usable = results.whereType<SourceCatalogData>().toList(
      growable: false,
    );

    final rankBuckets = groupTopLists(<(MusicSource, List<SourceCollection>)>[
      for (final item in usable) (item.source, item.tops),
    ]);
    // 推荐分类按「先音乐后有声」排：听书/电台插件也有每日推荐，
    // 但内容是儿童故事和评书，占满整屏会让用户以为推错了。
    final tagOrder = <SourceCatalogData>[...usable]
      ..sort((a, b) => _musicRank(a.source).compareTo(_musicRank(b.source)));
    final tagBuckets = groupTags(<(MusicSource, List<SourceCollection>)>[
      for (final item in tagOrder) (item.source, item.tags),
    ]);

    if (rankBuckets.isEmpty && tagBuckets.isEmpty) {
      return CatalogSnapshot(
        sources: sources,
        error: '你导入的插件都没有提供榜单或推荐歌单。\n可以在「设置 → 音源」里再导入一个，或者直接用搜索找歌。',
      );
    }

    return CatalogSnapshot(
      sources: sources,
      rankBuckets: rankBuckets,
      tagBuckets: tagBuckets,
      dailyAvailable: tagBuckets.any(
        (bucket) => bucket.title.contains('每日'),
      ),
    );
  }

  /// 推荐内容里音乐插件优先，听书/有声/电台类排到最后。
  static int _musicRank(MusicSource source) {
    const hints = <String>['听书', '有声', '评书', '相声', '小说', '电台'];
    return hints.any(source.name.contains) ? 1 : 0;
  }

  /// 问一家插件要榜单与推荐分类；两边都空就当这家没内容，直接跳过。
  Future<SourceCatalogData?> _fetchSource(MusicSource source) async {
    final key = 'catalog:${source.id}';
    final cached = CatalogCache.read<SourceCatalogData>(key);
    if (cached != null) return cached;

    var tops = const <SourceCollection>[];
    var tags = const <SourceCollection>[];
    try {
      final groups = await SourceRuntime.topListsOf(
        source,
      ).timeout(sourceTimeout);
      tops = groups.expand((group) => group.items).toList(growable: false);
    } catch (_) {
      // 这家插件没实现榜单，或者榜单接口挂了：不影响其它插件
    }
    try {
      final groups = await SourceRuntime.tagsOf(
        source,
      ).timeout(sourceTimeout);
      tags = groups.expand((group) => group.items).toList(growable: false);
    } catch (_) {
      // 推荐分类取不到不影响榜单
    }
    if (tops.isEmpty && tags.isEmpty) return null;
    final data = SourceCatalogData(source: source, tops: tops, tags: tags);
    CatalogCache.write(key, data);
    return data;
  }
}
