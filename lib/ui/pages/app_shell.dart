import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design_tokens.dart';
import '../layout/skeleton.dart';
import '../settings_section.dart';

import 'package:flutter/services.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/download_controller.dart';
import '../../controllers/player_controller.dart';
import '../../controllers/theme_controller.dart';
import '../../controllers/local_music_controller.dart';
import '../../services/cache_service.dart';
import '../../services/app_events.dart';
import '../../services/macos_system_service.dart';
import '../../services/music_api.dart';
import '../widgets/desktop_player_bar.dart';
import '../widgets/brand_mark.dart';
import '../widgets/liquid_glass_ui.dart';
import '../widgets/badge_aware_progress_ring.dart';
import '../widgets/mini_player.dart';
import '../widgets/artwork.dart';
import '../widgets/car_left_player_panel.dart';
import '../widgets/player_queue_view.dart';
import '../widgets/shell_top_bar.dart';
import '../widgets/state_selector.dart';
import '../widgets/toast.dart';
import '../adaptive_layout.dart';
import 'downloaded_songs_page.dart';
import 'home_page.dart';
import 'library_page.dart';
import 'local_songs_page.dart';
import 'playback_history_page.dart';
import 'playlists_hub_page.dart';
import 'player_page.dart';
import 'search_page.dart';
import 'search_results_view.dart';
import 'settings_page.dart';
import 'source_catalog_page.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.api,
    required this.auth,
    required this.player,
    required this.cache,
    required this.downloads,
    required this.theme,
    required this.localMusic,
    this.playbackRestored,
  });

  final MusicApi api;
  final AuthController auth;
  final PlayerController player;
  final CacheService cache;
  final DownloadController downloads;
  final ThemeController theme;
  final LocalMusicController localMusic;
  final Future<void>? playbackRestored;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with SingleTickerProviderStateMixin {
  // 0=首页, 1=每日推荐, 2=排行榜, 3=播放列表(最近播放/已下载/本地音乐)
  var _index = 0;
  final _navigatorKey = GlobalKey<NavigatorState>();

  // 播放页覆盖层与桌面右侧队列抽屉
  final ValueNotifier<({bool visible, bool occluded})> _playerOverlayState =
      ValueNotifier((visible: false, occluded: false));
  bool get _playerVisible => _playerOverlayState.value.visible;
  bool get _shellOccluded => _playerOverlayState.value.occluded;
  bool _waitingForPlayback = false;
  PlayerRoute? _linkedPlayerRoute;
  Route<void>? _settingsRoute;
  bool _desktopQueueVisible = false;

  /// 搜索是内容区的一种状态，不是一层路由。
  ///
  /// 打开后左导航选中项不变，只有右侧内容区换成结果视图；
  /// 返回键只在搜索态出现，点了清空关键词并回到进入前的那一页。
  bool _searchMode = false;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  /// 上一次提交搜索的时间：用于三条提交路径之间的去重。
  DateTime? _lastSubmitAt;

  /// 同一个关键词又按了一次回车时自增，让结果视图重跑一遍。
  final ValueNotifier<int> _searchRefresh = ValueNotifier<int>(0);

  /// 当前是否是「桌面形态（有顶栏）」：它的搜索框常驻，不需要内置搜索条。
  bool _desktopSearchEnabled = false;
  /// 导航栏当前是否折叠。外壳要靠它算出内容区可用宽度，
  /// 否则按全窗口算列数会偏多（见 docs/layout-skeleton.md）。
  bool _railCollapsed = false;
  late final AnimationController _playerController;
  double _playerDragStartValue = 1.0; // 手势开始时动画值
  double _playerDragDistance = 0; // 跟随手指的累计拖动距离
  double _playerScreenWidth = 1;
  late List<Widget> _portraitPages;
  late List<Widget> _carPages;

  void _switchToMyTab() {
    // 「我的」（资料库）不再占左栏位置：最近播放/已下载/本地音乐都进了播放列表，
    // 资料库改由首页的资料库卡片直接打开。
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    navigator.push(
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

  void _rebuildCachedPages() {
    final homePage = HomePage(
      api: widget.api,
      auth: widget.auth,
      player: widget.player,
      cache: widget.cache,
      theme: widget.theme,
      downloads: widget.downloads,
      localMusic: widget.localMusic,
      onSwitchToMyTab: _switchToMyTab,
    );
    // 排行榜改为「插件榜单」：内容全部来自用户导入的 MusicFree 插件，
    // 内置接口版的 RankPage 先留着，等 MusicFree 通道稳定后再整页替换。
    final rankPage = SourceCatalogPage(
      player: widget.player,
      auth: widget.auth,
      embedded: true,
      title: '排行榜',
    );
    final dailyPage = SourceCatalogPage(
      player: widget.player,
      auth: widget.auth,
      embedded: true,
      initialTab: 1,
      title: '每日推荐',
    );
    final historyPage = PlaybackHistoryPage(
      api: widget.api,
      auth: widget.auth,
      player: widget.player,
      embedded: true,
    );
    final downloadsPage = DownloadedSongsPage(
      api: widget.api,
      auth: widget.auth,
      player: widget.player,
      downloads: widget.downloads,
      embedded: true,
    );
    final localPage = LocalSongsPage(
      player: widget.player,
      localMusic: widget.localMusic,
      auth: widget.auth,
      embedded: true,
    );
    final libraryPage = LibraryPage(
      api: widget.api,
      auth: widget.auth,
      player: widget.player,
      downloads: widget.downloads,
      theme: widget.theme,
      localMusic: widget.localMusic,
    );
    // 顺序必须与左栏 tabs 完全一致：
    // 0 首页 / 1 每日推荐 / 2 排行榜 / 3 播放列表（最近播放+已下载+本地音乐）
    final pages = <Widget>[
      homePage,
      dailyPage,
      rankPage,
      PlaylistsHubPage(
        history: historyPage,
        downloads: downloadsPage,
        local: localPage,
      ),
    ];
    _portraitPages = pages;
    // 车机保留原来的精简顺序：首页 / 我的 / 排行榜
    _carPages = [homePage, libraryPage, rankPage];
  }

  void _setOverlayState({bool? visible, bool? occluded}) {
    final next = (
      visible: visible ?? _playerVisible,
      occluded: occluded ?? _shellOccluded,
    );
    if (_playerOverlayState.value != next) {
      _playerOverlayState.value = next;
    }
  }

  @override
  void initState() {
    super.initState();
    _rebuildCachedPages();
    _playerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    )..addListener(_syncShellOccluded);
    AppEvents.pendingSearch.addListener(_onSearchRequest);
    widget.auth.addListener(_onSearchRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onSearchRequest());
    AppEvents.openPlayerRequest.addListener(_onOpenPlayerRequest);
    AppEvents.openSettingsRequest.addListener(_onOpenSettingsRequest);
    AppEvents.escapeRequest.addListener(_onEscapeRequest);
    // 冷启动深链（如小部件点击或外部链接）可能早于本组件挂载：统一等待会话与队列恢复。
    widget.auth.addListener(_onOpenPlayerRequest);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onOpenPlayerRequest());
  }

  NavigatorState _activeNavigator(BuildContext context) {
    return _navigatorKey.currentState ??
        Toast.navigatorKey.currentState ??
        Navigator.of(context);
  }

  /// 进入搜索态：不 push 路由，只把内容区换成搜索结果。
  ///
  /// 桌面形态（有顶栏、有导航栏）下，点顶栏搜索框只聚焦、只让光标闪，
  /// 内容区一点不动（PRD FR-04.1）；回车后才由 [submitSearch] 切换到结果页。
  /// 窄屏没有顶栏输入框，仍然沿用旧的「进搜索态 + 自动聚焦」。
  void _openSearch(BuildContext context, {String initialKeyword = ''}) {
    _closePlayer();
    final keyword = initialKeyword.trim();
    if (!_desktopSearchEnabled) {
      // 窄屏：直接进搜索态，输入条自带 autofocus。
      if (keyword.isNotEmpty) _searchController.text = keyword;
      setState(() {
        _searchMode = true;
        _searchQuery = keyword;
      });
      _searchFocusNode.requestFocus();
      return;
    }
    if (keyword.isEmpty) {
      // 光聚焦，什么都不切。
      _searchFocusNode.requestFocus();
      return;
    }
    // 深链/快捷键带了关键词：等价于已经回车，直接出结果。
    _searchController.text = keyword;
    _submitSearch(keyword);
  }

  /// 回车/点确认：只有这里才把内容区切到结果页。
  ///
  /// 已经在结果页时再回车 = 原地换关键词重搜，不退出重进。
  void _submitSearch(String raw) {
    final keyword = raw.trim();
    debugPrint('[Cielora][search] submit-route "$keyword"');
    if (keyword.isEmpty) return;
    // 同一次回车可能同时从 TextField 的 onSubmitted 和顶栏的 KeyEvent 到达：
    // 同一关键词 350ms 内只算一次，避免结果页白跑一遍请求。
    final now = DateTime.now();
    if (_lastSubmitAt != null &&
        keyword == _searchQuery &&
        now.difference(_lastSubmitAt!) < const Duration(milliseconds: 350)) {
      debugPrint('[Cielora][search] submit-dedup "$keyword"');
      return;
    }
    _lastSubmitAt = now;
    _closePlayer();
    final changed = !_searchMode || keyword != _searchQuery;
    setState(() {
      _searchMode = true;
      _searchQuery = keyword;
    });
    if (!changed) {
      // 同一个关键词又按了一次回车：让结果视图自己重跑一遍。
      _searchRefresh.value++;
    }
  }

  /// 退出搜索态：清空关键词、收起输入、内容区回到原来的页面。
  void _exitSearch() {
    if (!_searchMode) return;
    debugPrint('[Cielora][search] exit');
    _searchFocusNode.unfocus();
    _searchController.clear();
    setState(() {
      _searchMode = false;
      _searchQuery = '';
    });
  }

  /// 窄屏专用：没有常驻顶栏，搜索条挂在内容区顶上。
  ///
  /// 桌面形态不用它——那边搜索框在顶栏功能区里（docs/layout-skeleton.md §2.1）。
  Widget _buildSearchBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: LayoutSkeleton.topBarHeight,
      child: Row(
        children: [
          IconButton(
            tooltip: '返回（Esc）',
            icon: const Icon(Icons.arrow_back_rounded, size: 20),
            onPressed: _exitSearch,
          ),
          const SizedBox(width: LayoutSkeleton.spaceXs),
          Expanded(
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              autofocus: true,
              textInputAction: TextInputAction.search,
              style: Theme.of(context).textTheme.titleSmall,
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: '搜索歌曲、专辑、歌手或歌单',
                hintStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              // 和桌面一致：输入过程不搜，回车才搜。
              onSubmitted: _submitSearch,
            ),
          ),
          const SizedBox(width: LayoutSkeleton.spaceS),
        ],
      ),
    );
  }

  void _onSearchRequest() {
    final keyword = AppEvents.pendingSearch.value;
    // 游客也能搜索：登录只影响云端歌单与收藏同步，不该拦住本地搜索。
    if (!mounted || keyword == null || widget.auth.isRestoring) {
      return;
    }
    AppEvents.pendingSearch.value = null;
    _openSearch(context, initialKeyword: keyword);
  }

  void _onOpenPlayerRequest() {
    if (!mounted || !AppEvents.hasPendingOpenPlayer) return;
    if (widget.auth.isRestoring || _waitingForPlayback) {
      return;
    }
    if (widget.player.currentSong == null && widget.playbackRestored != null) {
      _waitingForPlayback = true;
      unawaited(
        widget.playbackRestored!.whenComplete(() {
          _waitingForPlayback = false;
          _presentLinkedPlayer();
        }),
      );
      return;
    }
    _presentLinkedPlayer();
  }

  void _presentLinkedPlayer() {
    if (!mounted ||
        widget.auth.isRestoring ||
        !AppEvents.consumePendingOpenPlayer()) {
      return;
    }
    if (MacosSystemService.isMacOS) {
      unawaited(MacosSystemService.showMainWindow());
    }
    // 二级页在首页覆盖层之上，使用迷你播放器路由，返回时保留原页面。
    if (widget.player.currentSong != null &&
        ModalRoute.of(context)?.isCurrent == false) {
      if (_linkedPlayerRoute?.isCurrent == true) return;
      final route = PlayerRoute(widget.player, widget.auth);
      _linkedPlayerRoute = route;
      Navigator.of(context, rootNavigator: true).push(route).whenComplete(() {
        if (identical(_linkedPlayerRoute, route)) _linkedPlayerRoute = null;
      });
    } else if (!_playerVisible) {
      _openPlayer();
    }
  }

  void _onOpenSettingsRequest() {
    // 设置页里绝大多数开关都是本地设置，游客必须能进。
    if (!mounted || widget.auth.isRestoring) return;
    _closePlayer();
    _openSettings(context, section: AppEvents.consumePendingSettingsSection());
  }

  void _onEscapeRequest() {
    if (!mounted) return;
    _handleEscape();
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        oldWidget.auth != widget.auth ||
        oldWidget.player != widget.player ||
        oldWidget.cache != widget.cache ||
        oldWidget.downloads != widget.downloads ||
        oldWidget.theme != widget.theme ||
        oldWidget.localMusic != widget.localMusic) {
      if (oldWidget.auth != widget.auth) {
        oldWidget.auth.removeListener(_onSearchRequest);
        oldWidget.auth.removeListener(_onOpenPlayerRequest);
        widget.auth.addListener(_onSearchRequest);
        widget.auth.addListener(_onOpenPlayerRequest);
      }
      _rebuildCachedPages();
    }
  }

  @override
  void dispose() {
    widget.auth.removeListener(_onSearchRequest);
    widget.auth.removeListener(_onOpenPlayerRequest);
    AppEvents.pendingSearch.removeListener(_onSearchRequest);
    AppEvents.openPlayerRequest.removeListener(_onOpenPlayerRequest);
    AppEvents.openSettingsRequest.removeListener(_onOpenSettingsRequest);
    AppEvents.escapeRequest.removeListener(_onEscapeRequest);
    _playerController.removeListener(_syncShellOccluded);
    _playerController.dispose();
    _playerOverlayState.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _syncShellOccluded() {
    final occluded = _playerVisible && _playerController.value >= 1.0;
    if (occluded != _shellOccluded && mounted) {
      _setOverlayState(occluded: occluded);
    }
  }

  void _openPlayer() {
    if (widget.player.currentSong == null) {
      Toast.info('当前暂无正在播放的歌曲');
      return;
    }
    _setOverlayState(visible: true, occluded: false);
    _playerController.forward(from: 0);
  }

  void _closePlayer() {
    if (!_playerVisible) return;
    if (_playerController.status == AnimationStatus.reverse ||
        _playerController.isDismissed) {
      return;
    }
    if (_shellOccluded) {
      _setOverlayState(occluded: false);
    }
    _playerController.reverse().then((_) {
      if (mounted && _playerController.isDismissed) {
        _setOverlayState(visible: false, occluded: false);
      }
    });
  }

  Widget _wrapPlayerOverlay(Widget shell) {
    return ValueListenableBuilder<({bool visible, bool occluded})>(
      valueListenable: _playerOverlayState,
      child: RepaintBoundary(child: shell),
      builder: (context, overlay, cachedShell) {
        return Stack(
          children: [
            // 底层页面单独隔离成合成层：播放页滑入/滑出时只重绘覆盖层；
            // 完全展开遮挡后关闭底层 Ticker 与 Offstage，避免黑胶旋转、进度环和模糊底栏空转。
            ExcludeSemantics(
              excluding: overlay.visible,
              child: TickerMode(
                enabled: !overlay.occluded,
                child: Offstage(offstage: overlay.occluded, child: cachedShell),
              ),
            ),
            if (overlay.visible)
              Positioned.fill(
                child: PlayerRouteSemantics(
                  animation: _playerController,
                  child: _buildPlayerOverlay(),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildPlayerOverlay() {
    final size = MediaQuery.sizeOf(context);
    // Mac 的主界面覆盖层与二级页路由统一由 PlayerPage 驱动进出动画。
    if (MacosSystemService.isMacOS ||
        (!AdaptiveLayout.isWatchSize(size) && size.height >= size.width)) {
      return PlayerPage(
        player: widget.player,
        auth: widget.auth,
        onClose: _closePlayer,
        transition: _playerController,
      );
    }
    // 手表等极小屏上左缘手势条按比例收窄，否则 60dp 会吞掉近 1/3 屏宽的
    // 触摸事件，导致播放页中部竖滑失效（内容看着"滑不动"）。
    final isWatch = AdaptiveLayout.isWatch(context);
    // 左缘手势条起点：TopBar（SafeArea + 8 padding + 48 按钮）之下，
    // 避免 opaque 条遮挡播放页左上角返回按钮。
    final topBarBottom =
        MediaQuery.paddingOf(context).top + (isWatch ? 40 : 64);
    // 底部留出控制按钮与歌词缩放按钮区域，避免 opaque 条遮挡点击。
    final bottomControlsHeight =
        MediaQuery.paddingOf(context).bottom + (isWatch ? 48 : 96);
    return Stack(
      children: [
        SlideTransition(
          position: _playerController.drive(
            Tween<Offset>(
              begin: const Offset(1.0, 0.0),
              end: Offset.zero,
            ).chain(CurveTween(curve: Curves.easeOutCubic)),
          ),
          // ClipRect 必须放在 SlideTransition 内部、包着 PlayerPage：
          // 1) 播放页内的 _ArtworkBackground 使用 OverflowBox 把封面放大
          //    1.5 倍 + ImageFiltered(blur 34)，模糊层是 offscreen layer
          //    合成，会绕过外层 Stack 的 clip；ClipRect 作为 ImageFiltered
          //    的 RenderObject 祖先能约束其绘制边界；
          // 2) ClipRect 跟随 SlideTransition 移动，裁剪边界 = 移动后的
          //    播放页边界，关闭时放大溢出的模糊封面被裁掉，不再盖在底层
          //    首页上造成"模糊遮罩"。
          child: RepaintBoundary(
            child: ClipRect(
              child: PlayerPage(
                player: widget.player,
                auth: widget.auth,
                onClose: _closePlayer,
              ),
            ),
          ),
        ),
        // 左缘手势条：仅触屏移动端使用，避免桌面横屏左侧 60px 区域被隐形遮挡。
        if (!AdaptiveLayout.isDesktop)
          Positioned(
            left: 0,
            top: topBarBottom,
            bottom: bottomControlsHeight,
            width: isWatch ? 24 : 60,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (details) {
                _playerDragStartValue = _playerController.value;
                _playerScreenWidth = MediaQuery.sizeOf(context).width;
                _playerDragDistance = 0;
              },
              onHorizontalDragUpdate: (details) {
                final delta = details.primaryDelta ?? 0;
                _playerDragDistance += delta;
                final maxDrag = _playerScreenWidth;
                final progress =
                    (_playerDragStartValue - (_playerDragDistance / maxDrag))
                        .clamp(0.0, 1.0);
                _playerController.value = progress;
              },
              onHorizontalDragEnd: (details) {
                final velocity = details.primaryVelocity ?? 0;
                final shouldClose =
                    _playerDragDistance > _playerScreenWidth * 0.25 ||
                    (velocity > 200 && _playerDragDistance > 0);
                _playerDragDistance = 0;
                if (shouldClose) {
                  _closePlayer();
                } else {
                  _playerController.animateBack(1.0);
                }
              },
              onHorizontalDragCancel: () {
                _playerDragDistance = 0;
                if (_playerController.value < 1.0) {
                  _playerController.animateBack(1.0);
                }
              },
            ),
          ),
      ],
    );
  }

  /// 当前显示的页索引：与左栏 tabs、[_portraitPages] 完全同一套顺序。
  int _getPortraitIndex() => _index.clamp(0, _portraitPages.length - 1);

  void _setPortraitIndex(int index) {
    // 左栏顺序与 _portraitPages 一一对应（首页/每日推荐/排行榜/播放列表），
    // 直接按索引取页，不再做旧版 4 项的下标重映射。
    setState(() => _index = index.clamp(0, _portraitPages.length - 1));
  }

  void _handleEscape() {
    if (_playerVisible) {
      _closePlayer();
      return;
    }
    if (_desktopQueueVisible) {
      setState(() => _desktopQueueVisible = false);
      return;
    }
    // 搜索态下 Esc 就是那个返回键：清空关键词、回到进入前的页面。
    if (_searchMode) {
      _exitSearch();
      return;
    }
    final innerNav = _navigatorKey.currentState;
    if (innerNav != null && innerNav.canPop()) {
      unawaited(innerNav.maybePop());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AdaptiveLayout.isDesktop) {
      return AppShortcutScope(
        player: widget.player,
        child: _buildShell(context),
      );
    }
    // 完整应用已由 KaMusicApp 的 MaterialApp.builder 在根 Navigator 外层挂载全局
    // AppShortcutScope，此处仅在独立挂载 AppShell（如单页测试）时兜底包裹。
    if (context.findAncestorWidgetOfExactType<AppShortcutScope>() != null) {
      return _buildShell(context);
    }
    return AppShortcutScope(
      player: widget.player,
      navigatorKey: Toast.navigatorKey,
      onEscape: _handleEscape,
      onOpenSearch: () => _openSearch(context),
      onOpenSettings: () {
        _closePlayer();
        _openSettings(context);
      },
      child: _buildShell(context),
    );
  }

  Widget _buildShell(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final colorScheme = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height;

    // 车机布局：仅在横屏且开启车机模式时启用（左侧播放面板 + 顶栏）。
    // 关闭时回到普通布局（宽屏用 NavigationRail），与原项目行为一致；
    // 平板横屏适配留给上游后续开发。
    if (isLandscape && widget.theme.carModeEnabled) {
      // 车机模式下文字相对放大（保留系统无障碍设置）。
      final baseTextScaler = MediaQuery.textScalerOf(context);
      final scaledTextScaler = _RelativeTextScaler(
        base: baseTextScaler,
        multiplier: widget.theme.carModeScale,
      );
      return _wrapPlayerOverlay(
        MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: scaledTextScaler),
          child: PopScope(
            // 拦截 Android 返回键：先尝试 pop 内层 Navigator（搜索/设置/歌单等
            // push 到内层 Navigator 的页面），内层无法 pop 时才退出应用。
            // 不加 PopScope 会导致返回键只 pop root Navigator（只有一个 AppShell
            // route），从歌单页面返回直接退出应用。
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (_playerVisible) {
                _closePlayer();
                return;
              }
              final nav = _navigatorKey.currentState;
              if (nav != null && nav.canPop()) {
                nav.pop();
              } else {
                SystemNavigator.pop();
              }
            },
            child: Scaffold(
              body: Row(
                children: [
                  // ExcludeSemantics 规避 CarLeftPlayerPanel 频繁响应 player 更新
                  // 导致的 Windows AXTree 竞态崩溃（Flutter Windows 引擎 bug）
                  ExcludeSemantics(
                    excluding:
                        !kIsWeb &&
                        defaultTargetPlatform == TargetPlatform.windows,
                    child: CarLeftPlayerPanel(
                      player: widget.player,
                      auth: widget.auth,
                      onOpenPlayer: _openPlayer,
                    ),
                  ),
                  const VerticalDivider(width: 1, thickness: 1),
                  Expanded(
                    child: Navigator(
                      key: _navigatorKey,
                      onGenerateRoute: (settings) {
                        return MaterialPageRoute(
                          builder: (navContext) {
                            // 车机只有「我的 / 推荐 / 排行榜」三页，播放列表落到「我的」
                            final activePageIndex = switch (_index) {
                              0 => 1,
                              2 => 2,
                              3 => 1,
                              _ => 0,
                            };

                            return Scaffold(
                              body: Column(
                                children: [
                                  _buildCarTopNavBar(navContext, colorScheme),
                                  const Divider(height: 1),
                                  Expanded(
                                    child: _LazyIndexedStack(
                                      index: activePageIndex,
                                      children: _carPages,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Original Portrait / Desktop Layout
    final useNavRail = size.width >= LayoutSkeleton.navRailBreakpoint;
    final useDesktopBar = useNavRail && AdaptiveLayout.isDesktop;
    // 顶栏只属于桌面形态；记下来给搜索入口判断是「只聚焦」还是「进搜索态」。
    _desktopSearchEnabled = useNavRail;
    final portraitIndex = _getPortraitIndex();

    // 内容区可用宽度：有侧栏时扣掉导航栏宽度，移动端直接用窗口宽。
    // 断点与网格列数都以它为准（见 docs/layout-skeleton.md §3、§4）。
    final railWidth = _railCollapsed
        ? LayoutSkeleton.sidebarCollapsedWidth
        : LayoutSkeleton.sidebarExpandedWidth;
    final contentWidth = useNavRail
        ? (size.width - railWidth).clamp(0.0, size.width)
        : size.width;

    Widget pageArea = Stack(
      children: [
        Positioned.fill(
          child: _LazyIndexedStack(
            index: portraitIndex,
            children: _portraitPages,
          ),
        ),
        if (useNavRail && !useDesktopBar)
          Positioned(
            left: 0,
            right: 0,
            bottom: bottomInset + 16,
            child: MiniPlayer(
              player: widget.player,
              auth: widget.auth,
              onOpenPlayer: _openPlayer,
            ),
          ),
        if (useDesktopBar && _desktopQueueVisible) ...[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _desktopQueueVisible = false),
              child: ColoredBox(color: Colors.black.withValues(alpha: .28)),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            bottom: 0,
            width: 360,
            child: Material(
              elevation: 16,
              color: colorScheme.surface,
              child: SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                      child: Row(
                        children: [
                          Text(
                            '播放队列',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const Spacer(),
                          IconButton(
                            tooltip: '关闭队列 (Esc)',
                            icon: const Icon(Icons.close_rounded, size: 20),
                            onPressed: () =>
                                setState(() => _desktopQueueVisible = false),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: PlayerQueueView(
                        player: widget.player,
                        auth: widget.auth,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );

    Widget mainContent = pageArea;

    // 搜索态：桌面形态只换内容区，顶栏搜索框常驻；窄屏才临时加一条搜索栏。
    // 左栏不动、播放条不动，退出后回到原来那一页。
    if (_searchMode) {
      pageArea = Column(
        children: [
          if (!useNavRail) ...[
            _buildSearchBar(context),
            const Divider(height: 1),
          ],
          Expanded(
            child: SearchResultsView(
              player: widget.player,
              query: _searchQuery,
              refreshTick: _searchRefresh,
            ),
          ),
        ],
      );
    }
    mainContent = pageArea;
    if (useNavRail) {
      // 顶栏嵌在内容列里：导航栏从窗口顶一直到播放条上沿（logo 在导航栏内），
      // 顶栏只覆盖内容区宽度，三窗口按钮正好贴窗口右上角（docs §2）。
      final contentColumn = Column(
        children: [
          ShellTopBar(
            searchController: _searchController,
            searchFocusNode: _searchFocusNode,
            searchMode: _searchMode,
            onSearchSubmitted: _submitSearch,
            onExitSearch: _exitSearch,
            onToggleBrightness: _toggleBrightness,
            onOpenSettings: () {
              _closePlayer();
              _openSettings(context);
            },
          ),
          Expanded(child: pageArea),
        ],
      );
      final railAndContent = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _KaNavigationRail(
            currentIndex: portraitIndex,
            onTap: _setPortraitIndex,
            auth: widget.auth,
            api: widget.api,
            player: widget.player,
            onCollapsedChanged: (collapsed) {
              if (collapsed == _railCollapsed || !mounted) return;
              setState(() => _railCollapsed = collapsed);
            },
          ),
          Expanded(child: contentColumn),
        ],
      );
      mainContent = useDesktopBar
          ? Column(
              children: [
                Expanded(child: railAndContent),
                DesktopPlayerBar(
                  player: widget.player,
                  auth: widget.auth,
                  onOpenPlayer: _openPlayer,
                  queueOpen: _desktopQueueVisible,
                  onToggleQueue: () => setState(
                    () => _desktopQueueVisible = !_desktopQueueVisible,
                  ),
                ),
              ],
            )
          : railAndContent;
    }

    return _wrapPlayerOverlay(
      // 底层 Scaffold 会被缓存，返回拦截仍须随浮层开关同步更新。
      ValueListenableBuilder<({bool visible, bool occluded})>(
        valueListenable: _playerOverlayState,
        builder: (context, overlay, child) => PopScope(
          canPop: !overlay.visible,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _playerVisible) _closePlayer();
          },
          child: child!,
        ),
        child: Scaffold(
          extendBody: true,
          backgroundColor: Colors.transparent,
          body: LiquidGlassBackground(
            child: AdaptiveContentPadding(
              child: SkeletonScope(
                contentWidth: contentWidth,
                child: mainContent,
              ),
            ),
          ),
          bottomNavigationBar: useNavRail
              ? null
              : _KaBottomDock(
                  currentIndex: portraitIndex,
                  onTap: _setPortraitIndex,
                  player: widget.player,
                  onOpenPlayer: _openPlayer,
                ),
        ),
      ),
    );
  }

  /// 顶栏的日夜切换：直接把主题模式翻过来，和首页那颗按钮同一套行为。
  Future<void> _toggleBrightness() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    await widget.theme.setThemeMode(
      isDark ? ThemeMode.light : ThemeMode.dark,
    );
  }

  /// 设置页是**独立框架**：push 到根 Navigator，导航栏/顶栏/问候行全部让位，
  /// 只有播放条要跟着（设置里也能切歌），返回即回主框架。
  /// [section] 指定打开后落在哪一栏：品牌标进「关于」、音源徽标进「音源」。
  void _openSettings(BuildContext context, {SettingsSection? section}) {
    if (_settingsRoute?.isCurrent == true) return;
    final route = MaterialPageRoute<void>(
      builder: (_) => SettingsPage(
        api: widget.api,
        auth: widget.auth,
        player: widget.player,
        theme: widget.theme,
        downloads: widget.downloads,
        cache: widget.cache,
        localMusic: widget.localMusic,
        initialSection: section,
      ),
    );
    _settingsRoute = route;
    _activeNavigator(context).push(route).whenComplete(() {
      if (identical(_settingsRoute, route)) _settingsRoute = null;
      // 设置里可能增删/启停了音源，回来让顶栏徽标重读一次。
      AppEvents.notifySourceStatusChanged();
    });
  }

  Widget _buildCarTopNavBar(BuildContext context, ColorScheme colorScheme) {
    final tabs = ['我的', '推荐', '排行榜'];
    final topInset = MediaQuery.paddingOf(context).top;
    return Container(
      // 顶部加上状态栏高度，避免导航栏内容被状态栏遮挡
      padding: EdgeInsets.fromLTRB(16, topInset, 16, 0),
      height: 72 + topInset, // Increased from 64
      child: Row(
        children: [
          // Search Pill Button
          GestureDetector(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SearchPage(
                  api: widget.api,
                  auth: widget.auth,
                  player: widget.player,
                ),
              ),
            ),
            child: Container(
              height: 46, // Increased from 38
              padding: const EdgeInsets.symmetric(
                horizontal: 20,
              ), // Increased from 16
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: .54,
                ),
                borderRadius: BorderRadius.circular(
                  AppRadius.xxl,
                ), // Increased from 19 (height/2)
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.search_rounded,
                    color: colorScheme.onSurfaceVariant,
                    size: 22, // Increased from 20
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '搜索',
                    style: TextStyle(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: 16, // Increased from default
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 32), // Increased from 24
          // Choice Chip Tabs
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final entry in tabs.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                      ), // Increased from 6
                      child: ChoiceChip(
                        showCheckmark: false,
                        label: Text(
                          entry.$2,
                          style: TextStyle(
                            fontSize: 17, // Increased from default
                            fontWeight: _index == entry.$1
                                ? FontWeight.w900
                                : FontWeight.w600,
                          ),
                        ),
                        selected: _index == entry.$1,
                        onSelected: (selected) {
                          if (selected) {
                            setState(() {
                              _index = entry.$1;
                            });
                          }
                        },
                        selectedColor: colorScheme.primary.withValues(
                          alpha: 0.18,
                        ),
                        labelStyle: TextStyle(
                          color: _index == entry.$1
                              ? colorScheme.primary
                              : colorScheme.onSurfaceVariant,
                        ),
                        backgroundColor: Colors.transparent,
                        side: BorderSide.none,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ), // Added explicit padding
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            AppRadius.md,
                          ), // Added explicit shape for larger tap area
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          // Settings Icon
          IconButton(
            tooltip: '设置',
            iconSize: 28, // Increased iconSize from default (24)
            icon: const Icon(Icons.settings_rounded),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => SettingsPage(
                    api: widget.api,
                    auth: widget.auth,
                    player: widget.player,
                    theme: widget.theme,
                    downloads: widget.downloads,
                    cache: widget.cache,
                    localMusic: widget.localMusic,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 只在首次被选中时才构建对应 child 的 [IndexedStack]。
///
/// 普通 IndexedStack 会一次性构建全部 children，导致所有页面
/// 都在 initState 中发起网络请求。这里通过懒构建
/// 保证只有被访问过的 tab 才会真正初始化，避免重复请求与重复监听。
class _LazyIndexedStack extends StatefulWidget {
  const _LazyIndexedStack({required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<_LazyIndexedStack> createState() => _LazyIndexedStackState();
}

class _LazyIndexedStackState extends State<_LazyIndexedStack>
    with SingleTickerProviderStateMixin {
  final _built = <int>{};

  /// 切换页面时的「淡入 + 轻微上移」，模仿 Material 3 的 fade-through：
  /// 只让新页面从 0.55 透明度淡入，旧页面瞬间让位，不会有整屏闪黑。
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  late final Animation<double> _fade = Tween<double>(
    begin: .55,
    end: 1,
  ).animate(CurvedAnimation(parent: _enter, curve: AppMotion.ease));
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, .012),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _enter, curve: AppMotion.ease));

  @override
  void initState() {
    super.initState();
    _built.add(widget.index);
  }

  @override
  void didUpdateWidget(covariant _LazyIndexedStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _built.add(widget.index);
      _enter.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: IndexedStack(
          index: widget.index,
          children: [
            for (var i = 0; i < widget.children.length; i++)
              _built.contains(i)
                  ? TickerMode(
                      enabled: i == widget.index,
                      child: widget.children[i],
                    )
                  : const SizedBox.shrink(),
          ],
        ),
      ),
    );
  }
}

/// 在已有 [TextScaler] 基础上再乘固定倍数（Flutter 内置 TextScaler 无 `*` 运算符）。
class _RelativeTextScaler extends TextScaler {
  const _RelativeTextScaler({required this.base, required this.multiplier});

  final TextScaler base;
  final double multiplier;

  @override
  double scale(double fontSize) => base.scale(fontSize) * multiplier;

  @override
  double get textScaleFactor {
    // ignore: deprecated_member_use
    final baseFactor = base.textScaleFactor;
    return baseFactor * multiplier;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _RelativeTextScaler &&
          base == other.base &&
          multiplier == other.multiplier;

  @override
  int get hashCode => Object.hash(base, multiplier);

  @override
  String toString() => '$base × $multiplier';
}

/// 全局快捷键作用域（桌面端）：
/// - 空格播放/暂停、左右键切歌（在文本输入框聚焦时自动禁用放行，避免吞空格和方向键）
/// - Esc 关闭播放页或队列抽屉
/// - Cmd/Ctrl+Up/Down 调节应用内音量
/// - Cmd/Ctrl+F 搜索，Cmd+, 打开设置
class AppShortcutScope extends StatefulWidget {
  const AppShortcutScope({
    super.key,
    required this.player,
    required this.child,
    this.navigatorKey,
    this.onEscape,
    this.onOpenSearch,
    this.onOpenSettings,
  });

  final PlayerController player;
  final Widget child;
  final GlobalKey<NavigatorState>? navigatorKey;
  final VoidCallback? onEscape;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenSettings;

  @override
  State<AppShortcutScope> createState() => _AppShortcutScopeState();
}

class _AppShortcutScopeState extends State<AppShortcutScope> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'AppShortcutScope');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _handleEscape() {
    final nav = widget.navigatorKey?.currentState;
    if (nav != null && nav.canPop()) {
      unawaited(nav.maybePop());
      return;
    }
    widget.onEscape?.call();
  }

  @override
  Widget build(BuildContext context) {
    final isMac = !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
    return Shortcuts(
      shortcuts: {
        const SingleActivator(LogicalKeyboardKey.space):
            const _PlayPauseIntent(),
        const SingleActivator(LogicalKeyboardKey.arrowRight):
            const _NextIntent(),
        const SingleActivator(LogicalKeyboardKey.arrowLeft):
            const _PreviousIntent(),
        if (AdaptiveLayout.isDesktop) ...{
          const SingleActivator(LogicalKeyboardKey.escape):
              const _EscapeIntent(),
          SingleActivator(
            LogicalKeyboardKey.arrowUp,
            meta: isMac,
            control: !isMac,
          ): const _VolumeUpIntent(),
          SingleActivator(
            LogicalKeyboardKey.arrowDown,
            meta: isMac,
            control: !isMac,
          ): const _VolumeDownIntent(),
          SingleActivator(
            LogicalKeyboardKey.keyF,
            meta: isMac,
            control: !isMac,
          ): const _OpenSearchIntent(),
          if (isMac)
            const SingleActivator(LogicalKeyboardKey.comma, meta: true):
                const _OpenSettingsIntent(),
        },
      },
      child: Actions(
        actions: {
          _PlayPauseIntent: _NonEditingCallbackAction<_PlayPauseIntent>(
            onInvoke: () => unawaited(widget.player.togglePlay()),
          ),
          _NextIntent: _NonEditingCallbackAction<_NextIntent>(
            onInvoke: () => unawaited(widget.player.next()),
          ),
          _PreviousIntent: _NonEditingCallbackAction<_PreviousIntent>(
            onInvoke: () => unawaited(widget.player.previous()),
          ),
          _EscapeIntent: _EscapeCallbackAction(
            onEscape: _handleEscape,
            scopeFocusNode: _focusNode,
          ),
          _VolumeUpIntent: _NonEditingCallbackAction<_VolumeUpIntent>(
            onInvoke: () => unawaited(widget.player.adjustVolume(0.05)),
          ),
          _VolumeDownIntent: _NonEditingCallbackAction<_VolumeDownIntent>(
            onInvoke: () => unawaited(widget.player.adjustVolume(-0.05)),
          ),
          _OpenSearchIntent: CallbackAction<_OpenSearchIntent>(
            onInvoke: (_) {
              widget.onOpenSearch?.call();
              return null;
            },
          ),
          _OpenSettingsIntent: CallbackAction<_OpenSettingsIntent>(
            onInvoke: (_) {
              widget.onOpenSettings?.call();
              return null;
            },
          ),
        },
        child: Focus(
          focusNode: _focusNode,
          autofocus: true,
          skipTraversal: AdaptiveLayout.isDesktop,
          child: widget.child,
        ),
      ),
    );
  }
}

/// 仅在非文本编辑态启用的快捷键 Action：输入框聚焦时返回 `isEnabled = false`，
/// 令 Flutter 放行按键事件给平台输入法，不吞掉空格与方向键。
class _NonEditingCallbackAction<T extends Intent> extends Action<T> {
  _NonEditingCallbackAction({required this.onInvoke});

  final VoidCallback onInvoke;

  @override
  bool isEnabled(T intent) {
    final focused = FocusManager.instance.primaryFocus;
    final editing = focused?.context
        ?.findAncestorWidgetOfExactType<EditableText>();
    return editing == null;
  }

  @override
  Object? invoke(T intent) {
    onInvoke();
    return null;
  }
}

/// 桌面端 Esc 动作：
/// - 处于中文/日文 IME 组合输入态时放行给原生输入法取消候选词；
/// - 处于普通文本编辑聚焦态时先失焦，二次按 Esc 再关闭弹窗或退出当前页。
class _EscapeCallbackAction extends Action<_EscapeIntent> {
  _EscapeCallbackAction({required this.onEscape, required this.scopeFocusNode});

  final VoidCallback onEscape;
  final FocusNode scopeFocusNode;

  EditableTextState? _focusedEditable() {
    final focused = FocusManager.instance.primaryFocus;
    return focused?.context?.findAncestorStateOfType<EditableTextState>();
  }

  @override
  bool isEnabled(_EscapeIntent intent) {
    final editable = _focusedEditable();
    if (editable != null) {
      final composing = editable.textEditingValue.composing;
      if (composing.isValid && !composing.isCollapsed) {
        return false;
      }
    }
    return true;
  }

  @override
  Object? invoke(_EscapeIntent intent) {
    final focused = FocusManager.instance.primaryFocus;
    final editable = _focusedEditable();
    if (editable != null && focused != null) {
      final enclosing = focused.enclosingScope;
      final staysInsideScope =
          enclosing != null &&
          (enclosing == scopeFocusNode ||
              enclosing.ancestors.contains(scopeFocusNode));
      focused.unfocus();
      if (!staysInsideScope) {
        scopeFocusNode.requestFocus();
      }
      return null;
    }
    onEscape();
    return null;
  }
}

class _PlayPauseIntent extends Intent {
  const _PlayPauseIntent();
}

class _NextIntent extends Intent {
  const _NextIntent();
}

class _PreviousIntent extends Intent {
  const _PreviousIntent();
}

class _EscapeIntent extends Intent {
  const _EscapeIntent();
}

class _VolumeUpIntent extends Intent {
  const _VolumeUpIntent();
}

class _VolumeDownIntent extends Intent {
  const _VolumeDownIntent();
}

class _OpenSearchIntent extends Intent {
  const _OpenSearchIntent();
}

class _OpenSettingsIntent extends Intent {
  const _OpenSettingsIntent();
}

/// 桌面主导航。
///
/// 三块结构：
/// - 顶部：品牌标 + 字标，整块即账号入口（鼠标悬停提示「登录」，已登录显示昵称）
/// - 中部：首页 / 每日推荐 / 排行榜 / 播放列表 / 设置，选中态是一条会滑动的高亮玻璃条
/// - 底部：折叠 / 展开开关，折叠只留图标，展开显示文字
///
/// 动画只用 AnimatedContainer / AnimatedPositioned / AnimatedSize，
/// 不引第三方动画库，滚动时不额外耗 GPU。
class _KaNavigationRail extends StatefulWidget {
  const _KaNavigationRail({
    required this.currentIndex,
    required this.onTap,
    required this.auth,
    required this.api,
    required this.player,
    this.onCollapsedChanged,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;
  final AuthController auth;
  final MusicApi api;
  final PlayerController player;

  /// 折叠状态变化时上报给外壳，让内容区宽度算得准。
  final ValueChanged<bool>? onCollapsedChanged;

  @override
  State<_KaNavigationRail> createState() => _KaNavigationRailState();
}

class _KaNavigationRailState extends State<_KaNavigationRail> {
  static const String _prefKey = 'ui.rail.collapsed';
  static const double _expandedWidth = LayoutSkeleton.sidebarExpandedWidth;
  static const double _collapsedWidth = LayoutSkeleton.sidebarCollapsedWidth;

  bool _collapsed = false;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(_prefKey);
      if (saved != null && mounted) {
        setState(() => _collapsed = saved);
        widget.onCollapsedChanged?.call(_collapsed);
      }
    } catch (_) {
      // 读不到偏好就用默认展开
    }
  }

  Future<void> _toggleCollapsed() async {
    setState(() => _collapsed = !_collapsed);
    widget.onCollapsedChanged?.call(_collapsed);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, _collapsed);
    } catch (_) {
      // 写失败不影响本次会话
    }
  }

  /// 品牌区点开「关于」：不再 push 独立 AboutPage，而是走「设置 → 关于」。
  /// 关于页仍然保留（设置里那一栏就是它），只是入口不再是一级独立页。
  void _openAbout(BuildContext context) {
    AppEvents.requestOpenSettings(section: SettingsSection.about);
  }

  @override
  Widget build(BuildContext context) {
    final isMac = !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
    final collapsed = _collapsed;
    final tabs = <_RailTab>[
      const _RailTab('首页', Icons.home_outlined, Icons.home_rounded),
      const _RailTab(
        '每日推荐',
        Icons.auto_awesome_outlined,
        Icons.auto_awesome_rounded,
      ),
      const _RailTab(
        '排行榜',
        Icons.leaderboard_outlined,
        Icons.leaderboard_rounded,
      ),
      const _RailTab(
        '播放列表',
        Icons.queue_music_outlined,
        Icons.queue_music_rounded,
      ),
    ];

    return AnimatedContainer(
      duration: AppMotion.normal,
      curve: AppMotion.ease,
      width: collapsed ? _collapsedWidth : _expandedWidth,
      // 不再铺底色、不描右边框：导航直接浮在液态玻璃背景上，
      // 展开时不会出现「一整块带边框的面板」，选中态由滑动高亮条自己表达。
      color: Colors.transparent,
      child: SafeArea(
        child: Column(
          children: [
            // 品牌区高度对齐顶栏 60，让 logo 和右侧问候行在同一条水平线上。
            SizedBox(height: isMac ? 6 : 7),
            Padding(
              padding: EdgeInsets.fromLTRB(collapsed ? 10 : 12, 0, 10, 0),
              child: _RailAccountButton(
                collapsed: collapsed,
                isLoggedIn: widget.auth.isLoggedIn,
                nickname: widget.auth.session?.nickname,
                onTap: () => _openAbout(context),
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(horizontal: collapsed ? 8 : 10),
                child: SizedBox(
                  height: _kRailItemHeight * tabs.length,
                  child: Stack(
                    children: [
                      // 单条高亮玻璃：随选中项滑动，尺寸恒定，不会再出现一大一小
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 300),
                        curve: AppMotion.ease,
                        top: widget.currentIndex * _kRailItemHeight + 2,
                        left: 0,
                        right: 0,
                        height: _kRailItemHeight - 4,
                        child: const IgnorePointer(child: _RailHighlight()),
                      ),
                      Column(
                        children: [
                          for (var i = 0; i < tabs.length; i++)
                            _RailItem(
                              label: tabs[i].label,
                              icon: tabs[i].icon,
                              selectedIcon: tabs[i].selectedIcon,
                              selected: widget.currentIndex == i,
                              collapsed: collapsed,
                              onTap: () => widget.onTap(i),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
              child: _RailCollapseToggle(
                collapsed: collapsed,
                onTap: _toggleCollapsed,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const double _kRailItemHeight = 52;

class _RailTab {
  const _RailTab(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// 顶部账号入口：品牌标 + 字标，整块可点，悬停提示「登录」。
class _RailAccountButton extends StatefulWidget {
  const _RailAccountButton({
    required this.collapsed,
    required this.isLoggedIn,
    required this.nickname,
    required this.onTap,
  });

  final bool collapsed;
  final bool isLoggedIn;
  final String? nickname;
  final VoidCallback onTap;

  @override
  State<_RailAccountButton> createState() => _RailAccountButtonState();
}

class _RailAccountButtonState extends State<_RailAccountButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Tooltip(
      message: '关于 Cielora · 版本与更新',
      waitDuration: const Duration(milliseconds: 320),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.ease,
            height: 46,
            padding: EdgeInsets.symmetric(horizontal: widget.collapsed ? 4 : 6),
            decoration: BoxDecoration(
              // 悬停只做轻微放大，不铺底板，避免顶部常年挂着一个「框」。
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Row(
              mainAxisAlignment: widget.collapsed
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              children: [
                AnimatedScale(
                  duration: AppMotion.fast,
                  curve: AppMotion.ease,
                  scale: _hover ? 1.06 : 1,
                  child: BrandMark(size: 30),
                ),
                AnimatedSize(
                  duration: AppMotion.fast,
                  curve: AppMotion.ease,
                  alignment: Alignment.centerLeft,
                  child: widget.collapsed
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(left: 10),
                          child: Text(
                            'Cielora',
                            maxLines: 1,
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w900,
                              letterSpacing: -.6,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 选中态高亮：玻璃圆角条，位置滑动、尺寸固定。
class _RailHighlight extends StatelessWidget {
  const _RailHighlight();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.md),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            scheme.onSurface.withValues(alpha: dark ? .17 : .11),
            scheme.onSurface.withValues(alpha: dark ? .09 : .05),
          ],
        ),
        border: Border.all(
          color: scheme.onSurface.withValues(alpha: dark ? .18 : .10),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? .26 : .05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
    );
  }
}

class _RailItem extends StatefulWidget {
  const _RailItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.collapsed,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final bool collapsed;
  final VoidCallback onTap;

  @override
  State<_RailItem> createState() => _RailItemState();
}

class _RailItemState extends State<_RailItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final fg = widget.selected ? scheme.onSurface : scheme.onSurfaceVariant;

    final content = SizedBox(
      height: _kRailItemHeight,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.ease,
        decoration: BoxDecoration(
          color: _hover && !widget.selected
              ? scheme.onSurface.withValues(alpha: .05)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        padding: EdgeInsets.symmetric(horizontal: widget.collapsed ? 0 : 14),
        child: Row(
          mainAxisAlignment: widget.collapsed
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          children: [
            Icon(
              widget.selected ? widget.selectedIcon : widget.icon,
              size: 21,
              color: fg,
            ),
            AnimatedSize(
              duration: AppMotion.fast,
              curve: AppMotion.ease,
              alignment: Alignment.centerLeft,
              child: widget.collapsed
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        style: textTheme.labelLarge?.copyWith(
                          color: fg,
                          fontWeight: widget.selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );

    final interactive = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: content,
      ),
    );

    if (!widget.collapsed) return interactive;
    return Tooltip(
      message: widget.label,
      waitDuration: const Duration(milliseconds: 350),
      child: interactive,
    );
  }
}

/// 折叠 / 展开开关。
class _RailCollapseToggle extends StatefulWidget {
  const _RailCollapseToggle({required this.collapsed, required this.onTap});

  final bool collapsed;
  final VoidCallback onTap;

  @override
  State<_RailCollapseToggle> createState() => _RailCollapseToggleState();
}

class _RailCollapseToggleState extends State<_RailCollapseToggle> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.collapsed ? '展开侧栏' : '收起侧栏',
      waitDuration: const Duration(milliseconds: 320),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.ease,
            height: 36,
            padding: EdgeInsets.symmetric(
              horizontal: widget.collapsed ? 0 : 10,
            ),
            decoration: BoxDecoration(
              // 无描边：只剩一个安静的图标 + 文字，悬停时才有一层极淡的底。
              color: _hover
                  ? scheme.onSurface.withValues(alpha: .05)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Row(
              mainAxisAlignment: widget.collapsed
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              children: [
                AnimatedRotation(
                  duration: AppMotion.normal,
                  curve: AppMotion.ease,
                  turns: widget.collapsed ? .5 : 0,
                  child: Icon(
                    Icons.first_page_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                AnimatedSize(
                  duration: AppMotion.fast,
                  curve: AppMotion.ease,
                  alignment: Alignment.centerLeft,
                  child: widget.collapsed
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(
                            '收起',
                            maxLines: 1,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 移动端胶囊底栏：首页、排行榜、中央唱片、播放列表。
class _KaBottomDock extends StatelessWidget {
  const _KaBottomDock({
    required this.currentIndex,
    required this.onTap,
    required this.player,
    required this.onOpenPlayer,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;
  final PlayerController player;
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return RepaintBoundary(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          15,
          4,
          15,
          bottomInset > 0 ? bottomInset : 12,
        ),
        // heightFactor: 1 让底栏高度收缩到胶囊本身：作为 Scaffold 的
        // bottomNavigationBar 时高度约束是有限的最大高度，不指定
        // heightFactor 的 Center 会撑满整屏高度，导致胶囊被垂直居中。
        child: Center(
          heightFactor: 1,
          child: Container(
            height: AppLayout.mobileDockHeight,
            constraints: const BoxConstraints(maxWidth: 390),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              boxShadow: AppShadow.floating,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: Builder(
                builder: (context) {
                  final isLiquid = ThemeController.instance.liquidGlassEnabled;
                  final body = DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      color: colorScheme.surface.withValues(
                        alpha: isLiquid ? .76 : .98,
                      ),
                      border: Border.all(color: colorScheme.outlineVariant),
                    ),
                    child: Row(
                      children: [
                        _KaDockDestination(
                          icon: Icons.home_outlined,
                          activeIcon: Icons.home_rounded,
                          label: '首页',
                          isSelected: currentIndex == 0,
                          onTap: () => onTap(0),
                        ),
                        _KaDockDestination(
                          icon: Icons.leaderboard_rounded,
                          activeIcon: Icons.leaderboard_rounded,
                          label: '排行榜',
                          isSelected: currentIndex == 2,
                          onTap: () => onTap(2),
                        ),
                        Expanded(
                          child: _CenterPlayerDisc(
                            player: player,
                            onOpenPlayer: onOpenPlayer,
                          ),
                        ),
                        _KaDockDestination(
                          icon: Icons.queue_music_outlined,
                          activeIcon: Icons.queue_music_rounded,
                          label: '播放列表',
                          isSelected: currentIndex == 3,
                          onTap: () => onTap(3),
                        ),
                      ],
                    ),
                  );

                  if (isLiquid) {
                    return BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                      child: body,
                    );
                  }
                  return body;
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 底栏中央圆形黑胶唱片封面与环形进度条控制器。
class _CenterPlayerDisc extends StatefulWidget {
  const _CenterPlayerDisc({required this.player, required this.onOpenPlayer});

  final PlayerController player;
  final VoidCallback onOpenPlayer;

  @override
  State<_CenterPlayerDisc> createState() => _CenterPlayerDiscState();
}

class _CenterPlayerDiscState extends State<_CenterPlayerDisc>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _rotationController;
  late Listenable _progressListenable;
  bool _appInBackground = false;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
    );
    _progressListenable = Listenable.merge([
      widget.player,
      widget.player.positionNotifier,
    ]);
    widget.player.addListener(_syncRotation);
    WidgetsBinding.instance.addObserver(this);
    _syncRotation();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled != _tickerEnabled) {
      _tickerEnabled = enabled;
      _syncRotation();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appInBackground = state != AppLifecycleState.resumed;
    _syncRotation();
  }

  @override
  void didUpdateWidget(covariant _CenterPlayerDisc oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player) {
      oldWidget.player.removeListener(_syncRotation);
      widget.player.addListener(_syncRotation);
      _progressListenable = Listenable.merge([
        widget.player,
        widget.player.positionNotifier,
      ]);
    }
    _syncRotation();
  }

  @override
  void dispose() {
    widget.player.removeListener(_syncRotation);
    WidgetsBinding.instance.removeObserver(this);
    _rotationController.dispose();
    super.dispose();
  }

  void _syncRotation() {
    if (widget.player.isPlaying && !_appInBackground && _tickerEnabled) {
      if (!_rotationController.isAnimating) {
        _rotationController.repeat();
      }
    } else if (_rotationController.isAnimating) {
      _rotationController.stop(canceled: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return ListenableSelector<({bool hasSong, String? coverUrl})>(
      listenable: widget.player,
      selector: () {
        final song = widget.player.currentSong;
        return (hasSong: song != null, coverUrl: song?.coverUrl);
      },
      builder: (context, discState, _) {
        final hasSong = discState.hasSong;
        final coverUrl = discState.coverUrl;

        return RepaintBoundary(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onOpenPlayer,
            onLongPress: () {
              if (hasSong) {
                HapticFeedback.lightImpact();
                widget.player.togglePlay();
              }
            },
            child: SizedBox(
              height: 60, // 与导航栏同高：ClipRRect 会裁掉一切凸出，CD 必须在栏内居中
              child: Center(
                child: SizedBox.square(
                  dimension: 46,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      // 1. 外圈环形播放进度条（仅显示已播放进度弧线）
                      // 高频 position 独立订阅，避免整条底栏随进度重建；
                      // 联合 player：暂停期间新歌 duration 解析完成也能刷新。
                      TickerAwareListenableBuilder(
                        listenable: _progressListenable,
                        builder: (context, _) {
                          final position = widget.player.positionNotifier.value;
                          final durationMs =
                              widget.player.duration.inMilliseconds;
                          final positionMs = position.inMilliseconds;
                          final progress =
                              (durationMs > 0 ? (positionMs / durationMs) : 0.0)
                                  .clamp(0.0, 1.0);
                          return BadgeAwareProgressRing(
                            progress: hasSong ? progress : 0.0,
                            color: colorScheme.primary,
                            size: 46,
                          );
                        },
                      ),
                      // 2. 内部黑胶唱片/专辑封面
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: .20),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: ClipOval(
                          child: hasSong
                              ? RepaintBoundary(
                                  child: RotationTransition(
                                    turns: _rotationController,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Artwork(
                                          url: coverUrl,
                                          size: 38,
                                          borderRadius: 38,
                                        ),
                                        // 唱片同心圆边缘纹理
                                        DecoratedBox(
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.white.withValues(
                                                alpha: .25,
                                              ),
                                              width: 0.8,
                                            ),
                                          ),
                                          child: const SizedBox.expand(),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : Container(
                                  color: colorScheme.primaryContainer,
                                  child: Icon(
                                    Icons.music_note_rounded,
                                    size: 20,
                                    color: colorScheme.primary,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _KaDockDestination extends StatelessWidget {
  const _KaDockDestination({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final selectedColor = colorScheme.onSurface;
    final unselectedColor = colorScheme.onSurfaceVariant.withValues(alpha: .85);

    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          splashColor: colorScheme.primary.withValues(alpha: .10),
          highlightColor: colorScheme.primary.withValues(alpha: .05),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      transitionBuilder: (child, anim) =>
                          FadeTransition(opacity: anim, child: child),
                      child: Icon(
                        isSelected ? activeIcon : icon,
                        key: ValueKey<bool>(isSelected),
                        color: isSelected ? selectedColor : unselectedColor,
                        size: 21,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: isSelected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: isSelected ? selectedColor : unselectedColor,
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
