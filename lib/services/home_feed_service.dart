import 'package:flutter/foundation.dart' show debugPrint;

import '../models/music_models.dart';
import '../sources/catalog_aggregator.dart';
import '../sources/music_source.dart';
import '../sources/source_collection.dart';
import '../sources/source_runtime.dart';

/// 首页三排的内容：热歌榜 / 新歌榜 / 推荐歌单。
///
/// 取数口径（用户 2026-12-28 定稿）：首页**不直接向某个源要歌**，
/// 由软件把各源榜单与推荐分类聚合好再摆出来；卡片上只带曲目元信息，
/// 点播时才由播放链路去向音源要播放地址。
class HomeFeed {
  const HomeFeed({
    this.hotSongs = const <Song>[],
    this.hotTitle = '热歌榜',
    this.hotBoard,
    this.hotBucketKey,
    this.newSongs = const <Song>[],
    this.newTitle = '新歌榜',
    this.newBoard,
    this.newBucketKey,
    this.sheets = const <CatalogItem>[],
    this.sheetsTitle = '推荐歌单',
  });

  /// 热歌榜前列（已按聚合后的默认音源取好）。
  final List<Song> hotSongs;
  final String hotTitle;

  /// 真正取到曲目的那个榜单（带它自己的封面，用来当整排的视觉锚点）。
  ///
  /// 曲目元信息里没有专辑图，但要封面不一定得逐曲去要：榜单对象本身
  /// 大多带一张封面，拿它做左端一张大卡，0 额外请求就能把整排立起来。
  final CatalogItem? hotBoard;

  /// 热歌榜所在桶的 key。
  ///
  /// 首页「更多 →」点进二级页时带上它，页面才能精确落到热歌榜这个桶；
  /// 只传 tab 的话，热歌/新歌两个入口会落到同一个默认桶上。
  final String? hotBucketKey;

  /// 新歌榜前列。
  final List<Song> newSongs;
  final String newTitle;
  final CatalogItem? newBoard;

  /// 新歌榜所在桶的 key，用途同 [hotBucketKey]。
  final String? newBucketKey;

  /// 推荐歌单封面墙（跨源去重后）。
  final List<CatalogItem> sheets;
  final String sheetsTitle;

  bool get isEmpty => hotSongs.isEmpty && newSongs.isEmpty && sheets.isEmpty;
}

/// 一排榜单的取数结果：曲目 + 真正给到曲目的那张榜单。
class _BoardSongs {
  const _BoardSongs({this.songs = const <Song>[], this.board});

  final List<Song> songs;

  /// 带封面、可点进二级页的那张榜单；一家都没取到时为 null。
  final CatalogItem? board;
}

/// 首页内容的取数与短缓存。
///
/// 单块失败只影响那一排（降级成「暂无内容」），不拖垮整个首页；
/// 每家的榜单/分类询问都有独立预算，慢插件不许把首屏卡住。
class HomeFeedService {
  HomeFeedService._();

  static final HomeFeedService instance = HomeFeedService._();

  static const String _cacheKey = 'home-feed:v1';

  /// 单个插件回答「你的榜单/推荐分类是什么」的预算。
  static const Duration _askBudget = Duration(seconds: 4);

  /// 取一个榜单前若干首的预算（含插件侧网络往返）。
  static const Duration _listBudget = Duration(seconds: 6);

  /// 探一张歌单能不能出曲目的预算（每源探两张，并发）。
  ///
  /// 给到 8 秒：酷狗这类源的首张歌单要连两次接口，5 秒会稳定判超时。
  static const Duration _probeBudget = Duration(seconds: 8);

  /// 每排摆多少张卡。
  static const int hotCount = 10;
  static const int newCount = 10;
  static const int sheetCount = 8;

  static const List<String> _hotWords = <String>['热歌', '热门', '热榜', '飙升'];
  static const List<String> _newWords = <String>['新歌', '最新', '上新', '新碟'];
  static const List<String> _sheetWords = <String>['推荐歌单', '推荐', '歌单', '精选'];

  HomeFeed? _memory;

  /// 已经加载过的首页内容（**不触发新请求**）。
  ///
  /// 发现页的 Hero 要显示「当前源这个榜的前几首」，如果首页已经算过同一份，
  /// 直接拿走就行——发现页不该为了三行曲目在首帧再打一圈插件。
  HomeFeed? get cached =>
      _memory ?? CatalogCache.read<HomeFeed>(_cacheKey);

  /// 首页首屏用：有缓存直接给，没有就现取一次。
  Future<HomeFeed> load({bool force = false}) async {
    if (!force) {
      final cached = _memory ?? CatalogCache.read<HomeFeed>(_cacheKey);
      if (cached != null) {
        _memory = cached;
        return cached;
      }
    }
    final feed = await _fetch();
    // 空结果不进缓存：插件还没就绪时取空一次，不该把首页锁成「待接入」半小时。
    if (!feed.isEmpty) {
      _memory = feed;
      CatalogCache.write(_cacheKey, feed);
    }
    return feed;
  }

  /// 音源增删后清缓存（设置页导入/关闭插件时调用）。
  void invalidate() {
    _memory = null;
    CatalogCache.clear();
  }

  Future<HomeFeed> _fetch() async {
    final List<MusicSource> sources;
    try {
      sources = await SourceRuntime.catalogSources();
    } catch (_) {
      return const HomeFeed();
    }
    if (sources.isEmpty) return const HomeFeed();

    // 每家一次问完榜单和推荐分类；顺序保持音源优先级（并发返回顺序不定，
    // 用下标回填，别用 add）。
    final tops = await Future.wait(
      sources.map((source) async {
        try {
          final groups = await SourceRuntime.topListsOf(
            source,
          ).timeout(_askBudget);
          return groups.expand((group) => group.items).toList(growable: false);
        } catch (_) {
          return const <SourceCollection>[];
        }
      }),
    );
    final tags = await Future.wait(
      sources.map((source) async {
        try {
          final groups = await SourceRuntime.tagsOf(
            source,
          ).timeout(_askBudget);
          return groups.expand((group) => group.items).toList(growable: false);
        } catch (_) {
          return const <SourceCollection>[];
        }
      }),
    );

    final rankBuckets = groupTopLists(<(MusicSource, List<SourceCollection>)>[
      for (var i = 0; i < sources.length; i++) (sources[i], tops[i]),
    ]);
    final tagBuckets = groupTags(<(MusicSource, List<SourceCollection>)>[
      for (var i = 0; i < sources.length; i++) (sources[i], tags[i]),
    ]);

    final hotBucket = _pick(rankBuckets, _hotWords);
    final newBucket = _pick(rankBuckets, _newWords);
    final sheetBuckets = _pickAll(tagBuckets, _sheetWords);
    final sheetTag = sheetBuckets.isEmpty ? null : sheetBuckets.first;
    debugPrint(
      '[home-feed] tagBuckets: ${tagBuckets.map((b) => '${b.title}(${b.items.length})').join(' / ')}',
    );

    // 三块并发：任何一块慢都只影响自己那一排，不排队等前一块。
    final boards = Future.wait<_BoardSongs>([
      hotBucket == null
          ? Future.value(const _BoardSongs())
          : _songsOf(hotBucket, hotCount),
      newBucket == null
          ? Future.value(const _BoardSongs())
          : _songsOf(newBucket, newCount),
    ]);
    final sheetsFuture = sheetTag == null
        ? Future.value(const <CatalogItem>[])
        : _sheetsOf([for (final bucket in sheetBuckets) ...bucket.items], sheetCount);

    final results = await boards;
    final sheets = await sheetsFuture;
    final hotResult = results[0];
    final newResult = results[1];

    return HomeFeed(
      hotSongs: hotResult.songs,
      hotTitle: hotBucket == null ? '热歌榜' : _shortTitle(hotBucket.title),
      hotBoard: hotResult.board,
      hotBucketKey: hotBucket?.key,
      newSongs: newResult.songs,
      newTitle: newBucket == null ? '新歌榜' : _shortTitle(newBucket.title),
      newBoard: newResult.board,
      newBucketKey: newBucket?.key,
      sheets: sheets,
      sheetsTitle: sheetTag == null ? '推荐歌单' : _shortTitle(sheetTag.title),
    );
  }

  /// 标题里带「榜」就不用重复后缀，太长也截一下（标题行右边还有副标题）。
  String _shortTitle(String title) {
    final text = title.trim();
    if (text.length <= 8) return text;
    return text.substring(0, 8);
  }

  CatalogBucket? _pick(List<CatalogBucket> buckets, List<String> words) {
    for (final bucket in buckets) {
      if (words.any(bucket.title.contains)) return bucket;
    }
    return null;
  }

  /// 所有命中关键词的分类都算候选（不再只认第一个）。
  ///
  /// 各家的推荐分类叫法不一样（酷我「推荐歌单」、汽水「每日推荐」、
  /// 网易「精选歌单」……），只取第一个匹配到的桶，等于把别的源全丢了。
  /// 推荐歌单尤其需要多家兜底：一家的歌单详情接口挂了还有别家。
  List<CatalogBucket> _pickAll(List<CatalogBucket> buckets, List<String> words) =>
      [
        for (final bucket in buckets)
          if (words.any(bucket.title.contains)) bucket,
      ];

  /// 一个榜单前列：桶内按音源优先级逐家试。
  ///
  /// 有些源同名的「新歌榜」只给四首，所以取到太短就再问下一家，
  /// 拿最长的那份（最多试三家，别为了凑数把首页拖慢）。
  /// 同时把「真正取到曲目的那张榜单」带回去：它自带封面，首页用来做左端大卡。
  Future<_BoardSongs> _songsOf(CatalogBucket bucket, int count) async {
    var best = const <Song>[];
    CatalogItem? board;
    var tried = 0;
    for (final item in bucket.items) {
      if (tried >= 3) break;
      tried++;
      try {
        final songs = await SourceRuntime.collectionSongs(
          item.collection,
        ).timeout(_listBudget);
        if (songs.length > best.length) {
          best = songs;
          board = item;
        }
        if (best.length >= count) break;
      } catch (_) {
        // 这家取不到就换下一家，别让整排空着。
      }
    }
    return _BoardSongs(
      songs: best.length <= count ? best : best.sublist(0, count),
      board: board,
    );
  }

  /// 推荐歌单：这个分类下各家的歌单合并、跨源去重。
  ///
  /// 但歌单卡点进去要能出曲目才算「能用的卡」：汽水这类插件只给歌单标题和
  /// 封面，`getMusicSheetInfo` 返回空列表，卡摆上去点开就是一张空页。
  /// 所以每家先探自己前两张，探空就整源丢弃；全部源都探空时退回原样，
  /// 免得整排推荐歌单直接消失。
  Future<List<CatalogItem>> _sheetsOf(
    List<CatalogItem> candidates,
    int count,
  ) async {
    // 同一家可能命中多个分类，按 (源, 源内序号) 分组：探测以源为单位，
    // 一家探一次就够，别对同一个插件重复开请求。
    final bySource = <String, List<CatalogItem>>{};
    for (final item in candidates) {
      bySource.putIfAbsent(item.source.id, () => []).add(item);
    }
    final perSource = await Future.wait(
      bySource.entries.map((entry) async {
        final items = entry.value;
        final first = items.first;
        try {
          // 每家只用它第一个命中的分类：同一个源开多个分类请求没意义。
          final sheets = await SourceRuntime.recommendSheets(
            first.collection,
          ).timeout(_listBudget);
          if (sheets.isEmpty) return const _SheetSource();
          final probe = await _probeSheets(sheets);
          debugPrint(
            '[home-feed] sheets src=${first.source.id} (${first.sourceName}) '
            'count=${sheets.length} playable=${probe.playable} '
            'unknown=${probe.unknown}',
          );
          return _SheetSource(
            source: first.source,
            sourceName: first.sourceName,
            sheets: sheets,
            playable: probe.playable,
            unknown: probe.unknown,
          );
        } catch (_) {
          return const _SheetSource();
        }
      }),
    );
    /// 只留「点开真能出曲目」的源；探不出结论的（超时/接口临时炸）也留着，
    /// 因为不能证明它是空的。汽水这种明确返回 0 首的就不摆了。
    List<CatalogItem> flatten({required bool keepUnknown}) {
      final items = <CatalogItem>[];
      for (final group in perSource) {
        final source = group.source;
        if (source == null || group.sheets.isEmpty) continue;
        if (!group.playable && !(keepUnknown && group.unknown)) continue;
        for (final sheet in group.sheets) {
          items.add(
            CatalogItem(
              source: source,
              sourceName: group.sourceName ?? '',
              collection: sheet,
            ),
          );
        }
      }
      return items;
    }

    var merged = dedupeSheets(flatten(keepUnknown: true));
    if (merged.isEmpty) {
      // 一家都没探出歌：连「未知」都没有，说明这批源确实是空壳。
      // 宁可这一排不摆，也不给一排点开全空的卡。
      final anyUnknown = perSource.any(
        (group) => group.sheets.isNotEmpty && group.unknown,
      );
      debugPrint(
        '[home-feed] sheets: 无可用源（unknown=$anyUnknown），'
        '候选 ${flatten(keepUnknown: false).length} 张',
      );
      if (anyUnknown) merged = dedupeSheets(flatten(keepUnknown: false));
    }
    return merged.length <= count ? merged : merged.sublist(0, count);
  }

  /// 这个源的歌单能不能出曲目：探前两张，任一张有歌就算能用。
  ///
  /// 探测和列表取数一样有独立预算，慢插件不会把首屏拖住。
  /// 超时/异常算「没结论」（unknown），和「明确 0 首」分开记：
  /// 前者不该让整排卡被判定为废卡。
  Future<({bool playable, bool unknown})> _probeSheets(
    List<SourceCollection> sheets,
  ) async {
    var unknown = false;
    final probes = await Future.wait(
      sheets.take(2).map((sheet) async {
        try {
          final songs = await SourceRuntime.collectionSongs(
            sheet,
          ).timeout(_probeBudget);
          return songs.isNotEmpty;
        } catch (e) {
          // 探测失败值得留档：这类源往往就是「首页能摆出来、点开是空的」。
          unknown = true;
          debugPrint(
            '[home-feed] probe src=${sheet.sourceId} id=${sheet.id} 失败: $e',
          );
          return false;
        }
      }),
    );
    return (playable: probes.contains(true), unknown: unknown);
  }
}

/// 一家音源的推荐歌单取数结果（探测结论一并带回，供过滤用）。
class _SheetSource {
  const _SheetSource({
    this.source,
    this.sourceName,
    this.sheets = const <SourceCollection>[],
    this.playable = false,
    this.unknown = false,
  });

  final MusicSource? source;
  final String? sourceName;
  final List<SourceCollection> sheets;

  /// 该源的歌单点开真能出曲目。
  final bool playable;

  /// 探测过程中出现超时/异常，结论不可信。
  final bool unknown;
}
