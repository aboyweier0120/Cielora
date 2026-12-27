import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/download_controller.dart';
import '../../controllers/local_music_controller.dart';
import '../../controllers/player_controller.dart';
import '../../controllers/theme_controller.dart';
import '../../models/music_models.dart';
import '../../services/app_events.dart';
import '../../services/cache_service.dart';
import '../../services/music_api.dart';
import '../../services/playback_history_service.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';
import '../widgets/artwork.dart';
import '../widgets/liquid_glass_ui.dart';
import '../widgets/source_status_chip.dart';
import 'downloaded_songs_page.dart';
import 'library_page.dart';
import 'local_songs_page.dart';
import 'login_page.dart';
import 'playback_history_page.dart';
import 'source_catalog_page.dart';

/// Cielora 首页。
///
/// 设计原则：**打开即有内容，不依赖登录、不依赖任何单一接口**。
/// 首屏由上到下依次是：
/// 1. 问候头（时间问候 + 搜索 + 日/夜切换 + 账号）
/// 2. 继续收听（最近播放里第一首，带封面背景的玻璃大卡）
/// 3. 快捷入口（每日推荐 / 排行榜 / 搜索 / 我喜欢的 / 本地音乐）
/// 4. 最近播放横滑
/// 5. 资料库概览（我喜欢 / 已下载 / 本地）
/// 6. 音乐源（网易云 / QQ音乐 / 汽水音乐）
///
/// 桌面端与移动端共用同一份数据，只是列宽、卡片尺寸与横滑数量不同。
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.api,
    required this.auth,
    required this.player,
    required this.cache,
    required this.theme,
    required this.downloads,
    required this.localMusic,
    this.onSwitchToMyTab,
  });

  final MusicApi api;
  final AuthController auth;
  final PlayerController player;
  final CacheService cache;
  final ThemeController theme;
  final DownloadController downloads;
  final LocalMusicController localMusic;

  /// 车机布局快捷入口：切到「我的」页。
  final VoidCallback? onSwitchToMyTab;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  List<Song> _history = const <Song>[];
  bool _loading = true;

  /// 问候行要显示到分钟，所以得有个定时器。20 秒一跳，分钟数最多晚 20 秒，
  /// 肉眼基本看不出来，又不用每秒重建一次。
  Timer? _clockTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _clockTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) {
        if (mounted) setState(() {});
      },
    );
    widget.player.addListener(_onExternalChange);
    widget.auth.addListener(_onExternalChange);
    widget.downloads.addListener(_onExternalChange);
    widget.localMusic.addListener(_onExternalChange);
    PlaybackHistoryService.revision.addListener(_onHistoryChanged);
    unawaited(_reloadHistory());
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.player.removeListener(_onExternalChange);
    widget.auth.removeListener(_onExternalChange);
    widget.downloads.removeListener(_onExternalChange);
    widget.localMusic.removeListener(_onExternalChange);
    PlaybackHistoryService.revision.removeListener(_onHistoryChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_reloadHistory());
    }
  }

  void _onExternalChange() {
    if (mounted) setState(() {});
  }

  void _onHistoryChanged() => unawaited(_reloadHistory());

  Future<void> _reloadHistory() async {
    final songs = await PlaybackHistoryService().getHistory(limit: 24);
    if (!mounted) return;
    setState(() {
      _history = songs;
      _loading = false;
    });
  }

  // ------------------------------------------------------------ 交互

  Future<void> _playFrom(List<Song> songs, int index) async {
    if (index < 0 || index >= songs.length) return;
    await widget.player.playSong(songs[index], queue: songs);
  }

  void _openSearch() => AppEvents.requestSearch('');

  /// 每日推荐：直接打开插件的「推荐歌单」（每日推荐标签通常置顶）。
  ///
  /// 内置接口已停用，这一格不再走旧版每日推荐逻辑，避免打开一片空白。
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

  /// 排行榜：和左侧导航的「排行榜」是同一个页面，内容来自插件榜单。
  void _openRank() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SourceCatalogPage(
          player: widget.player,
          auth: widget.auth,
          title: '排行榜',
        ),
      ),
    );
  }

  void _openSettings() => AppEvents.requestOpenSettings();

  void _openHistory() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlaybackHistoryPage(
          api: widget.api,
          auth: widget.auth,
          player: widget.player,
        ),
      ),
    );
  }

  void _openDownloads() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DownloadedSongsPage(
          api: widget.api,
          auth: widget.auth,
          player: widget.player,
          downloads: widget.downloads,
        ),
      ),
    );
  }

  void _openLocal() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LocalSongsPage(
          player: widget.player,
          localMusic: widget.localMusic,
          auth: widget.auth,
        ),
      ),
    );
  }

  void _openLibrary() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LibraryPage(
          api: widget.api,
          auth: widget.auth,
          player: widget.player,
          downloads: widget.downloads,
          theme: widget.theme,
          localMusic: widget.localMusic,
        ),
      ),
    );
  }

  Future<void> _openAccount() async {
    if (!widget.auth.isLoggedIn) {
      await LoginPage.open(context, auth: widget.auth, api: widget.api);
      if (mounted) setState(() {});
      return;
    }
    _showAccountSheet();
  }

  /// 账号面板：只处理账号本身，不再跳设置页（那是左栏底部齿轮的职责）。
  void _showAccountSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        final textTheme = Theme.of(sheetContext).textTheme;
        final nickname = widget.auth.session?.nickname ?? '已登录';
        return LiquidGlassSheetContainer(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: scheme.onSurface.withValues(alpha: .08),
                    child: Icon(
                      Icons.person_rounded,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(nickname, style: textTheme.titleMedium),
                        const SizedBox(height: 2),
                        Text(
                          '云端歌单与收藏同步走这个账号',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    Navigator.of(sheetContext).pop();
                    await widget.auth.logout();
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.logout_rounded, size: 18),
                  label: const Text('退出登录'),
                ),
              ),
              const SizedBox(height: 6),
              Center(
                child: Text(
                  '退出后仍可用本地音乐、插件音源与全部播放功能',
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _toggleBrightness() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    await widget.theme.setThemeMode(
      isDark ? ThemeMode.light : ThemeMode.dark,
    );
  }

  void _showSourceGuide(String platform) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return LiquidGlassSheetContainer(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$platform 音源',
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
              const SizedBox(height: 10),
              Text(
                'Cielora 不内置任何音乐源。你要做的只有一步：把音乐源插件'
                '（洛雪脚本或 Cielora 声明式插件）导入进来，之后搜索、播放、'
                '歌词、下载都会自动走这个源。',
                style: Theme.of(sheetContext).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 16),
              _GuideRow(
                index: '1',
                text: '准备插件文件（.js 或 .json），仓库 docs/plugin-spec.md 有完整字段说明。',
              ),
              const SizedBox(height: 10),
              _GuideRow(
                index: '2',
                text: '设置 → 音乐源 → 导入插件，粘贴文本或选择文件。',
              ),
              const SizedBox(height: 10),
              _GuideRow(
                index: '3',
                text: '启用后回到首页，最近播放与收藏会自动按源补齐封面与音质。',
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    _openSettings();
                  },
                  child: const Text('去设置里导入'),
                ),
              ),
              const SizedBox(height: 6),
              Center(
                child: Text(
                  '插件与音源仅限个人学习使用，请遵守各平台服务条款。',
                  style: Theme.of(sheetContext).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 4),
            ],
          ),
        );
      },
    );
  }

  // ------------------------------------------------------------ 构建

  @override
  Widget build(BuildContext context) {
    // 用内容区宽度判断，不是窗口宽度：左侧导航栏占了 240，
    // 按窗口算会在 1024 宽时误判为「宽屏」，两块并排就挤在一起。
    final wide = SkeletonScope.widthOf(context) >= 900;
    // 桌面形态下「问候行 + 徽标 + 搜索 + 主题」都在外壳顶栏里了，
    // 首页不再重复画一遍头（docs/layout-skeleton.md §2.1）。
    final hasShellTopBar =
        SkeletonScope.widthOf(context) >= LayoutSkeleton.navRailBreakpoint;
    final horizontal = wide ? 32.0 : 16.0;
    final queue = widget.player.queue;

    return ScrollConfiguration(
      behavior: const _NoGlowScrollBehavior(),
      child: CustomScrollView(
        slivers: [
          if (!hasShellTopBar)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                horizontal,
                wide ? 26 : 14,
                horizontal,
                0,
              ),
              sliver: SliverToBoxAdapter(
                child: _HomeHeader(
                  wide: wide,
                  greeting: _greeting(),
                  subtitle: _subtitle(),
                  isLoggedIn: widget.auth.isLoggedIn,
                  nickname: widget.auth.session?.nickname,
                  onSearch: _openSearch,
                  onToggleBrightness: _toggleBrightness,
                  onAccount: _openAccount,
                ),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontal,
              hasShellTopBar ? (wide ? 24 : 18) : (wide ? 22 : 16),
              horizontal,
              0,
            ),
            sliver: SliverToBoxAdapter(
              child: _TopSection(
                wide: wide,
                hero: _HeroCard(
                  wide: wide,
                  loading: _loading,
                  song: _history.isEmpty ? null : _history.first,
                  isPlaying: widget.player.isPlaying,
                  queueLength: queue.length,
                  onPlay: _history.isEmpty ? null : () => _playFrom(_history, 0),
                  onOpenSources: () => _showSourceGuide('网易云音乐'),
                ),
                entries: _EntryCards(
                  wide: wide,
                  dailyCount: 30,
                  onDaily: _openDaily,
                  onRank: _openRank,
                  onHistory: _openHistory,
                ),
              ),
            ),
          ),
          if (queue.isNotEmpty)
            SliverToBoxAdapter(
              child: _SectionBlock(
                title: '播放队列',
                subtitle: '共 ${queue.length} 首',
                actionLabel: '打开播放页',
                onAction: () => AppEvents.requestOpenPlayer(),
                child: _SongRail(
                  songs: queue.take(wide ? 12 : 10).toList(growable: false),
                  itemWidth: wide ? 148 : 116,
                  onTap: (index) => _playFrom(queue, index),
                  currentSong: widget.player.currentSong,
                ),
              ),
            ),
          if (_history.isNotEmpty)
            SliverToBoxAdapter(
              child: _SectionBlock(
                title: '最近播放',
                actionLabel: '全部',
                onAction: _openHistory,
                child: _SongRail(
                  songs: _history.take(wide ? 12 : 10).toList(growable: false),
                  itemWidth: wide ? 148 : 116,
                  onTap: (index) => _playFrom(_history, index),
                  currentSong: widget.player.currentSong,
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: _SectionBlock(
              title: '资料库',
              child: _StatsGrid(
                wide: wide,
                likedCount: widget.auth.likedCount,
                downloadCount: widget.downloads.downloadedSongs.length,
                localCount: widget.localMusic.songs.length,
                onLiked: _openLibrary,
                onDownloads: _openDownloads,
                onLocal: _openLocal,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: _SectionBlock(
              title: '音乐源',
              subtitle: '零内置音源，插件自己配；主推网易云、QQ 音乐、汽水音乐',
              child: _SourceGrid(
                wide: wide,
                onTap: _showSourceGuide,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: wide ? 120 : 140),
          ),
        ],
      ),
    );
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 5) return '夜深了';
    if (hour < 11) return '早上好';
    if (hour < 14) return '中午好';
    if (hour < 18) return '下午好';
    return '晚上好';
  }

  String _subtitle() {
    final now = DateTime.now();
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    // 例：21:47 · 12 月 27 日 · 星期日。24 小时制、补零。
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return '$hh:$mm · ${now.month} 月 ${now.day} 日 · 星期${weekdays[now.weekday - 1]}';
  }
}

class _NoGlowScrollBehavior extends ScrollBehavior {
  const _NoGlowScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

// ---------------------------------------------------------------- 头部

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({
    required this.wide,
    required this.greeting,
    required this.subtitle,
    required this.isLoggedIn,
    required this.nickname,
    required this.onSearch,
    required this.onToggleBrightness,
    required this.onAccount,
  });

  final bool wide;
  final String greeting;
  final String subtitle;
  final bool isLoggedIn;
  final String? nickname;
  final VoidCallback onSearch;
  final VoidCallback onToggleBrightness;
  final Future<void> Function() onAccount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              'Cielora',
              style: (wide ? textTheme.headlineMedium : textTheme.headlineSmall)
                  ?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: -.8,
                  ),
            ),
            const SizedBox(width: 10),
            const SourceStatusChip(),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '$greeting，$subtitle',
          style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );

    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (wide) ...[
          _SearchPill(onTap: onSearch),
          const SizedBox(width: 10),
        ],
        _RoundIconButton(
          tooltip: isDark ? '切换到白天' : '切换到夜间',
          icon: isDark
              ? Icons.light_mode_rounded
              : Icons.dark_mode_rounded,
          onTap: onToggleBrightness,
        ),
        const SizedBox(width: 8),
        // 桌面端的账号入口挂在左栏品牌标上，顶栏不再重复；
        // 窄屏没有左栏，账号仍留在顶栏。
        if (!wide)
          _AccountButton(
            isLoggedIn: isLoggedIn,
            nickname: nickname,
            onTap: onAccount,
          ),
      ],
    );

    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: title),
              actions,
            ],
          ),
          const SizedBox(height: 14),
          _SearchPill(onTap: onSearch, expanded: true),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: title),
        actions,
      ],
    );
  }
}

class _SearchPill extends StatelessWidget {
  const _SearchPill({required this.onTap, this.expanded = false});

  final VoidCallback onTap;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: expanded ? double.infinity : 320,
      height: 42,
      child: LiquidGlassCard(
        borderRadius: AppRadius.pill,
        padding: EdgeInsets.zero,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 19, color: scheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '搜索歌曲、歌手、歌单',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (!expanded)
                Text(
                  '⏎',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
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

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 42,
      height: 42,
      child: LiquidGlassCard(
        borderRadius: AppRadius.pill,
        padding: EdgeInsets.zero,
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: Icon(
            icon,
            size: 19,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}

class _AccountButton extends StatelessWidget {
  const _AccountButton({
    required this.isLoggedIn,
    required this.nickname,
    required this.onTap,
  });

  final bool isLoggedIn;
  final String? nickname;
  final Future<void> Function() onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final initial = (nickname?.trim().isNotEmpty ?? false)
        ? nickname!.trim().characters.first
        : null;

    return SizedBox(
      height: 42,
      child: LiquidGlassCard(
        borderRadius: AppRadius.pill,
        padding: EdgeInsets.zero,
        onTap: () => onTap(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      scheme.onSurface.withValues(alpha: .92),
                      scheme.onSurface.withValues(alpha: .62),
                    ],
                  ),
                ),
                child: initial == null
                    ? Icon(
                        Icons.person_outline_rounded,
                        size: 17,
                        color: scheme.surface,
                      )
                    : Text(
                        initial,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: scheme.surface,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              Text(
                isLoggedIn ? (nickname ?? '已登录') : '登录',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- Hero

class _HeroCard extends StatelessWidget {
  const _HeroCard({
    required this.wide,
    required this.loading,
    required this.song,
    required this.isPlaying,
    required this.queueLength,
    required this.onPlay,
    required this.onOpenSources,
  });

  final bool wide;
  final bool loading;
  final Song? song;
  final bool isPlaying;
  final int queueLength;
  final Future<void> Function()? onPlay;
  final VoidCallback onOpenSources;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final current = song;
    final artSize = wide ? 168.0 : 92.0;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xxl),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.onSurface.withValues(alpha: .075),
            scheme.onSurface.withValues(alpha: .02),
          ],
        ),
        border: Border.all(color: scheme.onSurface.withValues(alpha: .075)),
      ),
      padding: EdgeInsets.all(wide ? 22 : 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _HeroArt(song: current, size: artSize, isPlaying: isPlaying),
          SizedBox(width: wide ? 24 : 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      current == null ? '开始收听' : '继续收听',
                      style: textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        letterSpacing: .6,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (current != null && queueLength > 0) ...[
                      const SizedBox(width: 8),
                      Text(
                        '· 队列 $queueLength 首',
                        style: textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant.withValues(alpha: .8),
                        ),
                      ),
                    ],
                    if (loading) ...[
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  current?.title ?? '先把声音接进来',
                  maxLines: wide ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      (wide
                              ? textTheme.headlineMedium
                              : textTheme.titleLarge)
                          ?.copyWith(
                            fontWeight: FontWeight.w900,
                            letterSpacing: -.6,
                          ),
                ),
                const SizedBox(height: 6),
                Text(
                  current == null
                      ? '导入一个音乐源插件，就能搜索并在线播放网易云、QQ 音乐、汽水音乐的内容。'
                      : '${current.artist}${current.albumName == null ? '' : ' · ${current.albumName}'}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.55,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    if (current != null)
                      FilledButton.icon(
                        onPressed: onPlay == null ? null : () => onPlay!(),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 42),
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                        ),
                        icon: Icon(
                          isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 21,
                        ),
                        label: Text(isPlaying ? '正在播放' : '继续播放'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: onOpenSources,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 42),
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                        ),
                        icon: const Icon(Icons.extension_rounded, size: 19),
                        label: const Text('配置音乐源'),
                      ),
                    const SizedBox(width: 10),
                    OutlinedButton(
                      onPressed: () => AppEvents.requestSearch(''),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 42),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                      child: const Text('搜索音乐'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 正在收听那一首的封面：方形圆角 + 播放中的呼吸描边。
class _HeroArt extends StatelessWidget {
  const _HeroArt({
    required this.song,
    required this.size,
    required this.isPlaying,
  });

  final Song? song;
  final double size;
  final bool isPlaying;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .18),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        child: Stack(
          children: [
            if (song?.coverUrl != null)
              Artwork(url: song!.coverUrl, size: size, borderRadius: 0)
            else
              Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      scheme.onSurface.withValues(alpha: .18),
                      scheme.onSurface.withValues(alpha: .06),
                    ],
                  ),
                ),
                child: Icon(
                  Icons.graphic_eq_rounded,
                  size: size * .38,
                  color: scheme.onSurface.withValues(alpha: .5),
                ),
              ),
            if (song != null && isPlaying)
              Positioned(
                left: 8,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .55),
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.graphic_eq_rounded,
                        size: 12,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '播放中',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 快捷入口

/// 首屏上区：宽屏时「继续收听」左边占主位、三个入口竖排在右侧；
/// 窄屏时上下堆叠。这样大卡右侧不会留下一片空白。
class _TopSection extends StatelessWidget {
  const _TopSection({
    required this.wide,
    required this.hero,
    required this.entries,
  });

  final bool wide;
  final Widget hero;
  final Widget entries;

  @override
  Widget build(BuildContext context) {
    if (!wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [hero, const SizedBox(height: 12), entries],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: hero),
          const SizedBox(width: 12),
          SizedBox(width: 320, child: entries),
        ],
      ),
    );
  }
}

class _EntryCards extends StatelessWidget {
  const _EntryCards({
    required this.wide,
    required this.dailyCount,
    required this.onDaily,
    required this.onRank,
    required this.onHistory,
  });

  final bool wide;
  final int dailyCount;
  final VoidCallback onDaily;
  final VoidCallback onRank;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final cards = <Widget>[
      _EntryCard(
        dense: wide,
        icon: Icons.auto_awesome_rounded,
        title: '每日推荐',
        desc: '按你的口味挑 $dailyCount 首',
        onTap: onDaily,
      ),
      _EntryCard(
        dense: wide,
        icon: Icons.leaderboard_rounded,
        title: '排行榜',
        desc: '实时热门榜单',
        onTap: onRank,
      ),
      _EntryCard(
        dense: wide,
        icon: Icons.history_rounded,
        title: '最近播放',
        desc: '接着上回继续听',
        onTap: onHistory,
      ),
    ];

    if (wide) {
      return Column(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            Expanded(child: cards[i]),
          ],
        ],
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            SizedBox(width: 150, child: cards[i]),
          ],
        ],
      ),
    );
  }
}

class _EntryCard extends StatefulWidget {
  const _EntryCard({
    required this.icon,
    required this.title,
    required this.desc,
    required this.onTap,
    this.dense = false,
  });

  final IconData icon;
  final String title;
  final String desc;
  final VoidCallback onTap;
  final bool dense;

  @override
  State<_EntryCard> createState() => _EntryCardState();
}

class _EntryCardState extends State<_EntryCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final badge = Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: scheme.surface.withValues(alpha: .75),
        border: Border.all(color: scheme.onSurface.withValues(alpha: .08)),
      ),
      child: Icon(widget.icon, size: 17, color: scheme.onSurface),
    );
    final arrow = AnimatedSlide(
      duration: AppMotion.fast,
      offset: Offset(_hover ? .12 : 0, 0),
      child: Icon(
        Icons.arrow_forward_rounded,
        size: 17,
        color: scheme.onSurfaceVariant,
      ),
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.ease,
          padding: EdgeInsets.fromLTRB(14, widget.dense ? 0 : 14, 14, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                scheme.onSurface.withValues(alpha: _hover ? .10 : .065),
                scheme.onSurface.withValues(alpha: _hover ? .035 : .015),
              ],
            ),
            border: Border.all(
              color: scheme.onSurface.withValues(alpha: _hover ? .14 : .07),
            ),
          ),
          child: widget.dense
              ? Row(
                  children: [
                    badge,
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.desc,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    arrow,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(children: [badge, const Spacer(), arrow]),
                    const SizedBox(height: 12),
                    Text(
                      widget.title,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      widget.desc,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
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

class _SectionBlock extends StatelessWidget {
  const _SectionBlock({
    required this.title,
    required this.child,
    this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    // 用内容区宽度判断，不是窗口宽度：左侧导航栏占了 240，
    // 按窗口算会在 1024 宽时误判为「宽屏」，两块并排就挤在一起。
    final wide = SkeletonScope.widthOf(context) >= 900;

    return Padding(
      padding: EdgeInsets.fromLTRB(0, wide ? 30 : 24, 0, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: wide ? 32 : 16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle!,
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (actionLabel != null && onAction != null)
                  TextButton(
                    onPressed: onAction,
                    child: Text(actionLabel!),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _SongRail extends StatelessWidget {
  const _SongRail({
    required this.songs,
    required this.itemWidth,
    required this.onTap,
    this.currentSong,
  });

  final List<Song> songs;
  final double itemWidth;
  final void Function(int index) onTap;
  final Song? currentSong;

  @override
  Widget build(BuildContext context) {
    // 用内容区宽度判断，不是窗口宽度：左侧导航栏占了 240，
    // 按窗口算会在 1024 宽时误判为「宽屏」，两块并排就挤在一起。
    final wide = SkeletonScope.widthOf(context) >= 900;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      height: itemWidth + 58,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: wide ? 32 : 16),
        itemCount: songs.length,
        physics: const BouncingScrollPhysics(),
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final song = songs[index];
          final active =
              currentSong != null && song.matchesPlaybackTrack(currentSong!);
          return SizedBox(
            width: itemWidth,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              onTap: () => onTap(index),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    child: Stack(
                      children: [
                        Artwork(
                          url: song.coverUrl,
                          size: itemWidth,
                          borderRadius: AppRadius.lg,
                        ),
                        if (active)
                          Positioned(
                            left: 6,
                            top: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.onSurface.withValues(alpha: .82),
                                borderRadius: BorderRadius.circular(AppRadius.pill),
                              ),
                              child: Text(
                                '播放中',
                                style: textTheme.labelSmall?.copyWith(
                                  color: scheme.surface,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _StatsGrid extends StatelessWidget {
  const _StatsGrid({
    required this.wide,
    required this.likedCount,
    required this.downloadCount,
    required this.localCount,
    required this.onLiked,
    required this.onDownloads,
    required this.onLocal,
  });

  final bool wide;
  final int likedCount;
  final int downloadCount;
  final int localCount;
  final VoidCallback onLiked;
  final VoidCallback onDownloads;
  final VoidCallback onLocal;

  @override
  Widget build(BuildContext context) {
    final cards = <Widget>[
      _StatCard(
        icon: Icons.favorite_rounded,
        label: '我喜欢的音乐',
        value: '$likedCount',
        unit: '首',
        onTap: onLiked,
      ),
      _StatCard(
        icon: Icons.download_rounded,
        label: '已下载',
        value: '$downloadCount',
        unit: '首',
        onTap: onDownloads,
      ),
      _StatCard(
        icon: Icons.folder_rounded,
        label: '本地音乐',
        value: '$localCount',
        unit: '首',
        onTap: onLocal,
      ),
    ];

    final horizontal = wide ? 32.0 : 16.0;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontal),
      child: wide
          ? Row(
              children: [
                for (var i = 0; i < cards.length; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(child: cards[i]),
                ],
              ],
            )
          : Column(
              children: [
                for (var i = 0; i < cards.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  cards[i],
                ],
              ],
            ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.unit,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final String unit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return LiquidGlassCard(
      blurSigma: 18,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: scheme.onSurface.withValues(alpha: .06),
              border: Border.all(color: scheme.onSurface.withValues(alpha: .1)),
            ),
            child: Icon(icon, size: 19, color: scheme.onSurface),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              label,
              style: textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Text(
            value,
            style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(width: 3),
          Text(
            unit,
            style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- 音乐源

class _SourceGrid extends StatelessWidget {
  const _SourceGrid({required this.wide, required this.onTap});

  final bool wide;
  final void Function(String platform) onTap;

  static const _entries = <_SourceEntry>[
    _SourceEntry(
      name: '网易云音乐',
      tag: 'WY',
      desc: '曲库与歌词质量最稳，社区音源脚本最多',
      defaultQuality: '320k / FLAC',
    ),
    _SourceEntry(
      name: 'QQ 音乐',
      tag: 'TX',
      desc: '版权覆盖广，适合补充网易云缺失的歌',
      defaultQuality: '320k / FLAC',
    ),
    _SourceEntry(
      name: '汽水音乐',
      tag: 'SD',
      desc: '抖音系曲库，暂无成熟公开脚本，先做占位',
      defaultQuality: '待接入',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final horizontal = wide ? 32.0 : 16.0;
    final cards = [
      for (final entry in _entries)
        _SourceCard(
          entry: entry,
          onTap: () => onTap(entry.name),
        ),
    ];

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontal),
      child: wide
          ? Row(
              children: [
                for (var i = 0; i < cards.length; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(child: cards[i]),
                ],
              ],
            )
          : Column(
              children: [
                for (var i = 0; i < cards.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  cards[i],
                ],
              ],
            ),
    );
  }
}

class _SourceEntry {
  const _SourceEntry({
    required this.name,
    required this.tag,
    required this.desc,
    required this.defaultQuality,
  });

  final String name;
  final String tag;
  final String desc;
  final String defaultQuality;
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({required this.entry, required this.onTap});

  final _SourceEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return LiquidGlassCard(
      blurSigma: 18,
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  color: scheme.onSurface.withValues(alpha: .07),
                  border: Border.all(
                    color: scheme.onSurface.withValues(alpha: .1),
                  ),
                ),
                child: Text(
                  entry.tag,
                  style: textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: .5,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  entry.name,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Icon(
                Icons.add_circle_outline_rounded,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            entry.desc,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            entry.defaultQuality,
            style: textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              letterSpacing: .4,
            ),
          ),
        ],
      ),
    );
  }
}

class _GuideRow extends StatelessWidget {
  const _GuideRow({required this.index, required this.text});

  final String index;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.onSurface.withValues(alpha: .08),
          ),
          child: Text(
            index,
            style: textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.55,
            ),
          ),
        ),
      ],
    );
  }
}
