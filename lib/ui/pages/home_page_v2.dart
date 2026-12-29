import 'dart:math';

import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/download_controller.dart';
import '../../controllers/local_music_controller.dart';
import '../../controllers/player_controller.dart';
import '../../controllers/theme_controller.dart';
import '../../models/music_models.dart';
import '../../services/app_events.dart';
import '../../services/cache_service.dart';
import '../../services/home_feed_service.dart';
import '../../services/music_api.dart';
import '../../services/playback_history_service.dart';
import '../../sources/catalog_aggregator.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';
import '../widgets/toast.dart';
import 'collection_detail_page.dart';
import 'source_catalog_page.dart';
import 'daily_mix_page.dart';
import '../navigation/content_route.dart';

/// Cielora 首页（按 docs/information-architecture.md 落地）。
///
/// 版面契约（用户 2026-12-28 定稿）：
/// 1. **尽量一屏放完**——1336×864 下不滚动就能看到三张可播卡 + 热歌榜 + 下半两栏。
/// 2. 三张可播卡：每日推荐 / 私人漫游 / 熟歌模式，点一下直接开播。
/// 3. 热歌榜整行、**横向可滑**；新歌榜与推荐歌单各占半栏、各自横向可滑。
///    行尾露半张卡告诉用户「还有更多」，翻页箭头放在标题行右侧，不遮挡卡片。
///
/// 这一版仍是版面骨架：熟歌模式已接本地播放历史真开播，其余两张与三个模块的
/// 取数留到「音源打通」阶段接入。
class HomePageV2 extends StatefulWidget {
  const HomePageV2({
    super.key,
    required this.api,
    required this.auth,
    required this.player,
    required this.cache,
    required this.theme,
    required this.downloads,
    required this.localMusic,
  });

  final MusicApi api;
  final AuthController auth;
  final PlayerController player;
  final CacheService cache;
  final ThemeController theme;
  final DownloadController downloads;
  final LocalMusicController localMusic;

  @override
  State<HomePageV2> createState() => _HomePageV2State();
}

class _HomePageV2State extends State<HomePageV2> {
  List<Song> _history = const <Song>[];
  bool _loadingHistory = true;

  /// 三排的真实内容（聚合各源榜单与推荐歌单，点播时才去要地址）。
  HomeFeed? _feed;

  bool get _feedReady => _feed != null && !_feed!.isEmpty;

  // ---- 一屏布局的四个关键尺寸（改这里就能整体缩放首页）----
  /// 可播卡高度。
  static const double _playCardHeight = 176;

  /// 整行模块的卡片边长（热歌榜）。
  static const double _wideCardSize = 172;

  /// 半栏模块的卡片边长（新歌榜 / 推荐歌单）。
  static const double _halfCardSize = 124;

  /// 卡片下方文字区高度。
  static const double _cardTextHeight = 28;

  /// 模块之间 / 半栏之间的留白。
  static const double _rowGap = 20;

  @override
  void initState() {
    super.initState();
    PlaybackHistoryService.revision.addListener(_reloadHistory);
    AppEvents.sourceStatusRevision.addListener(_onSourcesChanged);
    _reloadHistory();
    _loadFeed();
  }

  @override
  void dispose() {
    PlaybackHistoryService.revision.removeListener(_reloadHistory);
    AppEvents.sourceStatusRevision.removeListener(_onSourcesChanged);
    super.dispose();
  }

  /// 音源增删/启停后重取三排：旧榜单可能来自已经关掉的插件。
  void _onSourcesChanged() {
    HomeFeedService.instance.invalidate();
    _feed = null;
    _feedRetry = 0;
    _loadFeed(force: true);
  }

  /// 空结果自动补取的次数（防插件一直没就绪时无限重试）。
  int _feedRetry = 0;

  /// 取首页三排内容。
  ///
  /// 冷启动时首页可能早于插件就绪，第一趟拿空就直接认输会让首页一直是
  /// 「待接入」，所以空结果最多再补三次（空结果不进缓存）。
  void _loadFeed({bool force = false}) {
    HomeFeedService.instance.load(force: force).then((feed) {
      if (!mounted) return;
      setState(() => _feed = feed);
      if (feed.isEmpty && _feedRetry < 3) {
        _feedRetry++;
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted && !_feedReady) _loadFeed(force: true);
        });
      }
    });
  }

  void _reloadHistory() {
    PlaybackHistoryService().getHistory(limit: 80).then((songs) {
      if (!mounted) return;
      setState(() {
        _history = songs;
        _loadingHistory = false;
      });
    });
  }

  // ---------------------------------------------------------------- 交互

  /// 首页「每日推荐」卡：落到「今日推荐」这一条真歌单（当天 30 首、进来即开播），
  /// 不再是「推荐歌单目录」那一墙封面——那一步是「发现」页的事。
  void _openDaily() {
    Navigator.of(context).push(
      contentRoute<void>(
        title: '今日推荐',
        builder: (_) => DailyMixPage(
          api: widget.api,
          auth: widget.auth,
          player: widget.player,
          embedded: true,
          titleInTopBar: true,
          autoplay: true,
        ),
      ),
    );
  }

  void _openCatalog({required int tab, required String title}) {
    Navigator.of(context).push(
      contentRoute<void>(
        title: title,
        builder: (_) => SourceCatalogPage(
          player: widget.player,
          auth: widget.auth,
          title: title,
          initialTab: tab,
          embedded: true,
        ),
      ),
    );
  }

  void _startFamiliar() {
    if (_loadingHistory) {
      Toast.info('正在读取播放记录…');
      return;
    }
    if (_history.isEmpty) {
      Toast.info('还没有播放记录，先听几首歌再来');
      return;
    }
    final pool = List<Song>.from(_history)..shuffle(Random());
    final queue = pool.take(30).toList(growable: false);
    widget.player.playSong(queue.first, queue: queue);
    Toast.success('熟歌模式：${queue.length} 首');
  }

  void _startRoam() {
    Toast.info('私人漫游需要音源数据，接入后开放');
  }

  /// 榜单卡：点第几首就从第几首起播，队列就是这一排。
  void _playFromRow(List<Song> songs, int index) {
    if (index < 0 || index >= songs.length) return;
    final song = songs[index];
    if (song.needsVip) {
      Toast.info('「${song.title}」是会员曲目，插件取不到免费地址；换一首或进榜单换个源试试');
      return;
    }
    widget.player.playSong(song, queue: songs);
  }

  /// 歌单卡：进歌单详情（二级页，壳层与播放条保持常驻）。
  void _openSheet(CatalogItem item) {
    Navigator.of(context).push(
      contentRoute<void>(
        title: item.collection.title,
        builder: (_) => CollectionDetailPage(
          player: widget.player,
          auth: widget.auth,
          collection: item.collection,
          embedded: true,
          titleInTopBar: true,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- 版面

  @override
  Widget build(BuildContext context) {
    final bp = SkeletonScope.breakpointOf(context);
    final padding = bp.contentPadding;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(padding.left, 22, padding.right, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PlayCardRow(
            height: _playCardHeight,
            compact: bp == SkeletonBreakpoint.compact,
            cards: [
              _PlayCardData(
                icon: Icons.auto_awesome_outlined,
                label: '每日',
                title: '每日推荐',
                caption: '每天 6:00 换一批 · 30 首',
                colors: const [
                  Color(0xFF2B3A55),
                  Color(0xFF5B6F8C),
                  Color(0xFF8B9DB5),
                ],
                onTap: _openDaily,
              ),
              _PlayCardData(
                icon: Icons.explore_outlined,
                label: '漫游',
                title: '私人漫游',
                caption: '从你没听过的歌开始',
                colors: const [
                  Color(0xFF3A2B46),
                  Color(0xFF6B4A63),
                  Color(0xFF9A7288),
                ],
                onTap: _startRoam,
              ),
              _PlayCardData(
                icon: Icons.history_rounded,
                label: '熟歌',
                title: '熟歌模式',
                caption: _history.isEmpty ? '先听几首歌再来' : '只放你听过的和收藏的',
                colors: const [
                  Color(0xFF2D3B33),
                  Color(0xFF4F6555),
                  Color(0xFF7F9179),
                ],
                onTap: _startFamiliar,
              ),
            ],
          ),
          const SizedBox(height: _rowGap),
          _ModuleRow(
            title: '热歌榜',
            subtitle: _feedReady
                ? '${_feed!.hotTitle} · 前 ${_feed!.hotSongs.length} 首'
                : '各源热歌聚合 · 接入音源后显示真实榜单',
            cardSize: _wideCardSize,
            textHeight: _cardTextHeight,
            count: 8,
            leading: _feed?.hotBoard == null
                ? null
                : _BoardCard(
                    item: _feed!.hotBoard!,
                    textHeight: _cardTextHeight,
                    onTap: () => _openSheet(_feed!.hotBoard!),
                  ),
            items: <_RowItem>[
              for (var i = 0; i < (_feed?.hotSongs.length ?? 0); i++)
                _RowItem(
                  title: _feed!.hotSongs[i].title,
                  subtitle: _feed!.hotSongs[i].artist,
                  coverUrl: _feed!.hotSongs[i].coverUrl,
                  rank: i + 1,
                  onTap: () => _playFromRow(_feed!.hotSongs, i),
                ),
            ],
            onMore: () => _openCatalog(tab: 0, title: '热歌榜'),
          ),
          const SizedBox(height: _rowGap),
          // 下半行：新歌榜（左） + 推荐歌单（右），各自横向可滑。
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _ModuleRow(
                  title: '新歌榜',
                  subtitle: _feedReady
                      ? '${_feed!.newTitle} · 前 ${_feed!.newSongs.length} 首'
                      : '最新上架',
                  dense: true,
                  cardSize: _halfCardSize,
                  textHeight: _cardTextHeight,
                  count: 6,
                  leading: _feed?.newBoard == null
                      ? null
                      : _BoardCard(
                          item: _feed!.newBoard!,
                          textHeight: _cardTextHeight,
                          onTap: () => _openSheet(_feed!.newBoard!),
                        ),
                  items: <_RowItem>[
                    for (var i = 0; i < (_feed?.newSongs.length ?? 0); i++)
                      _RowItem(
                        title: _feed!.newSongs[i].title,
                        subtitle: _feed!.newSongs[i].artist,
                        coverUrl: _feed!.newSongs[i].coverUrl,
                        rank: i + 1,
                        onTap: () => _playFromRow(_feed!.newSongs, i),
                      ),
                  ],
                  onMore: () => _openCatalog(tab: 0, title: '新歌榜'),
                ),
              ),
              const SizedBox(width: AppSpacing.xxl),
              Expanded(
                child: _ModuleRow(
                  title: '推荐歌单',
                  subtitle: _feedReady ? '${_feed!.sheetsTitle} · 跨源去重' : '封面墙',
                  dense: true,
                  cardSize: _halfCardSize,
                  textHeight: _cardTextHeight,
                  count: 6,
                  items: <_RowItem>[
                    for (final item in _feed?.sheets ?? const <CatalogItem>[])
                      _RowItem(
                        title: item.collection.title,
                        subtitle: item.sourceName,
                        coverUrl: item.collection.coverUrl,
                        onTap: () => _openSheet(item),
                      ),
                  ],
                  onMore: () => _openCatalog(tab: 1, title: '推荐歌单'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ==================================================================== 可播卡

class _PlayCardData {
  const _PlayCardData({
    required this.icon,
    required this.label,
    required this.title,
    required this.caption,
    required this.colors,
    required this.onTap,
  });

  final IconData icon;

  /// 左上角小标签（简称），避免和底部大标题重复。
  final String label;

  final String title;
  final String caption;
  final List<Color> colors;
  final VoidCallback onTap;
}

class _PlayCardRow extends StatelessWidget {
  const _PlayCardRow({
    required this.cards,
    required this.height,
    required this.compact,
  });

  final List<_PlayCardData> cards;
  final double height;
  final bool compact;

  static const double _gap = LayoutSkeleton.gridGap;

  @override
  Widget build(BuildContext context) {
    // 紧凑档（内容区 < 600）：不压成窄条，改成横向滚动保比例。
    if (compact) {
      return SizedBox(
        height: height,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: cards.length,
          separatorBuilder: (_, _) => const SizedBox(width: _gap),
          itemBuilder: (_, i) =>
              SizedBox(width: 264, child: _PlayCard(data: cards[i])),
        ),
      );
    }

    // 用 Expanded 等分，宽度由父容器决定，永不横向溢出。
    return SizedBox(
      height: height,
      child: Row(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(width: _gap),
            Expanded(child: _PlayCard(data: cards[i])),
          ],
        ],
      ),
    );
  }
}

class _PlayCard extends StatelessWidget {
  const _PlayCard({required this.data});

  final _PlayCardData data;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: data.onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: data.colors,
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0x8A000000)],
                  stops: [0.42, 1],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(data.icon, size: 15, color: const Color(0xFFF2F4F7)),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        data.label,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.2,
                          color: Color(0xFFE8EBF0),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    data.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    data.caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      color: Color(0xCCFFFFFF),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              right: AppSpacing.lg,
              bottom: AppSpacing.lg,
              child: Container(
                width: 32,
                height: 32,
                decoration: const BoxDecoration(
                  color: Color(0xF2FFFFFF),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  size: 19,
                  color: Color(0xFF14151A),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==================================================================== 模块行

/// 一个内容模块：标题行 + 一行**横向可滑**的卡片。
///
/// 卡片固定边长，超出容器就横向滚动；翻页箭头在标题行右侧，
/// 只在还能往那一侧滑时点亮，不遮挡卡片内容。
class _ModuleRow extends StatefulWidget {
  const _ModuleRow({
    required this.title,
    required this.subtitle,
    required this.cardSize,
    required this.textHeight,
    required this.count,
    required this.onMore,
    this.items = const <_RowItem>[],
    this.leading,
    this.dense = false,
  });

  final String title;
  final String subtitle;
  final double cardSize;
  final double textHeight;

  /// 没有真实内容时摆多少个占位卡。
  final int count;

  /// 真实内容；为空就退回占位卡（音源没就绪/没有榜单时）。
  final List<_RowItem> items;

  /// 排在最前的一张特殊卡（榜单大卡），不参与 [_RowItem] 那套封面/排名规则。
  final Widget? leading;

  final VoidCallback onMore;

  /// 半栏模块用紧凑版标题。
  final bool dense;

  @override
  State<_ModuleRow> createState() => _ModuleRowState();
}

class _ModuleRowState extends State<_ModuleRow> {
  final ScrollController _controller = ScrollController();

  static const double _cardGap = 12;

  @override
  void initState() {
    super.initState();
    // 首帧后重建一次，让箭头按真实的 maxScrollExtent 决定亮/灭。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _page(int direction) {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    if (position.maxScrollExtent <= 0) return;
    // 步长取整张卡（含间距），翻页后卡片始终对齐，不会停在半张上。
    final step = (widget.cardSize + _cardGap) * 2;
    final target = (_controller.offset + direction * step).clamp(
      0.0,
      position.maxScrollExtent,
    );
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  bool get _canLeft => _controller.hasClients && _controller.offset > 2;

  bool get _canRight =>
      !_controller.hasClients ||
      _controller.offset < _controller.position.maxScrollExtent - 2;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final titleStyle = TextStyle(
      fontSize: widget.dense ? 15 : 17,
      height: 1.2,
      fontWeight: FontWeight.w700,
      letterSpacing: .2,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 28,
          child: Row(
            children: [
              Text(widget.title, style: titleStyle),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  widget.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              ListenableBuilder(
                listenable: _controller,
                builder: (context, _) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _PageArrow(
                        icon: Icons.chevron_left_rounded,
                        enabled: _canLeft,
                        onTap: () => _page(-1),
                      ),
                      const SizedBox(width: 2),
                      _PageArrow(
                        icon: Icons.chevron_right_rounded,
                        enabled: _canRight,
                        onTap: () => _page(1),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      TextButton(
                        onPressed: widget.onMore,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                          ),
                          minimumSize: const Size(0, 24),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: scheme.onSurfaceVariant,
                          textStyle: const TextStyle(fontSize: 11),
                        ),
                        child: const Text('查看全部 ›'),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: widget.cardSize + widget.textHeight,
          child: ListView.separated(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount:
                (widget.items.isEmpty && widget.leading == null)
                ? widget.count
                : widget.items.length + (widget.leading == null ? 0 : 1),
            separatorBuilder: (_, _) => const SizedBox(width: _cardGap),
            itemBuilder: (context, i) {
              if (widget.leading != null) {
                if (i == 0) {
                  return SizedBox(width: widget.cardSize, child: widget.leading);
                }
                i -= 1;
              }
              if (widget.items.isEmpty) {
                return SizedBox(
                  width: widget.cardSize,
                  child: _ModuleCard(seed: i, textHeight: widget.textHeight),
                );
              }
              final item = widget.items[i];
              return SizedBox(
                width: widget.cardSize,
                child: item.rank == null
                    ? _FeedCard(item: item, textHeight: widget.textHeight)
                    : _RankCard(item: item, textHeight: widget.textHeight),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _PageArrow extends StatelessWidget {
  const _PageArrow({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 22,
      height: 22,
      child: Material(
        color: enabled ? scheme.surfaceContainerHighest : Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: enabled ? onTap : null,
          child: Icon(
            icon,
            size: 16,
            color: enabled
                ? scheme.onSurfaceVariant
                : scheme.onSurfaceVariant.withValues(alpha: .28),
          ),
        ),
      ),
    );
  }
}

/// 一行里的一张真实卡：歌曲（封面 + 歌名）或歌单（封面 + 歌单名）。
class _RowItem {
  const _RowItem({
    required this.title,
    required this.coverUrl,
    required this.onTap,
    this.subtitle,
    this.rank,
  });

  final String title;
  final String? subtitle;
  final String? coverUrl;

  /// 榜单名次（1 起）。有值就画排名卡，没有就画封面卡。
  final int? rank;

  final VoidCallback onTap;
}

/// 榜单卡：名次 + 歌名 + 歌手。
///
/// 榜单接口只给曲目元信息、不给专辑图，所以不摆空封面（那会看着像没加载出来）；
/// 改成用名次本身当视觉主体，前三名底色略深一档。
class _RankCard extends StatelessWidget {
  const _RankCard({required this.item, required this.textHeight});

  final _RowItem item;
  final double textHeight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rank = item.rank ?? 0;
    final top3 = rank <= 3;
    final artist = item.subtitle?.trim();
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: item.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.md),
                color: scheme.onSurface.withValues(alpha: top3 ? .085 : .045),
                border: Border.all(
                  color: scheme.onSurface.withValues(alpha: top3 ? .10 : .055),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$rank',
                    style: TextStyle(
                      fontSize: 34,
                      height: 1,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.2,
                      color: scheme.onSurface.withValues(
                        alpha: top3 ? .40 : .22,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.26,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurface,
                    ),
                  ),
                  if (artist != null && artist.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.2,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // 和封面卡同高，换内容时整行高度不变。
          SizedBox(height: textHeight),
        ],
      ),
    );
  }
}

/// 真实内容的卡片：封面方图 + 一行标题。
///
/// 高度和占位卡严格一致（`cardSize + textHeight`），所以占位换真实内容时
/// 版面一格都不动。
class _FeedCard extends StatelessWidget {
  const _FeedCard({required this.item, required this.textHeight});

  final _RowItem item;
  final double textHeight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cover = item.coverUrl?.trim();
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: item.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: (cover == null || cover.isEmpty)
                  ? _coverFallback(scheme)
                  : Image.network(
                      cover,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _coverFallback(scheme),
                    ),
            ),
          ),
          SizedBox(
            height: textHeight,
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _coverFallback(ColorScheme scheme) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: .06),
      ),
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          size: 20,
          color: scheme.onSurfaceVariant.withValues(alpha: .55),
        ),
      ),
    );
  }
}

/// 榜单大卡：整排左端那一张，用榜单自带的封面当视觉锚点。
///
/// 为什么需要它：榜单接口只给曲目元信息（名次/歌名/歌手），不给专辑图，
/// 一排名次卡看着「素」。榜单对象本身大多带封面，拿它做左端一张大卡，
/// **0 额外请求**就把整排立起来；源没给封面时退回一张带「榜」字的底图，
/// 版面照样成立（用户 2026-12-29 拍板走这条）。
class _BoardCard extends StatelessWidget {
  const _BoardCard({
    required this.item,
    required this.textHeight,
    required this.onTap,
  });

  final CatalogItem item;

  /// 与同排卡片共用的文字区高度：只摆一行标题，保证和旁边排名卡的基线齐平。
  final double textHeight;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cover = item.collection.coverUrl?.trim();
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: (cover == null || cover.isEmpty)
                  ? _fallback(scheme)
                  : Image.network(
                      cover,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _fallback(scheme),
                    ),
            ),
          ),
          SizedBox(
            height: textHeight,
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                item.collection.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fallback(ColorScheme scheme) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.onSurface.withValues(alpha: .14),
            scheme.onSurface.withValues(alpha: .06),
          ],
        ),
      ),
      child: Center(
        child: Text(
          '榜',
          style: TextStyle(
            fontSize: 34,
            height: 1,
            fontWeight: FontWeight.w800,
            color: scheme.onSurfaceVariant.withValues(alpha: .40),
          ),
        ),
      ),
    );
  }
}

/// 接入前的占位封面：灰阶渐变 + 音符。
class _ModuleCard extends StatelessWidget {
  const _ModuleCard({required this.seed, required this.textHeight});

  final int seed;
  final double textHeight;

  static const List<List<Color>> _gradients = [
    [Color(0xFF3A3F49), Color(0xFF23272E)],
    [Color(0xFF44403A), Color(0xFF2A2723)],
    [Color(0xFF363F42), Color(0xFF21282B)],
    [Color(0xFF3F3A45), Color(0xFF26232B)],
    [Color(0xFF3C4148), Color(0xFF24282D)],
    [Color(0xFF3B3A3E), Color(0xFF252426)],
  ];

  @override
  Widget build(BuildContext context) {
    final colors = _gradients[seed % _gradients.length];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.md),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors,
              ),
            ),
            child: const Center(
              child: Icon(
                Icons.music_note_rounded,
                size: 20,
                color: Color(0x38FFFFFF),
              ),
            ),
          ),
        ),
        SizedBox(
          height: textHeight,
          child: const Padding(
            padding: EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              '待接入',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                color: Color(0xFF9AA0AC),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
