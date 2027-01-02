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

import '../../l10n/generated/app_localizations.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/download_controller.dart';
import '../../controllers/player_controller.dart';
import '../../controllers/theme_controller.dart';
import '../../controllers/local_music_controller.dart';
import '../../services/cache_service.dart';
import '../../services/app_events.dart';
import '../../services/macos_system_service.dart';
import '../../services/music_api.dart';
import '../navigation/content_route.dart';
import '../widgets/desktop_player_bar.dart';
import '../widgets/liquid_glass_ui.dart';
import '../widgets/badge_aware_progress_ring.dart';
import '../widgets/mini_player.dart';
import '../widgets/artwork.dart';
import '../widgets/glass_surface.dart';
import '../widgets/player_queue_view.dart';
import '../widgets/shell_glass_panel.dart';
import '../widgets/shell_top_bar.dart';
import '../widgets/state_selector.dart';
import '../widgets/toast.dart';
import '../adaptive_layout.dart';
import 'downloaded_songs_page.dart';
import 'settings_page.dart';
import 'discover_page_v2.dart';
import 'home_page_v2.dart';
import 'local_songs_page.dart';
import 'playback_history_page.dart';
import 'playlists_hub_page.dart';
import 'player_page.dart';
import 'search_results_view.dart';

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

class _AppShellState extends State<AppShell> with TickerProviderStateMixin {
  // 0=首页, 1=发现（每日推荐+排行榜）, 2=我的（播放列表：最近播放/已下载/本地音乐）
  var _index = 0;
  final _navigatorKey = GlobalKey<NavigatorState>();

  /// 内容区内的路由栈：导航栏（首页/发现/我的）只是这个栈的第 0 层，
  /// 二级页 push 进来只占展示区，导航栏、顶栏、播放条都留在外面。
  /// 顶栏左侧问候行据此换成「← 当前二级页标题」（docs §2.3，方案 A）。
  final ValueNotifier<InnerPageTitle?> _innerRouteTitle =
      ValueNotifier<InnerPageTitle?>(null);
  late final _innerTitleObserver = _InnerRouteTitleObserver(_innerRouteTitle);

  /// 内层栈根页当前选中的导航项：切换导航栏时改它，根页跟着换。
  final ValueNotifier<int> _navIndexNotifier = ValueNotifier<int>(0);

  // 播放页覆盖层与桌面右侧队列抽屉
  final ValueNotifier<({bool visible, bool occluded})> _playerOverlayState =
      ValueNotifier((visible: false, occluded: false));
  bool get _playerVisible => _playerOverlayState.value.visible;
  bool get _shellOccluded => _playerOverlayState.value.occluded;
  bool _waitingForPlayback = false;
  PlayerRoute? _linkedPlayerRoute;
  Route<void>? _settingsRoute;
  bool _desktopQueueVisible = false;

  /// 设置态（2027-01-01 设置页改版）。
  ///
  /// 桌面端不再 push 一整页独立框架，而是**在壳内换内容**：顶栏三块玻璃不动、
  /// 左栏那同一块玻璃里换成九章目录、内容区换成「小节列 + 正文」、播放条照旧。
  /// 这样设置和主界面是同一套骨架、同一块玻璃，不会一进设置就"换了个软件"。
  bool _settingsOpen = false;

  /// 当前停在哪一章。退出设置不重置：下次进来还在这章（和系统设置一致）。
  SettingsSection _settingsSection = SettingsSection.source;

  /// 顶栏搜索框在设置态里的词：只过滤设置小节，不碰歌曲搜索。
  String _settingsQuery = '';

  /// 从搜索结果跳过去时要落到的那一段（跳完就留着，切章时清掉，
  /// 免得用户手滚到别处、回来的路上又被拉回去）。
  String? _settingsFocusPane;

  /// 设置层是否还挂在树上：退出动画跑完才摘掉，否则收回看不全。
  bool _settingsLayerMounted = false;

  /// 设置层进出动效：0 = 收起（缩回右上功能区附近），1 = 铺满内容区。
  late final AnimationController _settingsAnim;

  /// 搜索是内容区的**第五格**，不是一层路由，也不是一个临时替换。
  ///
  /// 状态机（用户 2026-12-29 定稿）：
  /// - 回车提交 → 关键词记账、内容区切到搜索格；搜索条变成「← 词 →」；
  /// - 点左栏导航 → 内容区切到对应格，**词与结果原样留着**（快照在，搜索条不变形）；
  /// - 点搜索条「←」→ 零请求把快照拉起来，回到刚才那个结果界面；
  ///   反过来，已经在结果页时点它 = 离开结果页回到进来前那一格（快照仍留着）；
  /// - 把词删空 → 快照作废、结果视图清空、内容区退回进来前那一格、输入框重新聚焦。
  ///
  /// [searchMode] 的语义因此变成「搜索快照是否存在（词非空）」，
  /// 它同时驱动搜索条形态和顶栏问候行是否让位，但**不**再决定内容区显示什么。
  bool _searchMode = false;
  String _searchQuery = '';

  /// 搜索结果的默认分类：发现页「搜歌手」会把它设成歌手，退出搜索后复位。
  SearchResultType? _searchInitialType;

  /// 每次要求切分类时自增，交给结果页的 didUpdateWidget 消费。
  int _searchTypeTick = 0;

  /// [_searchInitialType] 是否由「搜歌手」这一类入口刚设下的、还没被这次搜索用掉。
  ///
  /// 用它区分「这次回车是在搜歌手入口里搜」和「用户自己点了搜索框重新搜」：
  /// 后者要把分类放回单曲，否则上一次的歌手锁会一直粘着。
  bool _searchTypePending = false;

  /// 搜索页要拿的关键词。挂在 ValueNotifier 上而不是直接传字段：
  /// 内容区在 Nested Navigator 的路由里，父层 setState 不保证穿透到路由内部，
  /// 用 notifier 才能保证「词变了 → 结果视图重搜」这件事一定发生。
  final ValueNotifier<String> _searchQueryNotifier = ValueNotifier<String>('');

  /// 进来搜索之前停在哪一格：离开结果页时回这里，也用它给左栏/底栏算高亮。
  int _lastTabIndex = 0;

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

  void _rebuildCachedPages() {
    final homePage = HomePageV2(
      api: widget.api,
      auth: widget.auth,
      player: widget.player,
      cache: widget.cache,
      theme: widget.theme,
      downloads: widget.downloads,
      localMusic: widget.localMusic,
    );
    // 发现页：8 个模块的目录（榜单 / 歌单与分类），点卡进二级内容页。
    // 原来这里直接挂榜单+歌单双 tab，现在改成模块目录（见 docs/information-architecture.md §2.2）。
    final discoverPage = DiscoverPageV2(
      player: widget.player,
      auth: widget.auth,
      onSearchSinger: _openSingerSearch,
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
      // 「我的」页里已经有页签表达当前在哪一段，页内不再重复一遍大标题。
      titleInTopBar: true,
      // 「我的 → 本地」那一条三段切换已经表达了段位，页内不再叠第二层页签。
      showSegment: false,
      initialSegment: 0,
    );
    // 播放缓存段：同一页的另一种起始段位，供「我的 → 本地 → 播放缓存」用。
    final cachePage = DownloadedSongsPage(
      api: widget.api,
      auth: widget.auth,
      player: widget.player,
      downloads: widget.downloads,
      embedded: true,
      titleInTopBar: true,
      showSegment: false,
      initialSegment: 1,
    );
    final localPage = LocalSongsPage(
      player: widget.player,
      localMusic: widget.localMusic,
      auth: widget.auth,
      embedded: true,
      titleInTopBar: true,
    );
    // 下载不再占左栏一级位（2027-01-02 定）：回到「我的 → 本地音乐 → 已下载」，
    // 主流的做法也都把它当成"我的库"里的一个筛选，而不是一块独立内容。
    // 顺序必须与左栏 tabs 完全一致：
    // 0 首页 / 1 发现 / 2 最近播放 / 3 我的
    // 最近播放已经升成分区一级导航（PRD FR-07.6），「我的」里不再重复挂一份。
    final pages = <Widget>[
      homePage,
      discoverPage,
      historyPage,
      PlaylistsHubPage(
        api: widget.api,
        auth: widget.auth,
        player: widget.player,
        downloads: downloadsPage,
        local: localPage,
        cache: cachePage,
      ),
    ];
    _portraitPages = pages;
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
    _settingsAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    // 把词删空 = 快照作废、搜索条回到空聚焦态（用户 2026-12-29 定的规则）。
    _searchController.addListener(_onSearchTextChanged);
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

  /// 返回上一条内层路由（顶栏「← 标题」的点击行为）。
  void _popInnerRoute() {
    final nav = _navigatorKey.currentState;
    if (nav != null && nav.canPop()) unawaited(nav.maybePop());
  }

  /// 发现页「搜歌手」：拉起顶栏搜索框，并把结果分类锁到歌手。
  void _openSingerSearch() {
    _openSearch(context, type: SearchResultType.artist);
  }

  /// 进入搜索态：不 push 路由，只把内容区换成搜索结果。
  ///
  /// 桌面形态（有顶栏、有导航栏）下，点顶栏搜索框只聚焦、只让光标闪，
  /// 内容区一点不动（PRD FR-04.1）；回车后才由 [submitSearch] 切换到结果页。
  /// 窄屏没有顶栏输入框，仍然沿用旧的「进搜索态 + 自动聚焦」。
  void _openSearch(
    BuildContext context, {
    String initialKeyword = '',
    SearchResultType? type,
  }) {
    if (type != null) {
      _searchInitialType = type;
      _searchTypeTick++;
      _searchTypePending = true;
    }
    _closePlayer();
    final keyword = initialKeyword.trim();
    if (!_desktopSearchEnabled) {
      // 窄屏：直接进搜索格（空词先给历史词/空态），输入条自带 autofocus。
      if (!_onSearchPage) {
        _lastTabIndex = _index.clamp(0, _portraitPages.length - 1);
      }
      if (keyword.isNotEmpty) _searchController.text = keyword;
      setState(() {
        _searchMode = true;
        _searchQuery = keyword;
        _index = _searchPageIndex;
      });
      _searchQueryNotifier.value = keyword;
      _navIndexNotifier.value = _searchPageIndex;
      _searchFocusNode.requestFocus();
      return;
    }
    if (keyword.isEmpty) {
      // 桌面：光聚焦，什么都不切（PRD FR-04.1）。
      // 已经有快照时点搜索框也一样——改完词再回车，结果页不中途抖。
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
    // 换了关键词 = 新的一次搜索：分类回入口指定的那个（搜歌手 → 歌手），
    // 没指定就回「单曲」。同一个词再回车不算，免得把用户手选的 tab 冲掉。
    final newQuery = keyword != _searchQuery;
    if (newQuery) {
      if (!_searchTypePending) _searchInitialType = null;
      _searchTypeTick++;
    }
    _searchTypePending = false;
    _closePlayer();
    // 记下进来前那一格：离开结果页时回这里，左栏高亮也用它。
    if (!_onSearchPage) {
      _lastTabIndex = _index.clamp(0, _portraitPages.length - 1);
    }
    final sameKeyword = _searchMode && keyword == _searchQuery;
    setState(() {
      _searchMode = true;
      _searchQuery = keyword;
      _index = _searchPageIndex;
    });
    _searchQueryNotifier.value = keyword;
    _navIndexNotifier.value = _searchPageIndex;
    // 提交后收起光标：结果页要能直接用空格/方向键，也不用一直挂着输入法。
    _searchFocusNode.unfocus();
    if (sameKeyword) {
      // 同一个关键词又提交一次：让结果视图自己重跑一遍。
      _searchRefresh.value++;
    }
  }

  /// 搜索条左侧「←」的唯一出口。
  ///
  /// 在结果页 = 离开它（快照仍留着，下次零请求回来）；
  /// 在别的页 = 把快照拉起来，直接回到刚才那个结果界面。
  void _onSearchBackTap() {
    if (_onSearchPage) {
      _leaveSearchPage();
    } else {
      _showSearchSnapshot();
    }
  }

  /// 离开结果页但保快照：内容区回到进来前那一格，词与结果都留着。
  void _leaveSearchPage() {
    if (!_onSearchPage) return;
    debugPrint('[Cielora][search] leave-page (snapshot kept)');
    final tab = _lastTabIndex.clamp(0, _portraitPages.length - 1);
    setState(() {
      _index = tab;
      // 退出搜索后把默认分类复位，下一次普通搜索仍从「歌曲」开始。
      _searchInitialType = null;
      _searchTypePending = false;
    });
    _navIndexNotifier.value = tab;
    _searchFocusNode.unfocus();
  }

  /// 零请求拉起快照：词没变，结果视图的 State 一直保活，直接显示原界面。
  void _showSearchSnapshot() {
    if (!_searchMode || _onSearchPage) return;
    debugPrint('[Cielora][search] show-snapshot "$_searchQuery"');
    // 结果页里点进过专辑/歌手的话，先退回结果首屏再切过去。
    final nav = _navigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      nav.popUntil((route) => route.isFirst);
    }
    setState(() => _index = _searchPageIndex);
    _navIndexNotifier.value = _searchPageIndex;
    _searchFocusNode.unfocus();
  }

  /// 销毁快照：词被删空（或显式退出）时用，结果视图跟着清空。
  void _destroySearchSnapshot({bool refocus = false}) {
    if (!_searchMode) return;
    debugPrint('[Cielora][search] snapshot destroyed');
    final tab = _lastTabIndex.clamp(0, _portraitPages.length - 1);
    setState(() {
      _searchMode = false;
      _searchQuery = '';
      _index = tab;
    });
    _searchQueryNotifier.value = '';
    _navIndexNotifier.value = tab;
    if (_searchController.text.isNotEmpty) _searchController.clear();
    _searchFocusNode.unfocus();
    if (refocus && _desktopSearchEnabled) {
      // 删空词 = 用户要重新搜：下一帧把光标放回框里（空框、放大镜、只等输入）。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocusNode.requestFocus();
      });
    }
  }

  /// 输入框里的词被删干净 = 快照一并作废（用户 2026-12-29 定的规则）。
  void _onSearchTextChanged() {
    if (!mounted || !_searchMode || _searchQuery.isEmpty) return;
    if (_searchController.text.trim().isNotEmpty) return;
    _destroySearchSnapshot(refocus: true);
  }

  /// 显式退出搜索（窄屏那条搜索栏的返回键用它：窄屏没有常驻输入框，
  /// 留快照等于留一个再也点不到的结果页）。
  void _exitSearch() => _destroySearchSnapshot();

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

  /// 搜索快照页：常驻在内容区 IndexedStack 的最后一格，靠保活 State 当快照。
  ///
  /// 词用 [_searchQueryNotifier] 直接喂进来，而不是从 build 的字段读，
  /// 因为 IndexedStack 的子页不是每帧重建的（懒建 + 保活），
  /// 字段变了子页收不到，必须走 listenable。
  Widget _buildSearchPage() {
    return ValueListenableBuilder<String>(
      valueListenable: _searchQueryNotifier,
      builder: (context, query, _) => SearchResultsView(
        player: widget.player,
        auth: widget.auth,
        query: query,
        refreshTick: _searchRefresh,
        onSearchKeyword: _submitSearch,
        onRequestSearchFocus: () => _searchFocusNode.requestFocus(),
        initialType: _searchInitialType,
        typeTick: _searchTypeTick,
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
    _settingsAnim.dispose();
    _playerOverlayState.dispose();
    _searchController.removeListener(_onSearchTextChanged);
    _searchController.dispose();
    _searchQueryNotifier.dispose();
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

  /// 四个导航格之后的一格：搜索快照页。
  int get _searchPageIndex => _portraitPages.length;

  /// 当前是不是正停在搜索快照页上。
  bool get _onSearchPage => _searchMode && _index == _searchPageIndex;

  /// 左栏/底栏要显示的高亮格：搜索页不属于任何一格，沿用进来之前那一格，
  /// 免得四格全灭、用户看不出自己在哪。
  int get _railHighlight => _onSearchPage
      ? _lastTabIndex.clamp(0, _portraitPages.length - 1)
      : _index.clamp(0, _portraitPages.length - 1);

  /// 当前显示的页索引：与左栏 tabs、[_portraitPages] 完全同一套顺序。
  int _getPortraitIndex() => _railHighlight;

  void _setPortraitIndex(int index) {
    final tab = index.clamp(0, _portraitPages.length - 1);
    // 左栏顺序与 _portraitPages 一一对应（首页/发现/最近播放/我的）。
    // 搜索快照在这里**不销毁**：词还在，搜索条保持「← 词 →」，
    // 点一下就零请求回到刚才的结果页。
    setState(() {
      _index = tab;
      _lastTabIndex = tab;
    });
    _navIndexNotifier.value = tab;
    _searchFocusNode.unfocus();
    // 在内层栈的二级页上点导航栏 = 回到底层并换页，不留旧二级页。
    final nav = _navigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      nav.popUntil((route) => route.isFirst);
    }
  }

  void _handleEscape() {
    // 设置态先收设置：Esc 在这个壳里永远是「退一层」，不是「关掉一堆东西」。
    if (_settingsOpen) {
      _closeSettings();
      return;
    }
    if (_playerVisible) {
      _closePlayer();
      return;
    }
    if (_desktopQueueVisible) {
      setState(() => _desktopQueueVisible = false);
      return;
    }
    // 结果页上 Esc = 离开结果页但保住快照（和点左栏导航一致），
    // 手滑一下不至于把搜了半天的结果全清掉。
    if (_onSearchPage) {
      _leaveSearchPage();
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
          // 内层 Navigator：内容区自己一个路由栈。
          // 任何页面的 Navigator.of(context).push 都落在这里 → 二级页只占
          // 展示区，导航栏/顶栏/播放条常驻（docs §2.3 方案 A）。
          // 设置页、播放页这类「独立框架」显式走 rootNavigator。
          child: Navigator(
            key: _navigatorKey,
            observers: [_innerTitleObserver],
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => ValueListenableBuilder<int>(
                valueListenable: _navIndexNotifier,
                builder: (context, index, _) => _LazyIndexedStack(
                  // 值域是 0..N（N = 搜索格），不能夹回最后一个 tab，
                  // 否则「点搜索」会被夹到「我的」页。
                  index: index.clamp(0, _searchPageIndex),
                  children: [..._portraitPages, _buildSearchPage()],
                ),
              ),
            ),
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
            child: ClipRRect(
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(16),
              ),
              child: GlassSurface(
                radius: 16,
                solidFill: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFF12151C).withValues(alpha: .88)
                    : Colors.white.withValues(alpha: .88),
                shadow: false,
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: SafeArea(
                    child: Column(
                      children: [
                        // 标题交给 PlayerQueueView 自己的行，这里只留关闭键，
                        // 避免「播放队列」在面板里出现两次。
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              IconButton(
                                tooltip: '关闭队列 (Esc)',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.close_rounded, size: 20),
                                onPressed: () => setState(
                                  () => _desktopQueueVisible = false,
                                ),
                              ),
                            ],
                          ),
                        ),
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
            ),
          ),
        ],
      ],
    );

    Widget mainContent = pageArea;

    // 搜索结果已经常驻在内容区的 IndexedStack 里（保活 = 快照），这里不再替换内容区。
    // 窄屏没有常驻顶栏，搜索时才在内容区顶上临时加一条输入栏。
    if (_searchMode && !useNavRail) {
      pageArea = Column(
        children: [
          _buildSearchBar(context),
          const Divider(height: 1),
          Expanded(child: pageArea),
        ],
      );
    }
    mainContent = pageArea;
    if (useNavRail) {
      // 批 5：顶栏横跨**整窗**（三块玻璃 + 左块放 logo），
      // 左栏、播放条各是一块悬浮玻璃，四周留 8 的缝让 L1 底色透出来。
      // 这样「底色层 → 板块层 → 内容层」才真的叠成 PS 那三层。
      final topBar = ValueListenableBuilder<InnerPageTitle?>(
        valueListenable: _innerRouteTitle,
        builder: (context, innerTitle, _) => ShellTopBar(
          searchController: _searchController,
          searchFocusNode: _searchFocusNode,
          searchMode: _settingsOpen ? false : _searchMode,
          // 设置态里搜索框改搜设置项，而且是边输边筛（不是回车才动）。
          settingsMode: _settingsOpen,
          onSearchSubmitted: _settingsOpen ? (_) {} : _submitSearch,
          onSearchChanged: _settingsOpen ? _onSettingsQueryChanged : null,
          onExitSearch: _settingsOpen ? _onSettingsBackTap : _onSearchBackTap,
          onToggleBrightness: _toggleBrightness,
          onOpenSettings: () {
            _closePlayer();
            _openSettings(context);
          },
          // 设置态内容区顶上已经有章名大标题，顶栏中段不再重复写「设置」。
          innerTitle: _settingsOpen ? null : innerTitle,
          // ‹ = 回上一层：设置态先退出设置，其次内层页，最后退出结果页。
          onNavBack: _settingsOpen
              ? _closeSettings
              : (innerTitle != null
                    ? _popInnerRoute
                    : (_onSearchPage ? _leaveSearchPage : null)),
          // › = 浏览器式前进：结果页快照还在人却退出来了，零请求拉回结果。
          onNavForward: (!_settingsOpen && _searchMode && !_onSearchPage)
              ? _showSearchSnapshot
              : null,
          // 品牌标 → 关于页：左栏底部账号位撤掉后，关于的入口回到 logo 上。
          onOpenAbout: _openAbout,
        ),
      );
      // 设置层：和首页共用同一块内容区玻璃，只是把里面换掉。
      final settingsLayer = SettingsPage(
        api: widget.api,
        auth: widget.auth,
        player: widget.player,
        theme: widget.theme,
        localMusic: widget.localMusic,
        cache: widget.cache,
        downloads: widget.downloads,
        embedded: true,
        externalSection: _settingsSection,
        query: _settingsQuery,
        // 搜索结果点「章名」→ 切到那一章、清掉搜索词、落到命中那一段。
        onHitRequested: (hit) {
          _searchController.clear();
          setState(() {
            _settingsSection = hit.section;
            _settingsQuery = '';
            _settingsFocusPane = hit.pane.id;
          });
        },
        focusPaneId: _settingsFocusPane,
        onSearchCleared: () {
          _searchController.clear();
          setState(() {
            _settingsQuery = '';
            _settingsFocusPane = null;
          });
        },
      );

      // 主内容常驻不销毁（保活 tab 与二级页状态），设置层盖在上面淡入淡出。
      final contentBody = Stack(
        children: [
          Positioned.fill(
            child: TickerMode(
              enabled: !_settingsOpen,
              child: Visibility(
                visible: !_settingsOpen,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                maintainInteractivity: false,
                child: pageArea,
              ),
            ),
          ),
          if (_settingsLayerMounted)
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !_settingsOpen,
                child: AnimatedBuilder(
                  animation: _settingsAnim,
                  builder: (context, child) {
                    final t = Curves.easeOutCubic.transform(
                      _settingsAnim.value,
                    );
                    return Opacity(
                      opacity: t.clamp(0.0, 1.0),
                      child: Transform.translate(
                        offset: Offset(0, (1 - t) * 10),
                        child: Transform.scale(
                          // 缩放原点钉在右上角：设置按钮就在那一带，
                          // 「从功能区那块长出来」比从屏幕正中放大可信。
                          alignment: Alignment.topRight,
                          scale: .965 + .035 * t,
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: settingsLayer,
                ),
              ),
            ),
        ],
      );

      final railAndContent = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_settingsOpen)
            _SettingsChaptersRail(
              current: _settingsSection,
              onTap: (section) {
                if (section == _settingsSection) return;
                // 换章顺手把设置搜索清掉：搜的是「这一章里的哪一段」，
                // 换了章还留着旧词会筛出空结果。
                if (_searchController.text.isNotEmpty) {
                  _searchController.clear();
                }
                setState(() {
                  _settingsSection = section;
                  _settingsQuery = '';
                  _settingsFocusPane = null;
                });
              },
              collapsed: _railCollapsed,
              highlightCurrent: _settingsQuery.trim().isEmpty,
              onCollapsedChanged: (collapsed) {
                if (collapsed == _railCollapsed || !mounted) return;
                setState(() => _railCollapsed = collapsed);
              },
            )
          else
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
          // 内容区也是一块板块玻璃：和左栏同一套 8/12/8/8 悬浮缝，
          // 这样 L1 底色在每一块玻璃四周都能连成一条完整的光场，
          // 而不是被板块边界切断。
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                LayoutSkeleton.shellGlassInset,
                LayoutSkeleton.railGlassTopGap,
                LayoutSkeleton.shellGlassInset,
                LayoutSkeleton.shellGlassInset,
              ),
              child: ShellGlassPanel(
                radius: LayoutSkeleton.railGlassRadius,
                child: contentBody,
              ),
            ),
          ),
        ],
      );
      mainContent = Column(
        children: [
          topBar,
          Expanded(child: railAndContent),
          if (useDesktopBar)
            DesktopPlayerBar(
              player: widget.player,
              auth: widget.auth,
              onOpenPlayer: _openPlayer,
              queueOpen: _desktopQueueVisible,
              onToggleQueue: () =>
                  setState(() => _desktopQueueVisible = !_desktopQueueVisible),
            ),
        ],
      );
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

  /// 设置态里的搜索：边输边滤，不回车、不发请求。
  void _onSettingsQueryChanged(String text) {
    if (!_settingsOpen) return;
    if (text == _settingsQuery) return;
    setState(() {
      _settingsQuery = text;
      // 重新打字就是新的一轮搜索，上一轮跳过去的落点要作废，
      // 否则清空搜索那一刻正文会突然被拉回上一轮的位置。
      _settingsFocusPane = null;
    });
  }

  /// 设置态里搜索框那枚「←」：把这个词清掉，焦点留在框里接着打。
  void _onSettingsBackTap() {
    if (_searchController.text.isEmpty) {
      _closeSettings();
      return;
    }
    _searchController.clear();
    if (_settingsQuery.isNotEmpty) {
      setState(() {
        _settingsQuery = '';
        _settingsFocusPane = null;
      });
    }
    _searchFocusNode.requestFocus();
  }

  /// 顶栏的日夜切换：直接把主题模式翻过来，和首页那颗按钮同一套行为。
  Future<void> _toggleBrightness() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    await widget.theme.setThemeMode(isDark ? ThemeMode.light : ThemeMode.dark);
  }

  /// 点顶栏品牌标 → 设置页、直接落在「关于」分类。
  ///
  /// 不再 push 任何独立页面：设置页本来就是九个分类的独立框架，
  /// 「关于」是其中第九个分类（embedded，见 settings_page.dart），
  /// 这也是 PRD FR-01.11 一直写着的口径。
  void _openAbout() {
    _closePlayer();
    _openSettings(context, section: SettingsSection.about);
  }

  /// 打开设置。
  ///
  /// 桌面形态走**壳内切换**（2027-01-01 改版）：顶栏、左栏、播放条全部留着，
  /// 只换里面的内容 —— 用户要的就是「不裂开」。窄屏没有常驻骨架可复用，
  /// 仍旧 push 整页，那里本来就是全屏的，不存在裂感。
  void _openSettings(BuildContext context, {SettingsSection? section}) {
    if (_settingsOpen) return;
    final desktop =
        AdaptiveLayout.isDesktop &&
        MediaQuery.sizeOf(context).width >= LayoutSkeleton.navRailBreakpoint;
    if (!desktop) {
      _pushSettingsPage(context, section: section);
      return;
    }
    _searchFocusNode.unfocus();
    // 设置态里搜索框是另一个意思（搜设置项），旧歌名留着会误导。
    if (_searchController.text.isNotEmpty) _searchController.clear();
    setState(() {
      _settingsOpen = true;
      _settingsLayerMounted = true;
      _settingsQuery = '';
      _settingsFocusPane = null;
      if (section != null) _settingsSection = section;
    });
    _settingsAnim.forward(from: 0);
  }

  /// 退出设置：先播收回动画，跑完再把层摘掉。
  void _closeSettings() {
    if (!_settingsOpen) return;
    if (_searchController.text.isNotEmpty) _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _settingsOpen = false;
      _settingsQuery = '';
    });
    _settingsAnim.reverse().whenComplete(() {
      if (!mounted) return;
      if (!_settingsOpen) setState(() => _settingsLayerMounted = false);
    });
  }

  /// 窄屏/独立页那条老路：整页 push 到根 Navigator。
  void _pushSettingsPage(BuildContext context, {SettingsSection? section}) {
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
    Navigator.of(context, rootNavigator: true).push(route).whenComplete(() {
      if (identical(_settingsRoute, route)) _settingsRoute = null;
      // 设置里可能增删/启停了音源，回来让顶栏徽标重读一次。
      AppEvents.notifySourceStatusChanged();
    });
  }
}

/// 跟踪内容区内层路由栈，把「当前二级页标题」写给顶栏。
///
/// 栈深 1 = 还在导航栏那一页（首页/发现/我的），告诉顶栏恢复问候行；
/// 栈深 ≥2 = 进了二级页，取**栈顶**的 [RouteSettings.name] 当标题（二级页还能再进三级，
/// 比如 榜单 → 歌单 → 歌手，顶栏要跟着最深那一层走）。
/// 二级页 push 时用 `contentRoute(title: '最近热歌', builder: ...)` 就能让顶栏显示「← 最近热歌」。
class _InnerRouteTitleObserver extends NavigatorObserver {
  _InnerRouteTitleObserver(this._title);

  final ValueNotifier<InnerPageTitle?> _title;
  final List<Route<dynamic>> _stack = <Route<dynamic>>[];

  /// 本 observer 当前跟着的那个内层 Navigator。
  ///
  /// 内层 Navigator 被整棵从树上摘掉再装回来时（进入搜索态会替换内容区），
  /// 旧路由既不会收到 didPop 也不会收到 didRemove，[_stack] 里会永久残留一层
  /// 「幽灵首页」：退出搜索后首页再 push 一次就变成深度 2，顶栏误判成在二级页，
  /// 又因为内层根路由没起名字，标题兜底成「返回」，而且点它 pop 不动任何东西。
  /// 换栈即清零，从根上掐掉这条误判链。
  NavigatorState? _boundNavigator;

  void _bindNavigator() {
    final current = navigator;
    if (current == null || identical(current, _boundNavigator)) return;
    _boundNavigator = current;
    _stack.clear();
  }

  void _sync() {
    // 只数「整页」路由：底部弹层 / 对话框 / 菜单（PopupRoute 系）会临时压在内层栈上，
    // 它们不该把顶栏标题挤成「返回」。所以取最深的 PageRoute 当标题来源。
    Route<dynamic>? top;
    var pageDepth = 0;
    for (final route in _stack) {
      if (route is PageRoute) {
        top = route;
        pageDepth++;
      }
    }
    // 没起名字的二级页也必须有返回入口，标题兜底成「返回」。
    // 但显示返回箭头前先问一句「内层栈真的能 pop 吗」：canPop 是权威事实，
    // 计数只是记账。两者不一致时以 canPop 为准，宁可不显示，也不给一个点不动的按钮。
    final canPop = navigator?.canPop() ?? false;
    final InnerPageTitle? next;
    if (pageDepth > 1 && canPop) {
      final arguments = top?.settings.arguments;
      next = InnerPageTitle(
        top?.settings.name ?? '返回',
        optionalOnWide:
            arguments is Map && arguments['titleOptionalOnWide'] == true,
      );
    } else {
      next = null;
    }
    if (_title.value != next) _title.value = next;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _bindNavigator();
    _stack.add(route);
    _sync();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _bindNavigator();
    _stack.remove(route);
    _sync();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _bindNavigator();
    _stack.remove(route);
    _sync();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _bindNavigator();
    final at = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (at >= 0 && newRoute != null) _stack[at] = newRoute;
    _sync();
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

/// 设置态的左栏：同一块玻璃、同一套行高，里面换成九章目录（"书的目录"）。
///
/// 刻意复用主导航的尺寸（[LayoutSkeleton.sidebarExpandedWidth] / 52 行高 /
/// 折叠开关同位置），所以切进设置时左栏那块玻璃**不会跳一下**——
/// 用户要的"不裂开"就是这个：换的是内容，不是骨架。
class _SettingsChaptersRail extends StatefulWidget {
  const _SettingsChaptersRail({
    required this.current,
    required this.onTap,
    required this.collapsed,
    this.highlightCurrent = true,
    this.onCollapsedChanged,
  });

  final SettingsSection current;
  final ValueChanged<SettingsSection> onTap;
  final bool collapsed;

  /// 是否把当前章点亮。
  ///
  /// 搜索态要点灭：那时候正文是**跨九章的结果流**，不是"这一章"，左栏还
  /// 亮着一项，会让人以为结果只在那一章里。
  final bool highlightCurrent;

  final ValueChanged<bool>? onCollapsedChanged;

  @override
  State<_SettingsChaptersRail> createState() => _SettingsChaptersRailState();
}

class _SettingsChaptersRailState extends State<_SettingsChaptersRail> {
  static const double _itemHeight = 52;

  /// 选中条的位置：和主导航同一套算法（行高 52、上内缩 2）。
  double get _highlightTop =>
      SettingsSection.values.indexOf(widget.current) * _itemHeight + 2;

  @override
  Widget build(BuildContext context) {
    final collapsed = widget.collapsed;
    final width = collapsed
        ? LayoutSkeleton.sidebarCollapsedWidth
        : LayoutSkeleton.sidebarExpandedWidth;

    return AnimatedContainer(
      duration: AppMotion.fast,
      curve: AppMotion.ease,
      width: width,
      color: Colors.transparent,
      // 和主导航**同一套悬浮缝**（8/12/8/8）：左栏这块玻璃在两态下必须是
      // 同一个矩形，否则切设置时玻璃会自己"长胖/往上顶"一点，眼睛立刻察觉。
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          LayoutSkeleton.shellGlassInset,
          LayoutSkeleton.railGlassTopGap,
          LayoutSkeleton.shellGlassInset,
          LayoutSkeleton.shellGlassInset,
        ),
        child: ShellGlassPanel(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              // 不摆任何标题：这一栏要和首页导航**逐项对齐**（首项位置、行高、
              // 选中条的上下内缩全同一套），切设置时左栏那块玻璃里只是"换了字"，
              // 不上下窜。「我在设置里」这件事由顶栏搜索框的「搜索设置项…」说明。
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(horizontal: collapsed ? 4 : 6),
                  child: SizedBox(
                    height: _itemHeight * SettingsSection.values.length,
                    child: Stack(
                      children: [
                        // 选中高亮：直接复用主导航那条玻璃（渐变 + 细边 + 投影），
                        // 位置/尺寸也照抄（top+2、高 -4）——两栏必须是同一条，
                        // 换一套算法就会出现"文字偏下半个字"的错位（实测差 6px）。
                        // 搜索态淡出（不是挪走）：那一瞬正文已经不是"这一章"了。
                        // 注意淡出要包在 Positioned **里面**：Positioned 必须是
                        // Stack 的直接子级，外面再包一层它会退化成非定位子级，
                        // 直接被撑成整列那么大一块（实测踩过）。
                        AnimatedPositioned(
                          duration: AppMotion.normal,
                          curve: AppMotion.ease,
                          top: _highlightTop,
                          left: 0,
                          right: 0,
                          height: _itemHeight - 4,
                          child: IgnorePointer(
                            child: AnimatedOpacity(
                              duration: AppMotion.fast,
                              curve: AppMotion.ease,
                              opacity: widget.highlightCurrent ? 1 : 0,
                              child: const _RailHighlight(),
                            ),
                          ),
                        ),
                        Column(
                          children: [
                            for (final section in SettingsSection.values)
                              _RailItem(
                                label: section.label,
                                icon: section.icon,
                                selectedIcon: section.icon,
                                selected:
                                    widget.highlightCurrent &&
                                    section == widget.current,
                                collapsed: collapsed,
                                onTap: () => widget.onTap(section),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(collapsed ? 4 : 6, 6, 6, 2),
                child: _RailCollapseToggle(
                  collapsed: collapsed,
                  onTap: () {
                    final next = !collapsed;
                    widget.onCollapsedChanged?.call(next);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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

  @override
  Widget build(BuildContext context) {
    final collapsed = _collapsed;
    final t = AppLocalizations.of(context);
    final tabs = <_RailTab>[
      _RailTab(t.navHome, Icons.home_outlined, Icons.home_rounded),
      _RailTab(t.navDiscover, Icons.explore_outlined, Icons.explore_rounded),
      _RailTab(t.navRecent, Icons.history_outlined, Icons.history_rounded),
      _RailTab(
        t.navMine,
        Icons.library_music_outlined,
        Icons.library_music_rounded,
      ),
    ];

    return AnimatedContainer(
      duration: AppMotion.normal,
      curve: AppMotion.ease,
      width: collapsed ? _collapsedWidth : _expandedWidth,
      // 宽度仍是 240/64（内容区宽度按它算），里面那层玻璃左右各留 8 的缝。
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          LayoutSkeleton.shellGlassInset,
          LayoutSkeleton.railGlassTopGap,
          LayoutSkeleton.shellGlassInset,
          LayoutSkeleton.shellGlassInset,
        ),
        child: ShellGlassPanel(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              // 导航从玻璃顶开始：logo 已上收到顶栏左块（方案 c），
              // 这里不再挂品牌区，四个入口就是这块玻璃的全部内容。
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(horizontal: collapsed ? 4 : 6),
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
                padding: EdgeInsets.fromLTRB(collapsed ? 4 : 6, 6, 6, 2),
                child: _RailCollapseToggle(
                  collapsed: collapsed,
                  onTap: _toggleCollapsed,
                ),
              ),
            ],
          ),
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

/// 移动端胶囊底栏：首页 0 / 发现 1 / 最近播放 2 / 我的 3，中间嵌一枚唱片键打开全屏播放页。
/// （历史注释曾写「首页、排行榜、中央唱片、播放列表」，是四格改造前的旧形态，已作废。）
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
                          label: AppLocalizations.of(context).navHome,
                          isSelected: currentIndex == 0,
                          onTap: () => onTap(0),
                        ),
                        _KaDockDestination(
                          icon: Icons.explore_outlined,
                          activeIcon: Icons.explore_rounded,
                          label: AppLocalizations.of(context).navDiscover,
                          isSelected: currentIndex == 1,
                          onTap: () => onTap(1),
                        ),
                        _KaDockDestination(
                          icon: Icons.history_outlined,
                          activeIcon: Icons.history_rounded,
                          label: AppLocalizations.of(context).navRecent,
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
                          icon: Icons.library_music_outlined,
                          activeIcon: Icons.library_music_rounded,
                          label: AppLocalizations.of(context).navMine,
                          isSelected: currentIndex == 4,
                          onTap: () => onTap(4),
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
