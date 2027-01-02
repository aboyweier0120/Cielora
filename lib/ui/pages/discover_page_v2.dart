import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../sources/catalog_aggregator.dart';
import '../../sources/music_source.dart';
import '../../sources/source_display_name.dart';
import '../../sources/source_runtime.dart';
import '../../services/home_feed_service.dart';
import '../../services/source_catalog_service.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';
import '../navigation/content_route.dart';
import '../widgets/collection_cover.dart';
import '../widgets/glass_page.dart';
import '../widgets/glass_surface.dart';
import '../widgets/toast.dart';
import 'source_catalog_page.dart';

/// 发现页 C-1「分源视角」（线稿 2026-12-31 定稿）。
///
/// 与首页的分工：
/// - **首页**＝各源合成一张，给你听；
/// - **发现**＝同一个榜，不同源各自怎么排（按源对照）+ 按标签逛。
///
/// 所以这一页不再有「推荐歌单封面墙」——那属于首页。整页只有三块：
/// 头部源 chip、Hero（当前源 × 热榜）、右列三卡、标签墙。
///
/// 版面（1336×864 真实值）：内容区 1096×720，左右内边距 26 → 可用宽 1044；
/// Hero 664×300、右列 364×92×3、标签块 164×80 六列三行。断点按**可用宽**判，
/// 不新造阈值：≥1044 原尺寸 / ≥900 收起一档 / ≥700 上下排 / 余下单列。
class DiscoverPageV2 extends StatefulWidget {
  const DiscoverPageV2({
    super.key,
    required this.player,
    required this.auth,
    this.onSearchSinger,
  });

  final PlayerController player;
  final AuthController auth;

  /// 「搜歌手」卡的点击出口：由外壳拉起搜索框、并把结果分类锁在歌手。
  final VoidCallback? onSearchSinger;

  @override
  State<DiscoverPageV2> createState() => _DiscoverPageV2State();
}

class _DiscoverPageV2State extends State<DiscoverPageV2> {
  /// Hero 预览曲目缓存：切源回来不用再问一次插件。
  static String _previewKey(String bucketKey, String sourceId) =>
      'discover-hero:$bucketKey@$sourceId';

  /// 曲目预览的预算，跟二级页单源预算同一档。
  static const Duration _previewBudget = Duration(seconds: 6);

  /// Hero 预览取几首：宽屏要填满 5 行，取 6 首留一档余量（窄屏少显示几行）。
  static const int _heroPreviewLimit = 6;

  CatalogSnapshot? _snapshot;
  bool _loading = true;

  /// 当前选中的源（头部 chip 的选中态）。
  String? _sourceId;

  /// Hero 里当前源这个榜的前几首（没有就整块不渲染，不留空行）。
  List<Song> _heroSongs = const <Song>[];
  bool _heroLoading = false;

  /// 「播放全部」点了之后要等整榜回来，按钮里换转圈但尺寸不变。
  bool _playAllPending = false;

  /// 切源时自增，丢弃过期的预览回调。
  int _heroSeq = 0;

  /// Hero 卡的悬停态（整卡可点，鼠标进来给一点底色，让人看得出能点）。
  bool _heroHover = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool force = false}) async {
    setState(() {
      _loading = true;
    });
    final snapshot = await SourceCatalogService.instance.load(force: force);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _snapshot = snapshot;
      _sourceId = _resolveSource(snapshot, _sourceId);
    });
    _loadHeroPreview();
  }

  // ------------------------------------------------------------ 派生数据

  /// 可用源：在榜单或分类里露过脸的源，按出现顺序。
  List<MusicSource> _usableSources(CatalogSnapshot snapshot) {
    final seen = <String>{};
    final list = <MusicSource>[];
    for (final bucket in <CatalogBucket>[
      ...snapshot.rankBuckets,
      ...snapshot.tagBuckets,
    ]) {
      for (final item in bucket.items) {
        if (seen.add(item.source.id)) list.add(item.source);
      }
    }
    return list;
  }

  /// 默认源：保持当前选择，失效了就落到第一个可用源。
  String? _resolveSource(CatalogSnapshot snapshot, String? current) {
    final usable = _usableSources(snapshot);
    if (usable.isEmpty) return null;
    if (current != null && usable.any((s) => s.id == current)) return current;
    return usable.first.id;
  }

  /// Hero 跟着「热歌」走（线稿标题就是热歌榜）；没有热歌就落默认榜。
  CatalogBucket? _heroBucket(CatalogSnapshot snapshot) {
    for (final bucket in snapshot.rankBuckets) {
      if (bucket.title.contains('热歌')) return bucket;
    }
    if (snapshot.rankBuckets.isEmpty) return null;
    return snapshot.rankBuckets[defaultRankIndex(snapshot.rankBuckets)];
  }

  /// 当前源在这张榜上的那一份；null = 这个源没提供这张榜。
  CatalogItem? _itemOf(CatalogBucket? bucket, String? sourceId) {
    if (bucket == null || sourceId == null) return null;
    for (final item in bucket.items) {
      if (item.source.id == sourceId) return item;
    }
    return null;
  }

  CatalogBucket? _surgeBucket(CatalogSnapshot snapshot) {
    for (final bucket in snapshot.rankBuckets) {
      if (bucket.title.contains('飙升')) return bucket;
    }
    return null;
  }

  /// Hero 拼贴素材：同一桶内各源同榜的封面（当前源优先），最多 4 张。
  List<String?> _coversOf(CatalogBucket? bucket, String? sourceId) {
    if (bucket == null) return const <String?>[];
    final ordered = <CatalogItem>[
      for (final item in bucket.items)
        if (item.source.id == sourceId) item,
      for (final item in bucket.items)
        if (item.source.id != sourceId) item,
    ];
    final urls = <String?>[];
    for (final item in ordered) {
      final cover = item.collection.coverUrl?.trim();
      if (cover == null || cover.isEmpty || urls.contains(cover)) continue;
      urls.add(cover);
      if (urls.length >= 4) break;
    }
    return urls;
  }

  // ------------------------------------------------------------ 取数

  /// Hero 三行曲目：优先复用首页已经算好的热歌榜，其次问一次当前源这张榜。
  Future<void> _loadHeroPreview() async {
    final snapshot = _snapshot;
    if (snapshot == null) return;
    final bucket = _heroBucket(snapshot);
    final item = _itemOf(bucket, _sourceId);
    final seq = ++_heroSeq;
    if (bucket == null || item == null) {
      setState(() {
        _heroSongs = const <Song>[];
        _heroLoading = false;
      });
      return;
    }

    final cacheKey = _previewKey(bucket.key, item.source.id);
    final cached = CatalogCache.read<List<Song>>(cacheKey);
    if (cached != null) {
      setState(() {
        _heroSongs = cached;
        _heroLoading = false;
      });
      return;
    }

    // 首页算过同一份就直接拿：发现页不该为了三行字在首帧再打一圈插件。
    final feed = HomeFeedService.instance.cached;
    if (feed != null &&
        feed.hotBoard?.source.id == item.source.id &&
        feed.hotBoard?.collection.id == item.collection.id &&
        feed.hotSongs.isNotEmpty) {
      final preview = feed.hotSongs.take(_heroPreviewLimit).toList(growable: false);
      CatalogCache.write(cacheKey, preview);
      setState(() {
        _heroSongs = preview;
        _heroLoading = false;
      });
      return;
    }

    setState(() {
      _heroLoading = true;
    });
    try {
      final songs = await SourceRuntime.collectionSongs(
        item.collection,
      ).timeout(_previewBudget);
      if (!mounted || seq != _heroSeq) return;
      final preview = songs.take(_heroPreviewLimit).toList(growable: false);
      CatalogCache.write(cacheKey, preview);
      setState(() {
        _heroSongs = preview;
        _heroLoading = false;
      });
    } catch (_) {
      // 取不到就整块不渲染曲目行，Hero 高度不变、按钮位置也不动。
      if (!mounted || seq != _heroSeq) return;
      setState(() {
        _heroSongs = const <Song>[];
        _heroLoading = false;
      });
    }
  }

  /// 「播放全部」：手上只有 3 首预览，真正要播就把整榜拉回来。
  Future<void> _playAll(CatalogItem? item) async {
    if (_playAllPending) return;
    if (item == null) {
      Toast.info('这个源没有提供这张榜，换一个源或点开看全部榜单');
      return;
    }
    final fullKey = _fullKey(item);
    final cached = CatalogCache.read<List<Song>>(fullKey);
    if (cached != null && cached.isNotEmpty) {
      _startQueue(cached, item);
      return;
    }
    setState(() => _playAllPending = true);
    try {
      final songs = await SourceRuntime.collectionSongs(
        item.collection,
      ).timeout(_previewBudget);
      if (!mounted) return;
      if (songs.isEmpty) {
        Toast.info('这个榜没取到曲目，插件可能暂时不可用');
        return;
      }
      CatalogCache.write(fullKey, songs);
      _startQueue(songs, item);
    } catch (error) {
      if (mounted) Toast.info('取曲目失败：${SourceRuntime.describeError(error)}');
    } finally {
      if (mounted) setState(() => _playAllPending = false);
    }
  }

  String _fullKey(CatalogItem item) =>
      'discover-full:${_heroBucketKey()}@${item.source.id}';

  String _heroBucketKey() {
    final snapshot = _snapshot;
    if (snapshot == null) return '';
    return _heroBucket(snapshot)?.key ?? '';
  }

  void _startQueue(List<Song> songs, CatalogItem item) {
    final playable = songs.where((song) => !song.needsVip).toList(growable: false);
    if (playable.isEmpty) {
      Toast.info('这张榜里都是会员曲目，插件取不到播放地址');
      return;
    }
    widget.player.playSong(playable.first, queue: playable);
    Toast.success(
      '${shortSourceName(item.sourceName)} · ${item.collection.title}：${playable.length} 首',
    );
  }

  void _openCatalog({
    required int tab,
    required String title,
    String? rankKey,
    String? tagKey,
  }) {
    Navigator.of(context).push(
      contentRoute<void>(
        title: title,
        // 目录页宽屏自带左栏（排行榜 / 各标签列），顶栏中段留空。
        titleOptionalOnWide: true,
        builder: (_) => SourceCatalogPage(
          player: widget.player,
          auth: widget.auth,
          title: title,
          initialTab: tab,
          initialRankKey: rankKey,
          initialTagKey: tagKey,
          // 顶上选了哪家源，进二级页就该是哪家出的那份，不能又跳回默认。
          initialSourceId: _sourceId,
          embedded: true,
        ),
      ),
    );
  }

  void _selectSource(String id) {
    if (_sourceId == id) return;
    setState(() {
      _sourceId = id;
      _heroSongs = const <Song>[];
    });
    _loadHeroPreview();
  }

  // ------------------------------------------------------------ 版面

  @override
  Widget build(BuildContext context) {
    final padding = SkeletonScope.breakpointOf(context).contentPadding;
    final contentWidth = SkeletonScope.widthOf(context);
    final usableWidth = math.max(
      0.0,
      contentWidth - padding.left - padding.right,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // 一屏装下（2027-01-01 用户要求）：源条 + 主推大卡 + 两排分类标签
        // 整块落在视口里，不留被裁掉的半排，也不在面板底下留一条空带。
        final tagsGap = 12.0;
        // 2027-01-01 实测校正：原来 158 少算了标签区标题行（kicker 行 22 + 8 间距）
        // 和侧栏卡与标签区之间的 16，矮窗口下最后一排标签会被面板下沿切掉 30+ px。
        const otherChrome = 202.0; // 上下留白 46 + 12 + 16 + 22 + 8 + 源条 54 + 标签标题 44
        // 矮窗口（1024×720 这类）下两排标签 + 主推卡 + 源条根本装不进去，
        // 硬塞会把第二排切一半。矮窗口只铺一排，和首页收掉「推荐歌单」同一口径：
        // 装不下就降级，不留半截。
        final tagRows = constraints.maxHeight < 620 ? 1 : 2;
        final heroH = (constraints.maxHeight * (tagRows == 1 ? .38 : .46))
            .clamp(tagRows == 1 ? 208.0 : 196.0, 340.0);
        final tagH =
            ((constraints.maxHeight - otherChrome - heroH - tagsGap * (tagRows - 1)) /
                    tagRows)
                .clamp(72.0, 104.0);
        final metrics = _C1Metrics.of(
          usableWidth,
          heroHeightOverride: heroH,
          tagHeightOverride: tagH,
          tagRowsOverride: tagRows,
        );
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(padding.left, 22, padding.right, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_loading)
                ..._skeletonSlivers(metrics)
              else
                ..._contentSlivers(metrics),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _skeletonSlivers(_C1Metrics metrics) {
    return [
      _Header(
        metrics: metrics,
        sources: const <MusicSource>[],
        selectedId: null,
        onSelect: (_) {},
        onRefresh: null,
        loading: true,
      ),
      const SizedBox(height: 12),
      _heroCard(
        metrics: metrics,
        bucket: null,
        item: null,
        loading: true,
        songs: const <Song>[],
        onPlayAll: () {},
        onCompare: () {},
        onOpen: () {},
      ),
      const SizedBox(height: 16),
      _tagHeader(metrics: metrics, onMore: null),
      const SizedBox(height: 8),
      _tagGrid(
        metrics: metrics,
        tags: const <CatalogBucket>[],
        loading: true,
        onTap: (_) {},
      ),
    ];
  }

  List<Widget> _contentSlivers(_C1Metrics metrics) {
    final snapshot = _snapshot;
    if (snapshot == null) return const <Widget>[];
    if (snapshot.error != null) {
      return [
        SizedBox(
          height: math.max(240, metrics.heroHeight + 80),
          child: Center(
            child: GlassEmptyState(
              icon: Icons.extension_outlined,
              title: '这里还没有内容',
              message: snapshot.error!,
              actionLabel: '重新加载',
              onAction: () => _load(force: true),
            ),
          ),
        ),
      ];
    }

    final usable = _usableSources(snapshot);
    final heroBucket = _heroBucket(snapshot);
    final heroItem = _itemOf(heroBucket, _sourceId);

    return [
      _Header(
        metrics: metrics,
        sources: usable,
        selectedId: _sourceId,
        onSelect: _selectSource,
        onRefresh: () => _load(force: true),
        loading: false,
      ),
      const SizedBox(height: 12),
      metrics.stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _heroCard(
                  metrics: metrics,
                  bucket: heroBucket,
                  item: heroItem,
                  loading: _heroLoading,
                  songs: _heroSongs,
                  onPlayAll: () => _playAll(heroItem),
                  onCompare: () => heroBucket == null
                      ? _openCatalog(tab: 0, title: '全部榜单')
                      : _openCatalog(
                          tab: 0,
                          title: heroBucket.title,
                          rankKey: heroBucket.key,
                        ),
                  onOpen: () => heroBucket == null
                      ? _openCatalog(tab: 0, title: '全部榜单')
                      : _openCatalog(
                          tab: 0,
                          title: heroBucket.title,
                          rankKey: heroBucket.key,
                        ),
                  playAllPending: _playAllPending,
                ),
                const SizedBox(height: 12),
                _sideColumn(metrics: metrics, snapshot: snapshot, horizontal: true),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: metrics.heroWidth,
                  child: _heroCard(
                    metrics: metrics,
                    bucket: heroBucket,
                    item: heroItem,
                    loading: _heroLoading,
                    songs: _heroSongs,
                    onPlayAll: () => _playAll(heroItem),
                    onCompare: () => heroBucket == null
                        ? _openCatalog(tab: 0, title: '全部榜单')
                        : _openCatalog(
                            tab: 0,
                            title: heroBucket.title,
                            rankKey: heroBucket.key,
                          ),
                    onOpen: () => heroBucket == null
                        ? _openCatalog(tab: 0, title: '全部榜单')
                        : _openCatalog(
                            tab: 0,
                            title: heroBucket.title,
                            rankKey: heroBucket.key,
                          ),
                    playAllPending: _playAllPending,
                  ),
                ),
                SizedBox(width: metrics.heroGap),
                SizedBox(
                  width: metrics.sideWidth,
                  child: _sideColumn(
                    metrics: metrics,
                    snapshot: snapshot,
                    horizontal: false,
                  ),
                ),
              ],
            ),
      const SizedBox(height: 16),
      _tagHeader(
        metrics: metrics,
        onMore: snapshot.tagBuckets.isEmpty
            ? null
            : () => _openCatalog(tab: 1, title: '推荐歌单'),
      ),
      const SizedBox(height: 8),
      _tagGrid(
        metrics: metrics,
        tags: snapshot.tagBuckets,
        loading: false,
        onTap: (bucket) => _openCatalog(
          tab: 1,
          title: bucket.title,
          tagKey: bucket.key,
        ),
      ),
    ];
  }

  // ------------------------------------------------------------ 右列

  Widget _sideColumn({
    required _C1Metrics metrics,
    required CatalogSnapshot snapshot,
    required bool horizontal,
  }) {
    final surge = _surgeBucket(snapshot);
    final surgeItem = _itemOf(surge, _sourceId);
    final cards = <Widget>[
      _SideCard(
        metrics: metrics,
        icon: const _RankBars(),
        title: '全部榜单',
        subtitle: '${snapshot.rankBuckets.length} 个榜 · '
            '${_usableSources(snapshot).length} 个源 · 按源分组',
        trailing: '进入 →',
        onTap: () => _openCatalog(tab: 0, title: '全部榜单'),
      ),
      _SideCard(
        metrics: metrics,
        icon: const _SingerSearchIcon(),
        title: '搜歌手',
        subtitle: '按名字搜 · 直接看 TA 的歌',
        trailing: '进入 →',
        onTap: () {
          // 协议里没有「按字母列歌手」这种接口，只有「给名字找这个人」。
          // 所以这张卡做的是：拉起搜索框并把结果分类锁在歌手。
          final open = widget.onSearchSinger;
          if (open != null) {
            open();
          } else {
            Toast.info('在顶栏搜索框输入歌手名，结果里选「歌手」分类');
          }
        },
      ),
      _SideCard(
        metrics: metrics,
        icon: CollectionCover(
          title: surge?.title ?? '飙升榜',
          covers: _coversOf(surge, _sourceId),
          size: metrics.sideIcon,
          radius: 9,
          sourceMissing: snapshot.rankBuckets.isNotEmpty && surgeItem == null,
          cacheWidth: 160,
        ),
        title: surge?.title.contains('飙升') == true ? surge!.title : '飙升榜',
        subtitle: surge == null
            ? '当前源未提供此榜'
            : '24 小时涨幅 · ${surge.items.length}/${_usableSources(snapshot).length} 源提供',
        warning: surge == null || surgeItem == null,
        onTap: () => surge == null
            ? _openCatalog(tab: 0, title: '全部榜单')
            : _openCatalog(
                tab: 0,
                title: surge.title,
                rankKey: surge.key,
              ),
      ),
    ];

    if (!horizontal) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            cards[i],
          ],
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                cards[i],
              ],
            ],
          );
        }
        final width = (constraints.maxWidth - 24) / 3;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(width: 12),
              SizedBox(width: width, child: cards[i]),
            ],
          ],
        );
      },
    );
  }

  // ------------------------------------------------------------ 标签墙

  Widget _tagHeader({required _C1Metrics metrics, VoidCallback? onMore}) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 22,
      child: Row(
        children: [
          const Text(
            '歌单分类 · 按标签逛',
            style: TextStyle(
              fontSize: 15,
              height: 1.2,
              fontWeight: FontWeight.w700,
              letterSpacing: .2,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '曲风 / 场景 / 地区，标签数与计数都由源给',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          if (onMore != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onMore,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Text(
                  '更多标签 →',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tagGrid({
    required _C1Metrics metrics,
    required List<CatalogBucket> tags,
    required bool loading,
    required void Function(CatalogBucket) onTap,
  }) {
    final count = loading ? metrics.tagColumns * metrics.tagRows : tags.length;
    if (count == 0) {
      // 没有任何标签：整块不渲染，不留一块白（下方内容自然上移）。
      return const SizedBox.shrink();
    }
    // 「一屏两排」不能靠 metrics.tagColumns 推算列数：实测可用宽和外面
    // 算的不完全一致，按估算列数铺会多出一排、第三排被视口裁掉。
    // 这里按真实可用宽重算列宽，保证正好两排铺满一行。
    return LayoutBuilder(
      builder: (context, constraints) {
        final gap = metrics.tagGap;
        final maxW = constraints.maxWidth;
        final perRow = math.max(
          2,
          math.min(8, ((maxW + gap) / (164 + gap)).floor()),
        );
        final cardW = (maxW - gap * (perRow - 1)) / perRow;
        final shown = math.min(count, perRow * metrics.tagRows);
        final items = <Widget>[
          for (var i = 0; i < shown; i++)
            SizedBox(
              width: cardW,
              height: metrics.tagHeight,
              child: loading
                  ? _TagSkeleton()
                  : _TagCard(
                      bucket: tags[i],
                      kicker: _tagKicker(tags[i]),
                      onTap: () => onTap(tags[i]),
                    ),
            ),
        ];
        return Wrap(spacing: gap, runSpacing: gap, children: items);
      },
    );
  }

  /// 标签块的左上角小字：只判断能确定的那几类，不确定就写「分类」。
  static String _tagKicker(CatalogBucket bucket) {
    if (bucket.title.contains('每日')) return '每日';
    if (bucket.title.contains('推荐') || bucket.title.contains('精选')) {
      return '推荐';
    }
    return '分类';
  }

  // ------------------------------------------------------------ Hero

  Widget _heroCard({
    required _C1Metrics metrics,
    required CatalogBucket? bucket,
    required CatalogItem? item,
    required bool loading,
    required List<Song> songs,
    required VoidCallback onPlayAll,
    required VoidCallback onCompare,
    required VoidCallback onOpen,
    bool playAllPending = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final title = bucket?.title ?? '热歌榜';
    final covers = _coversOf(bucket, _sourceId);
    final hasItem = item != null;
    final rows = metrics.heroSongRows;
    final visibleSongs = math.min(rows, songs.length);
    final textLeft = metrics.heroPadding + metrics.heroCover + 24;

    final subtitle = hasItem
        ? <String>[
            // 和顶上的源 chip 同一套字，别这里长名那里短名。
            shortSourceName(item.sourceName),
            if ((item.collection.subtitle ?? '').trim().isNotEmpty)
              item.collection.subtitle!.trim(),
          ].join(' · ')
        : '当前源未提供此榜';

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _heroHover = true),
      onExit: (_) => setState(() => _heroHover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onOpen,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.ease,
          height: metrics.heroHeight,
          decoration: glassCardDecoration(
            context,
            hovered: _heroHover,
            radius: AppRadius.md,
          ),
          child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final textWidth = math.max(0.0, width - textLeft - metrics.heroPadding);
          return Stack(
            children: [
              Positioned(
                left: metrics.heroPadding,
                // 封面比文本列矮的时候上下居中，不做「上贴边、下留空」。
                top: math.max(0, (metrics.heroHeight - metrics.heroCover) / 2),
                child: CollectionCover(
                  title: title,
                  covers: covers,
                  size: metrics.heroCover,
                  radius: 9,
                  loading: loading,
                  sourceMissing: bucket != null && !hasItem && !loading,
                  cacheWidth: 400,
                ),
              ),
              Positioned(
                left: textLeft,
                top: metrics.heroPadding,
                width: textWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _Kicker(hasItem ? '榜单 · 按源' : '榜单 · 缺'),
                        const Spacer(),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onOpen,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                                vertical: 2,
                              ),
                              child: Text(
                                '查看全部 ›',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _StatusDot(ok: hasItem),
                      ],
                    ),
                    SizedBox(height: metrics.heroTitleGap),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: metrics.heroTitleSize,
                        height: 1.15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: .5,
                        color: scheme.onSurface,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (loading && rows > 0) ...[
                      const SizedBox(height: 14),
                      for (var i = 0; i < rows; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Container(
                            height: 14,
                            width: textWidth * .8,
                            decoration: BoxDecoration(
                              color: scheme.onSurface.withValues(alpha: .06),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                    ] else if (visibleSongs > 0) ...[
                      const SizedBox(height: 14),
                      for (var i = 0; i < visibleSongs; i++)
                        _HeroSongRow(index: i, song: songs[i]),
                    ],
                  ],
                ),
              ),
              Positioned(
                left: textLeft,
                bottom: metrics.heroPadding,
                width: textWidth,
                child: _heroActions(
                  metrics: metrics,
                  hasItem: hasItem,
                  hasSongs: visibleSongs > 0,
                  pending: playAllPending,
                  onPlayAll: hasItem ? onPlayAll : onOpen,
                  onCompare: onCompare,
                ),
              ),
              // 「源差异」那行（线稿 Hero 底部）：需要跨源同名曲排名聚合，
              // 本轮没有这个数据，永远不渲染，不留空白。
            ],
          );
        },
          ),
        ),
      ),
    );
  }

  Widget _heroActions({
    required _C1Metrics metrics,
    required bool hasItem,
    required bool hasSongs,
    required bool pending,
    required VoidCallback onPlayAll,
    required VoidCallback onCompare,
  }) {
    return Row(
      children: [
        _PillButton(
          primary: true,
          pending: pending,
          label: hasItem ? '播放全部' : '点开看',
          onTap: onPlayAll,
        ),
        if (metrics.heroSongRows > 0) ...[
          const SizedBox(width: 8),
          _PillButton(
            primary: false,
            label: '换源对照',
            onTap: onCompare,
          ),
        ],
      ],
    );
  }
}

// ==================================================================== 头部

class _Header extends StatelessWidget {
  const _Header({
    required this.metrics,
    required this.sources,
    required this.selectedId,
    required this.onSelect,
    required this.onRefresh,
    required this.loading,
  });

  final _C1Metrics metrics;
  final List<MusicSource> sources;
  final String? selectedId;
  final void Function(String id) onSelect;
  final VoidCallback? onRefresh;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const title = Text(
      '热榜 · 按源',
      style: TextStyle(
        fontSize: 15,
        height: 1.2,
        fontWeight: FontWeight.w700,
        letterSpacing: .2,
      ),
    );

    final chips = _chipStrip(scheme);
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          title,
          const SizedBox(width: 14),
          Expanded(child: chips),
        ],
      ),
    );
  }

  Widget _chipStrip(ColorScheme scheme) {
    final status = _statusLine(scheme);
    // 插件里的名字太长（「【推荐】酷我(念心音源)」「migu(Domdkw)」），
    // 这里只把显示名缩短，原始 name 仍原样保留在插件里。
    final labels = shortSourceNames(
      sources.map((source) => source.name).toList(growable: false),
    );
    return Row(
      children: [
        // chips 占满左侧剩余宽度、多了就横滚；状态与刷新固定贴右，窄窗口也不会压到 chip 上。
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < sources.length; i++) ...[
                  _SourceChip(
                    label: labels[i],
                    fullLabel: sources[i].name,
                    selected: sources[i].id == selectedId,
                    onTap: () => onSelect(sources[i].id),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ),
        if (status != null) ...[const SizedBox(width: 8), status],
        const SizedBox(width: 8),
        _RefreshButton(onTap: loading ? null : onRefresh, loading: loading),
      ],
    );
  }

  Widget? _statusLine(ColorScheme scheme) {
    if (loading) {
      return Container(
        width: 84,
        height: 10,
        decoration: BoxDecoration(
          color: scheme.onSurface.withValues(alpha: .06),
          borderRadius: BorderRadius.circular(4),
        ),
      );
    }
    if (sources.isEmpty) return null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: const Color(0xFF34C759),
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '${sources.length} 源可用',
          style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _SourceChip extends StatefulWidget {
  const _SourceChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.fullLabel,
  });

  final String label;

  /// 插件里的原始名字，悬停时用 tooltip 露出来（精简过就看不出是哪个源了）。
  final String? fullLabel;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SourceChip> createState() => _SourceChipState();
}

class _SourceChipState extends State<_SourceChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = widget.selected;
    final background = selected
        ? scheme.onSurface
        : _hover
        ? scheme.onSurface.withValues(alpha: .06)
        : Colors.transparent;
    final textColor = selected ? scheme.surface : scheme.onSurfaceVariant;
    final chip = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.ease,
          height: 28,
          constraints: const BoxConstraints(maxWidth: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(
              color: selected
                  ? Colors.transparent
                  : scheme.outlineVariant.withValues(alpha: .8),
            ),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: textColor,
            ),
          ),
        ),
      ),
    );
    final full = widget.fullLabel;
    if (full == null || full == widget.label) return chip;
    return Tooltip(message: full, waitDuration: const Duration(milliseconds: 400), child: chip);
  }
}

/// 刷新按钮。
class _RefreshButton extends StatefulWidget {
  const _RefreshButton({required this.onTap, required this.loading});

  final VoidCallback? onTap;
  final bool loading;

  @override
  State<_RefreshButton> createState() => _RefreshButtonState();
}

class _RefreshButtonState extends State<_RefreshButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: widget.onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.ease,
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover
                ? scheme.onSurface.withValues(alpha: .06)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: .8),
            ),
          ),
          child: widget.loading
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: scheme.onSurfaceVariant,
                  ),
                )
              : Icon(
                  Icons.refresh_rounded,
                  size: 16,
                  color: scheme.onSurfaceVariant,
                ),
        ),
      ),
    );
  }
}

// ==================================================================== 小件

class _Kicker extends StatelessWidget {
  const _Kicker(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: .04),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .8)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10,
          height: 1.4,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.ok});

  final bool ok;

  @override
  Widget build(BuildContext context) {
    final color = ok ? const Color(0xFF34C759) : const Color(0xFFE0A54A);
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _HeroSongRow extends StatelessWidget {
  const _HeroSongRow({required this.index, required this.song});

  final int index;
  final Song song;

  static String _mmss(Duration? duration) {
    if (duration == null) return '';
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 20,
      child: Row(
        children: [
          SizedBox(
            width: 14,
            child: Text(
              '${index + 1}',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 10,
                color: scheme.onSurfaceVariant.withValues(alpha: .8),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              song.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _mmss(song.duration),
            style: TextStyle(
              fontSize: 10.5,
              color: scheme.onSurfaceVariant.withValues(alpha: .8),
            ),
          ),
        ],
      ),
    );
  }
}

class _PillButton extends StatefulWidget {
  const _PillButton({
    required this.label,
    required this.onTap,
    this.primary = false,
    this.pending = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool primary;
  final bool pending;

  @override
  State<_PillButton> createState() => _PillButtonState();
}

class _PillButtonState extends State<_PillButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = widget.primary
        ? (_hover ? scheme.onSurface.withValues(alpha: .86) : scheme.onSurface)
        : (_hover ? scheme.onSurface.withValues(alpha: .06) : Colors.transparent);
    final foreground = widget.primary ? scheme.surface : scheme.onSurface;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.pending ? null : widget.onTap,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.ease,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(
              color: widget.primary
                  ? Colors.transparent
                  : scheme.outlineVariant.withValues(alpha: .9),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.pending)
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: foreground,
                  ),
                )
              else
                Icon(
                  widget.primary
                      ? Icons.play_arrow_rounded
                      : Icons.swap_horiz_rounded,
                  size: 16,
                  color: foreground,
                ),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================================================================== 右列卡

class _SideCard extends StatefulWidget {
  const _SideCard({
    required this.metrics,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailing,
    this.warning = false,
  });

  final _C1Metrics metrics;
  final Widget icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? trailing;
  final bool warning;

  @override
  State<_SideCard> createState() => _SideCardState();
}

class _SideCardState extends State<_SideCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final iconSize = widget.metrics.sideIcon;
    final textLeft = 12 + iconSize + 14;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.ease,
          height: 92,
          // 和首页榜单大卡同一套材料：玻璃不是「铺一块 surface」，
          // 而是半透面 + 棱 + 落影，这样一屏里的卡才像同一块玻璃切下来的。
          decoration: glassCardDecoration(
            context,
            hovered: _hover,
            radius: AppRadius.md,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = math.max(
                0.0,
                constraints.maxWidth - textLeft - 12,
              );
              return Stack(
                children: [
                  Positioned(
                    left: 12,
                    top: 12,
                    child: SizedBox(
                      width: iconSize,
                      height: iconSize,
                      child: widget.icon,
                    ),
                  ),
                  Positioned(
                    left: textLeft,
                    top: 14,
                    width: width,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                widget.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.2,
                                  fontWeight: FontWeight.w700,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                            if (widget.trailing != null)
                              Text(
                                widget.trailing!,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.onSurfaceVariant,
                                ),
                              )
                            else
                              _StatusDot(ok: !widget.warning),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          widget.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 「全部榜单」的图标：四根从高到低的圆头竖条（排行榜）。
///
/// 2026-12-31 换掉原来的 9 个灰方块九宫格 —— 那个看不出是什么，
/// 用户拍板用这一版竖条（线稿 D-1 备选 A）。
class _RankBars extends StatelessWidget {
  const _RankBars();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.maxWidth;
        final barWidth = side * .11;
        final gap = side * .06;
        final heights = <double>[
          side * .50,
          side * .38,
          side * .26,
          side * .15,
        ];
        final alphas = <double>[.58, .36, .27, .20];
        return DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.onSurface.withValues(alpha: .05),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Padding(
            padding: EdgeInsets.only(bottom: side * .21),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < heights.length; i++) ...[
                  if (i > 0) SizedBox(width: gap),
                  Container(
                    width: barWidth,
                    height: heights[i],
                    decoration: BoxDecoration(
                      color: scheme.onSurface.withValues(alpha: alphas[i]),
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(barWidth / 2),
                        bottom: Radius.circular(barWidth / 4),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 「搜歌手」的图标：三个人形，前排一个实心、身后两个淡影。
///
/// 画法与右列「全部榜单」的四根竖条是同一套：实心块、一组同类形状、
/// 由大到小、透明度递减、底对齐。只是把「竖条」换成「人」——
/// 竖条说的是「一批榜」，这里说的是「一批歌手」。
class _SingerSearchIcon extends StatelessWidget {
  const _SingerSearchIcon();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        return DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.onSurface.withValues(alpha: .05),
            borderRadius: BorderRadius.circular(9),
          ),
          child: CustomPaint(
            size: Size.square(constraints.maxWidth),
            painter: _SingerGroupPainter(scheme.onSurface),
          ),
        );
      },
    );
  }
}

/// 把三个「人」画进 24 格坐标系，再等比缩到实际边长。
class _SingerGroupPainter extends CustomPainter {
  _SingerGroupPainter(this.color);

  final Color color;

  /// 三个人的 (起点 x, 底边 y, 缩放, 透明度)，坐标以 24 为单位。
  /// 顺序即绘制顺序：两个淡影先画，前排实心的最后压上去。
  static const List<(double, double, double, double)> _people =
      <(double, double, double, double)>[
    (3.0, 17.8, .70, .26),
    (16.6, 17.8, .66, .22),
    (8.7, 19.8, 1.0, .58),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 24;
    for (final (x, bottom, k, alpha) in _people) {
      final paint = Paint()..color = color.withValues(alpha: alpha);
      canvas.save();
      canvas.translate(x * u, bottom * u);
      canvas.scale(k);
      // 头
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(3.1 * u, -8.5 * u),
          width: 4.7 * u,
          height: 4.7 * u,
        ),
        paint,
      );
      // 肩：两侧收上、底边是平的，才不会缩到 56 时糊成两个圆蛋
      final shoulder = Path()
        ..moveTo(0, 0)
        ..lineTo(0, -2.2 * u)
        ..cubicTo(0, -4.9 * u, 1.3 * u, -6.1 * u, 3.1 * u, -6.1 * u)
        ..cubicTo(4.9 * u, -6.1 * u, 6.2 * u, -4.9 * u, 6.2 * u, -2.2 * u)
        ..lineTo(6.2 * u, 0)
        ..close();
      canvas.drawPath(shoulder, paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _SingerGroupPainter oldDelegate) =>
      oldDelegate.color != color;
}

// ==================================================================== 标签块

/// 标签块的加载态：一块灰卡 + 两条短线，铺满整块（不按 1:1 缩成方块）。
class _TagSkeleton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bar = scheme.onSurface.withValues(alpha: .06);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .6)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 28,
              height: 8,
              decoration: BoxDecoration(
                color: bar,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: 68,
              height: 12,
              decoration: BoxDecoration(
                color: bar,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const Spacer(),
            Container(
              width: 40,
              height: 8,
              decoration: BoxDecoration(
                color: bar,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TagCard extends StatefulWidget {
  const _TagCard({
    required this.bucket,
    required this.kicker,
    required this.onTap,
  });

  final CatalogBucket bucket;
  final String kicker;
  final VoidCallback onTap;

  @override
  State<_TagCard> createState() => _TagCardState();
}

class _TagCardState extends State<_TagCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.ease,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          // 和首页榜单大卡同一套材料：玻璃不是「铺一块 surface」，
          // 而是半透面 + 棱 + 落影，这样一屏里的卡才像同一块玻璃切下来的。
          decoration: glassCardDecoration(
            context,
            hovered: _hover,
            radius: AppRadius.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.kicker,
                style: TextStyle(
                  fontSize: 10,
                  height: 1.2,
                  letterSpacing: .3,
                  color: scheme.onSurfaceVariant.withValues(alpha: .75),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                widget.bucket.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
              const Spacer(),
              if (widget.bucket.badge.isNotEmpty)
                Text(
                  widget.bucket.badge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================================================================== 尺寸

/// C-1 版面的全部尺寸由这里出，页面里不再出现零散魔法数。
///
/// 口径是**可用宽**（内容宽减左右内边距），不是窗口宽：
/// 1336 窗口 → 内容 1096 → 减 26×2 → 1044，正好对上任务书的可用宽。
class _C1Metrics {
  const _C1Metrics({
    required this.usableWidth,
    required this.heroCover,
    required this.heroHeight,
    required this.heroTitleSize,
    required this.heroPadding,
    required this.heroSongRows,
    required this.sideWidth,
    required this.sideIcon,
    required this.tagColumns,
    required this.tagWidth,
    required this.tagHeight,
    required this.tagGap,
    required this.heroGap,
    this.tagRows = 2,
  });

  final double usableWidth;
  final double heroCover;
  final double heroHeight;
  final double heroTitleSize;
  final double heroPadding;
  final int heroSongRows;
  final double sideWidth;
  final double sideIcon;
  final int tagColumns;
  final double tagWidth;
  final double tagHeight;
  final double tagGap;
  final double heroGap;

  /// 标签铺几排：正常 2 排，矮窗口降到 1 排（避免第二排被视口切一半）。
  final int tagRows;

  bool get stacked => sideWidth == 0;

  /// 标题与 kicker 之间的间距（线稿 10，窄屏收一档）。
  double get heroTitleGap => heroTitleSize >= 28 ? 10 : 8;

  double get heroWidth =>
      stacked ? usableWidth : math.max(320.0, usableWidth - heroGap - sideWidth);

  static _C1Metrics of(
    double usableWidth, {
    double? heroHeightOverride,
    double? tagHeightOverride,
    int tagRowsOverride = 2,
  }) {
    const gap = 16.0;
    const tagGap = 12.0;

    if (usableWidth >= 1044) {
      // 线稿的 6×164 只在 1044 上精确成立；窗口更宽时多铺列，块宽跟着均分，
      // 保持「右侧不留一条空带」。
      final columns = ((usableWidth + tagGap) / (164 + tagGap)).floor().clamp(6, 8);
      return _C1Metrics(
        usableWidth: usableWidth,
        heroCover: 224,
        heroHeight: heroHeightOverride ?? 300,
        heroTitleSize: 30,
        heroPadding: 26,
        heroSongRows: 5,
        sideWidth: 364,
        sideIcon: 68,
        tagColumns: columns,
        tagWidth: (usableWidth - tagGap * (columns - 1)) / columns,
        tagHeight: tagHeightOverride ?? 80,
        tagGap: tagGap,
        heroGap: gap,
        tagRows: tagRowsOverride,
      );
    }
    if (usableWidth >= 900) {
      return _C1Metrics(
        usableWidth: usableWidth,
        heroCover: 160,
        heroHeight: heroHeightOverride ?? 280,
        heroTitleSize: 26,
        heroPadding: 22,
        heroSongRows: 4,
        sideWidth: 364,
        sideIcon: 68,
        tagColumns: 5,
        tagWidth: (usableWidth - tagGap * 4) / 5,
        tagHeight: tagHeightOverride ?? 80,
        tagGap: tagGap,
        heroGap: gap,
        tagRows: tagRowsOverride,
      );
    }
    if (usableWidth >= 700) {
      return _C1Metrics(
        usableWidth: usableWidth,
        heroCover: 160,
        heroHeight: heroHeightOverride ?? 240,
        heroTitleSize: 24,
        heroPadding: 20,
        heroSongRows: 2,
        sideWidth: 0,
        sideIcon: 56,
        tagColumns: 3,
        tagWidth: (usableWidth - tagGap * 2) / 3,
        tagHeight: tagHeightOverride ?? 80,
        tagGap: tagGap,
        heroGap: gap,
        tagRows: tagRowsOverride,
      );
    }
    return _C1Metrics(
      usableWidth: usableWidth,
      heroCover: 132,
      heroHeight: heroHeightOverride ?? 200,
      heroTitleSize: 22,
      heroPadding: 18,
      heroSongRows: 0,
      sideWidth: 0,
      sideIcon: 56,
      tagColumns: 2,
      tagWidth: (usableWidth - tagGap) / 2,
      tagHeight: tagHeightOverride ?? 72,
      tagGap: tagGap,
      heroGap: gap,
      tagRows: tagRowsOverride,
    );
  }
}
