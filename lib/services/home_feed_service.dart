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
    this.newSongs = const <Song>[],
    this.newTitle = '新歌榜',
    this.sheets = const <CatalogItem>[],
    this.sheetsTitle = '推荐歌单',
  });

  /// 热歌榜前列（已按聚合后的默认音源取好）。
  final List<Song> hotSongs;
  final String hotTitle;

  /// 新歌榜前列。
  final List<Song> newSongs;
  final String newTitle;

  /// 推荐歌单封面墙（跨源去重后）。
  final List<CatalogItem> sheets;
  final String sheetsTitle;

  bool get isEmpty => hotSongs.isEmpty && newSongs.isEmpty && sheets.isEmpty;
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

  /// 每排摆多少张卡。
  static const int hotCount = 10;
  static const int newCount = 10;
  static const int sheetCount = 8;

  static const List<String> _hotWords = <String>['热歌', '热门', '热榜', '飙升'];
  static const List<String> _newWords = <String>['新歌', '最新', '上新', '新碟'];
  static const List<String> _sheetWords = <String>['推荐歌单', '推荐', '歌单', '精选'];

  HomeFeed? _memory;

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
    final sheetTag = _pick(tagBuckets, _sheetWords);

    final results = await Future.wait<Object>([
      if (hotBucket != null) _songsOf(hotBucket, hotCount) else Future.value(const <Song>[]),
      if (newBucket != null) _songsOf(newBucket, newCount) else Future.value(const <Song>[]),
      if (sheetTag != null) _sheetsOf(sheetTag, sheetCount) else Future.value(const <CatalogItem>[]),
    ]);

    final hot = results[0] as List<Song>;
    final fresh = results[1] as List<Song>;
    final sheets = results[2] as List<CatalogItem>;

    return HomeFeed(
      hotSongs: hot,
      hotTitle: hotBucket == null ? '热歌榜' : _shortTitle(hotBucket.title),
      newSongs: fresh,
      newTitle: newBucket == null ? '新歌榜' : _shortTitle(newBucket.title),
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

  /// 一个榜单前列：桶内按音源优先级逐家试。
  ///
  /// 有些源同名的「新歌榜」只给四首，所以取到太短就再问下一家，
  /// 拿最长的那份（最多试三家，别为了凑数把首页拖慢）。
  Future<List<Song>> _songsOf(CatalogBucket bucket, int count) async {
    var best = const <Song>[];
    var tried = 0;
    for (final item in bucket.items) {
      if (tried >= 3) break;
      tried++;
      try {
        final songs = await SourceRuntime.collectionSongs(
          item.collection,
        ).timeout(_listBudget);
        if (songs.length > best.length) best = songs;
        if (best.length >= count) break;
      } catch (_) {
        // 这家取不到就换下一家，别让整排空着。
      }
    }
    return best.length <= count ? best : best.sublist(0, count);
  }

  /// 推荐歌单：这个分类下各家的歌单合并、跨源去重。
  Future<List<CatalogItem>> _sheetsOf(CatalogBucket tag, int count) async {
    final lists = await Future.wait(
      tag.items.map((item) async {
        try {
          final sheets = await SourceRuntime.recommendSheets(
            item.collection,
          ).timeout(_listBudget);
          return sheets
              .map(
                (sheet) => CatalogItem(
                  source: item.source,
                  sourceName: item.sourceName,
                  collection: sheet,
                ),
              )
              .toList(growable: false);
        } catch (_) {
          return const <CatalogItem>[];
        }
      }),
    );
    final merged = dedupeSheets(lists.expand((list) => list).toList());
    return merged.length <= count ? merged : merged.sublist(0, count);
  }
}
