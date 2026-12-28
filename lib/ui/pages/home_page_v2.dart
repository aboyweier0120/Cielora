import 'dart:math';

import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/download_controller.dart';
import '../../controllers/local_music_controller.dart';
import '../../controllers/player_controller.dart';
import '../../controllers/theme_controller.dart';
import '../../models/music_models.dart';
import '../../services/cache_service.dart';
import '../../services/music_api.dart';
import '../../services/playback_history_service.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';
import '../widgets/toast.dart';
import 'source_catalog_page.dart';

/// Cielora 首页（新版，按 docs/information-architecture.md 落地）。
///
/// 版面自上而下：
/// 1. 三张可播卡（每日推荐 / 私人漫游 / 熟歌模式）—— 点一下就直接开播
/// 2. 三个内容模块（热歌榜 / 新歌榜 / 推荐歌单）—— 点标题进二级页
///
/// **这一版只做版面骨架**：可播卡里「熟歌模式」用本地播放历史真跑通了，
/// 其余两张与三个模块的取数按既定顺序留到「音源打通」阶段接入，
/// 现在点击分别走「跳已存在的页面」和「明确提示」，不放假的播放行为。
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
  /// 熟歌模式的取歌池：只来自本地播放历史，零依赖源。
  List<Song> _history = const <Song>[];
  bool _loadingHistory = true;

  @override
  void initState() {
    super.initState();
    PlaybackHistoryService.revision.addListener(_reloadHistory);
    _reloadHistory();
  }

  @override
  void dispose() {
    PlaybackHistoryService.revision.removeListener(_reloadHistory);
    super.dispose();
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

  /// 每日推荐：现在走插件「推荐歌单」页，内置接口已停用，避免打开一片空白。
  void _openDaily() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SourceCatalogPage(
          player: widget.player,
          auth: widget.auth,
          title: '每日推荐',
          initialTab: 1,
        ),
      ),
    );
  }

  /// 模块卡 / 「查看全部」：进发现页对应的分页。
  void _openCatalog({required int tab, required String title}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SourceCatalogPage(
          player: widget.player,
          auth: widget.auth,
          title: title,
          initialTab: tab,
        ),
      ),
    );
  }

  /// 熟歌模式：本地历史洗牌后取 30 首直接开播。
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

  /// 私人漫游需要「没听过的歌」，必须等源打通后才成立。
  void _startRoam() {
    Toast.info('私人漫游需要音源数据，接入后开放');
  }

  // ---------------------------------------------------------------- 版面

  @override
  Widget build(BuildContext context) {
    final bp = SkeletonScope.breakpointOf(context);
    final padding = bp.contentPadding;

    return SingleChildScrollView(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PlayCardRow(
            compact: bp == SkeletonBreakpoint.compact,
            cards: [
              _PlayCardData(
                icon: Icons.auto_awesome_outlined,
                label: '每日',
                title: '每日推荐',
                caption: '每天 6:00 换一批 · 30 首',
                colors: const [Color(0xFF2B3A55), Color(0xFF5B6F8C), Color(0xFF8B9DB5)],
                onTap: _openDaily,
              ),
              _PlayCardData(
                icon: Icons.explore_outlined,
                label: '漫游',
                title: '私人漫游',
                caption: '从你没听过的歌开始',
                colors: const [Color(0xFF3A2B46), Color(0xFF6B4A63), Color(0xFF9A7288)],
                onTap: _startRoam,
              ),
              _PlayCardData(
                icon: Icons.history_rounded,
                label: '熟歌',
                title: '熟歌模式',
                caption: _history.isEmpty ? '先听几首歌再来' : '只放你听过的和收藏的',
                colors: const [Color(0xFF2D3B33), Color(0xFF4F6555), Color(0xFF7F9179)],
                onTap: _startFamiliar,
              ),
            ],
          ),
          const SizedBox(height: LayoutSkeleton.spaceM),
          _ModuleSection(
            title: '热歌榜',
            subtitle: '各源热歌聚合 · 接入音源后显示真实榜单',
            placeholderCount: 5,
            onMore: () => _openCatalog(tab: 0, title: '热歌榜'),
          ),
          const SizedBox(height: LayoutSkeleton.spaceM),
          _ModuleSection(
            title: '新歌榜',
            subtitle: '最新上架 · 接入音源后显示真实榜单',
            placeholderCount: 5,
            onMore: () => _openCatalog(tab: 0, title: '新歌榜'),
          ),
          const SizedBox(height: LayoutSkeleton.spaceM),
          _ModuleSection(
            title: '推荐歌单',
            subtitle: '封面墙 · 接入音源后显示真实歌单',
            placeholderCount: 5,
            onMore: () => _openCatalog(tab: 1, title: '推荐歌单'),
          ),
          const SizedBox(height: LayoutSkeleton.spaceL),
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

  /// 左上角的小标签（简称），避免和底部大标题重复。
  final String label;

  final String title;
  final String caption;
  final List<Color> colors;
  final VoidCallback onTap;
}

class _PlayCardRow extends StatelessWidget {
  const _PlayCardRow({required this.cards, required this.compact});

  final List<_PlayCardData> cards;
  final bool compact;

  static const double _gap = LayoutSkeleton.gridGap;
  static const double _tallHeight = 200;
  static const double _compactHeight = 168;

  @override
  Widget build(BuildContext context) {
    final height = compact ? _compactHeight : _tallHeight;

    // 紧凑档（内容区 < 600）：不压缩成三张窄条，改成横向滚动保比例。
    if (compact) {
      return SizedBox(
        height: height,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: cards.length,
          separatorBuilder: (_, __) => const SizedBox(width: _gap),
          itemBuilder: (_, i) => SizedBox(
            width: 264,
            child: _PlayCard(data: cards[i]),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - _gap * (cards.length - 1)) / cards.length;
        return SizedBox(
          height: height,
          child: Row(
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(width: _gap),
                SizedBox(width: width, child: _PlayCard(data: cards[i])),
              ],
            ],
          ),
        );
      },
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
            // 底部压暗，保证标题在任何封面上都读得清。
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
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 5),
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
                width: 34,
                height: 34,
                decoration: const BoxDecoration(
                  color: Color(0xF2FFFFFF),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  size: 20,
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

// ==================================================================== 模块区

class _ModuleSection extends StatelessWidget {
  const _ModuleSection({
    required this.title,
    required this.subtitle,
    required this.placeholderCount,
    required this.onMore,
  });

  final String title;
  final String subtitle;
  final int placeholderCount;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 20,
                height: 1.2,
                fontWeight: FontWeight.w700,
                letterSpacing: .2,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            TextButton(
              onPressed: onMore,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: scheme.onSurfaceVariant,
                textStyle: const TextStyle(fontSize: 12),
              ),
              child: const Text('查看全部 ›'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = LayoutSkeleton.columnsFor(
              constraints.maxWidth,
            ).clamp(2, 5);
            final cardWidth = LayoutSkeleton.cardWidthFor(
              constraints.maxWidth,
              columns,
            );
            return SizedBox(
              height: cardWidth,
              child: Row(
                children: [
                  for (var i = 0; i < columns; i++) ...[
                    if (i > 0) const SizedBox(width: LayoutSkeleton.gridGap),
                    SizedBox(
                      width: cardWidth,
                      child: _PlaceholderCover(seed: i),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

/// 接入前的占位封面：灰阶渐变 + 音符，明确是「还没接数据」而不是「加载中」。
class _PlaceholderCover extends StatelessWidget {
  const _PlaceholderCover({required this.seed});

  final int seed;

  static const List<List<Color>> _gradients = [
    [Color(0xFF3A3F49), Color(0xFF23272E)],
    [Color(0xFF44403A), Color(0xFF2A2723)],
    [Color(0xFF363F42), Color(0xFF21282B)],
    [Color(0xFF3F3A45), Color(0xFF26232B)],
    [Color(0xFF3C4148), Color(0xFF24282D)],
  ];

  @override
  Widget build(BuildContext context) {
    final colors = _gradients[seed % _gradients.length];
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.md),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: const Center(
        child: Icon(Icons.music_note_rounded, size: 22, color: Color(0x38FFFFFF)),
      ),
    );
  }
}
