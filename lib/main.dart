import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:audio_service/audio_service.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'config/app_config.dart';
import 'dev/frame_probe.dart';
import 'l10n/generated/app_localizations.dart';
import 'services/legacy_data_migration.dart';
import 'models/music_models.dart';
import 'controllers/auth_controller.dart';
import 'controllers/download_controller.dart';
import 'controllers/player_controller.dart';
import 'controllers/local_music_controller.dart';
import 'controllers/theme_controller.dart';
import 'core/api_client.dart';
import 'services/cache_service.dart';
import 'services/app_events.dart';
import 'services/close_behavior.dart';
import 'services/deep_link_service.dart';
import 'services/diagnostics_service.dart';
import 'services/log_service.dart';
import 'services/window_bridge.dart';
import 'sources/source_runtime.dart';
import 'services/local_playback_path.dart';
import 'services/macos_system_service.dart';
import 'ui/design_tokens.dart';
import 'services/search_ui_settings.dart';
import 'services/playback_tap_settings.dart';
import 'services/download_service.dart';
import 'services/music_audio_handler.dart';
import 'services/music_api.dart';
import 'services/widget_sync_service.dart';
import 'ui/adaptive_layout.dart';
import 'ui/app_theme.dart';
import 'ui/onboarding/first_run_gate.dart';
import 'ui/pages/app_shell.dart';
import 'ui/widgets/macos_window_drag_area.dart';
import 'ui/widgets/close_confirm_dialog.dart';
import 'ui/widgets/toast.dart';

/// 主线程卡顿看门狗：每 500ms 打一次点，真卡住时把缺口写进日志。
///
/// Windows 判「未响应」看的是消息循环 5 秒不转；用户只看到白窗，事后完全
/// 无从下手。有了这条日志就能对上「卡了多久、卡在哪一步之后」（按时间戳
/// 和其余日志对齐），不必猜。
void _installMainThreadWatchdog() {
  var last = DateTime.now();
  Timer.periodic(const Duration(milliseconds: 500), (timer) {
    final now = DateTime.now();
    final gap = now.difference(last).inMilliseconds;
    last = now;
    if (gap >= 1200) {
      LogService.instance.record(
        '主线程阻塞 ${gap}ms',
        level: LogLevel.warning,
        tag: 'ui',
      );
    }
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 帧耗时探针：只有 --dart-define=FRAME_PROBE=true 的诊断构建才会写日志。
  startFrameProbe();
  // 包标识改名（io.github.xweier -> io.github.aboyweier0120）后，先把旧目录的
  // shared_preferences / kv_cache 搬一次，再做任何偏好读写。
  await LegacyDataMigration.runIfNeeded();
  // 桌面端统一走 media_kit（libmpv）：just_audio 负责上层的播放状态/队列，
  // 底层解码交给 libmpv。
  //
  // Windows 以前沿用 just_audio_windows 的 WinRT MediaPlayer，但它会在
  // 「音源切换超时 → stop() 释放播放器」这条路上野指针崩溃
  // （WER: c0000005 / Windows.Media.Playback.MediaPlayer_unloaded），
  // 而且换源常常卡死在 Opening 状态 10 秒以上。libmpv 没有这两类问题，
  // 且本项目的架构本来就是「just_audio 主干 + media_kit 桌面后端」。
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux)) {
    JustAudioMediaKit.ensureInitialized(
      windows: Platform.isWindows,
      linux: Platform.isLinux,
    );
  }

  final client = ApiClient();
  final api = MusicApi(client);
  final themeController = ThemeController();

  // 独立启动项并发初始化，缩短首帧前总等待时长：
  // 1) 日志目录与文件初始化；2) 系统音频服务初始化；
  // 3) 车机检测完成后读取主题配置；4) 搜索界面偏好预加载。
  final logInit = LogService.instance.init();
  final audioHandlerFuture = AudioService.init(
    builder: MusicAudioHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'kgka_music_hl.playback',
      androidNotificationChannelName: 'Cielora 播放控制',
      androidStopForegroundOnPause: false,
    ),
  );
  final themeInit = themeController.load();
  final searchUiInit = SearchUiSettings.instance.init();
  // 点行是「单击播」还是「双击播」，首帧前读出来，免得前几行按错的语义响应。
  final tapSettingsInit = PlaybackTapSettings.instance.init();
  // 音源插件在后台加载：不阻塞首帧，但首页搜索前通常已就绪。
  unawaited(
    SourceRuntime.ensure().then<void>(
      (_) {},
      onError: (Object error) => LogService.instance.record(
        '音源插件加载失败：$error',
        level: LogLevel.warning,
        tag: 'sources',
      ),
    ),
  );

  await Future.wait<void>([
    logInit,
    themeInit,
    searchUiInit,
    tapSettingsInit,
  ]);
  final audioHandler = await audioHandlerFuture;

  // 诊断哨兵：启动时判定上次是否异常退出，并每 30 秒写一次心跳，
  // 真卡死时至少能算出「跑到多久断的」。
  unawaited(DiagnosticsService.instance.beginSession());
  if (!kIsWeb) {
    Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(DiagnosticsService.instance.heartbeat());
    });
  }

  _installMainThreadWatchdog();
  runApp(
    KaMusicApp(
      client: client,
      api: api,
      audioHandler: audioHandler,
      themeController: themeController,
    ),
  );
}

class KaMusicApp extends StatefulWidget {
  const KaMusicApp({
    super.key,
    required this.client,
    required this.api,
    required this.audioHandler,
    required this.themeController,
  });

  final ApiClient client;
  final MusicApi api;
  final MusicAudioHandler audioHandler;
  final ThemeController themeController;

  @override
  State<KaMusicApp> createState() => _KaMusicAppState();
}

class _KaMusicAppState extends State<KaMusicApp> with WidgetsBindingObserver {
  late final ApiClient _client;
  late final MusicApi _api;
  late final CacheService _cacheService;
  late final DownloadService _downloadService;
  late final DownloadController _downloads;
  late final AuthController _auth;
  late final PlayerController _player;
  late final ThemeController _theme;
  Color? _cachedThemeSeed;
  bool? _cachedThemeTransparent;
  ThemeData? _cachedLightTheme;
  ThemeData? _cachedDarkTheme;
  late final WidgetSyncService _widgetSync;
  late final LocalMusicController _localMusic;
  late final Future<void> _playbackRestored;

  /// 上次已应用的系统标题栏深浅，避免每帧都打通道。
  bool? _appliedFrameDark;

  /// 缓存的关闭行为，弹窗里「记住选择」后立即更新。
  CloseBehavior? _closeBehavior;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _client = widget.client;
    _api = widget.api;
    _cacheService = CacheService();
    _downloadService = DownloadService();
    _downloads = DownloadController(_downloadService, _api);
    _auth = AuthController(_api, _cacheService);
    _localMusic = LocalMusicController(
      downloads: !kIsWeb && Platform.isMacOS ? _downloads : null,
    );
    _player = PlayerController(_api, widget.audioHandler)
      ..downloadController = kIsWeb ? null : _downloads
      ..cacheService = _cacheService
      ..localMusic = _localMusic
      ..onUnavailableQueueFile = Toast.error;
    _theme = widget.themeController;
    _wireSystemMediaFavorite();
    _auth.restore();
    if (!kIsWeb) _downloads.initialize();
    // 先清理上次的播放别名缓存，再恢复播放：clearCache 会整目录删除别名，
    // 若与恢复播放并发，可能把恢复过程中刚建好的别名删掉导致首次播放失败。
    // 别名只是符号链接/副本，删掉不影响源文件。
    _playbackRestored = LocalPlaybackPath.clearCache().whenComplete(() async {
      if (mounted) await _restorePlaybackState();
    });
    DeepLinkService.initialize(
      player: _player,
      api: _api,
      auth: _auth,
      playbackRestored: _playbackRestored,
      onOpenPlayer: AppEvents.requestOpenPlayer,
      onOpenSearch: (keyword) {
        if (MacosSystemService.isMacOS) {
          unawaited(MacosSystemService.showMainWindow());
        }
        AppEvents.requestSearch(keyword);
      },
    );
    _widgetSync = WidgetSyncService(player: _player, auth: _auth);
    _widgetSync.start();
    // 桌面窗口：接管关闭按钮（弹窗 / 直接退出 / 收进托盘），并让标题栏跟随主题。
    unawaited(_installWindowBridge());
    // macOS 主菜单与状态栏播控挂在根应用生命周期，登出后仍可控制后台播放，
    // 导航指令统一走带登录与恢复守卫的 AppEvents。
    MacosSystemService.setMenuCommandHandler(_handleMacosMenuCommand);
  }

  /// 接上原生窗口通道：关闭拦截 + 托盘菜单回调。
  Future<void> _installWindowBridge() async {
    if (!WindowBridge.isSupported) return;
    await WindowBridge.install();
    _closeBehavior = await CloseBehaviorStore.load();
    WindowBridge.onCloseRequested = _handleCloseRequest;
    WindowBridge.onTrayCommand = (command) {
      switch (command) {
        case 'show':
          unawaited(WindowBridge.showWindow());
        case 'quit':
          unawaited(
            DiagnosticsService.instance.endSession().then(
              (_) => WindowBridge.quitApp(),
            ),
          );
      }
    };
  }

  /// 右上角关闭按钮的统一入口：按设置直接退出、直接收进托盘，或先问一次。
  Future<void> _handleCloseRequest() async {
    if (!WindowBridge.isSupported) return;
    final behavior = _closeBehavior ?? await CloseBehaviorStore.load();
    switch (behavior) {
      case CloseBehavior.quit:
        await DiagnosticsService.instance.endSession();
        await WindowBridge.quitApp();
        return;
      case CloseBehavior.tray:
        await WindowBridge.hideToTray();
        return;
      case CloseBehavior.ask:
        break;
    }

    final context = Toast.navigatorKey.currentContext;
    if (context == null) {
      await WindowBridge.quitApp();
      return;
    }
    final result = await showCloseConfirmDialog(context);
    if (result == null || result.action == CloseAction.cancel) return;
    if (result.remember) {
      final remembered = result.action == CloseAction.quit
          ? CloseBehavior.quit
          : CloseBehavior.tray;
      _closeBehavior = remembered;
      await CloseBehaviorStore.save(remembered);
    }
    if (result.action == CloseAction.quit) {
      await DiagnosticsService.instance.endSession();
      await WindowBridge.quitApp();
    } else {
      await WindowBridge.hideToTray();
    }
  }

  /// 让 Windows 标题栏与边框跟着应用主题走，别用系统强调色画一圈红边。
  void _syncFrameTheme(BuildContext context) {
    if (!WindowBridge.isSupported) return;
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (_appliedFrameDark == dark) return;
    _appliedFrameDark = dark;
    unawaited(WindowBridge.setFrameTheme(dark: dark));
  }

  void _handleMacosMenuCommand(String command) {
    if (!mounted) return;
    switch (command) {
      case 'openPreferences':
        unawaited(MacosSystemService.showMainWindow());
        if (!_auth.isRestoring && _auth.isLoggedIn) {
          AppEvents.requestOpenSettings();
        }
      case 'openSearch':
        unawaited(MacosSystemService.showMainWindow());
        if (!_auth.isRestoring && _auth.isLoggedIn) {
          AppEvents.requestSearch('');
        }
      case 'togglePlay':
        unawaited(_player.togglePlay());
      case 'previous':
        unawaited(_player.previous());
      case 'next':
        unawaited(_player.next());
      case 'volumeUp':
        unawaited(_player.adjustVolume(0.05));
      case 'volumeDown':
        unawaited(_player.adjustVolume(-0.05));
      case 'toggleMute':
        unawaited(_player.toggleMute());
      case 'toggleLyrics':
        unawaited(
          _player.setDesktopLyricsEnabled(!_player.desktopLyricsEnabled),
        );
    }
  }

  /// 把收藏能力接入系统媒体通知（锁屏/状态栏下拉的播放器）。
  ///
  /// audio_service 0.18 的 MediaControl.custom 会在 Android 13+ 的系统
  /// 媒体控制中渲染自定义按钮（占用自定义动作槽位）；点击经插件转发到
  /// [MusicAudioHandler.customAction]，最终执行 [_toggleFavoriteFromControls]。
  void _wireSystemMediaFavorite() {
    widget.audioHandler.attachFavoriteControl(
      isFavorite: _auth.isLiked,
      onToggle: _toggleFavoriteFromControls,
    );
    // 收藏状态、登录态、歌单加载、切歌都会改变按钮图标/可用性。
    _auth.addListener(_refreshSystemMediaControls);
    _player.addListener(_refreshSystemMediaControls);
  }

  /// 收藏状态等外部变化后刷新系统媒体通知。
  void _refreshSystemMediaControls() {
    if (!mounted) return;
    widget.audioHandler.refreshMediaControls();
  }

  /// 系统媒体通知收藏按钮的点击处理：与界面内 FavoriteAction 同一守卫逻辑，
  /// 走酷狗「我喜欢」歌单接口，失败回滚由 AuthController 内部处理。
  Future<void> _toggleFavoriteFromControls(Song song) async {
    if (song.source != SongSource.kugou) {
      Toast.info('该音源暂不支持收藏');
      return;
    }
    if (!_auth.isLoggedIn) {
      Toast.info('请先登录后再收藏');
      return;
    }
    if (_auth.likedPlaylist == null) {
      Toast.info('收藏列表加载中，请稍后重试');
      return;
    }
    try {
      await _auth.toggleLike(song);
    } on PlaylistWriteUnconfirmed catch (error) {
      Toast.info(error.message);
    } catch (_) {
      Toast.error('操作失败，请稍后重试');
    }
  }

  /// 恢复上次的播放队列和进度。
  Future<void> _restorePlaybackState() async {
    // 如果用户在本地状态读取完成前已经主动点歌，恢复流程会取消，
    // 避免已保存的旧队列覆盖用户刚刚选择的歌曲。
    if (!await _player.restoreQueueState()) return;
    final restoredSong = _player.currentSong;
    // 开机自启播放（推荐歌单）开启时，不预加载上次的歌曲：首页的自动播放逻辑
    // 会用每日推荐歌单接管，避免恢复队列与自动播放竞争覆盖同一播放源。
    if (await PlayerController.isAutoPlayOnStartup()) {
      return;
    }
    // “恢复上次播放列表”开启时：恢复上次队列/进度并自动播放（与推荐歌单互斥，
    // 不会走到上述分支）。本地无记录则尝试服务端「继续播放」。
    if (await PlayerController.isResumeLastPlaylistOnStartup()) {
      if (restoredSong != null) {
        if (!identical(_player.currentSong, restoredSong) ||
            !_player.canStartAutomatically) {
          return;
        }
        unawaited(
          _player.prepareRestoredSong(
            autoPlay: true,
            expectedSong: restoredSong,
          ),
        );
        return;
      }
      // 本地恢复期间用户已主动点歌，不再用服务端记录覆盖。
      if (_player.currentSong != null) return;
      // 服务端「继续播放」需要本地凭据先注入 MusicApi，避免冷启动竞态导致未鉴权失败。
      await _auth.localCredentialsRestored;
      if (!mounted || !_auth.isLoggedIn || _player.currentSong != null) return;
      try {
        final latest = await _api.latestListenSongs();
        if (!_player.canStartAutomatically ||
            _player.currentSong != null ||
            latest.songs.isEmpty) {
          return;
        }
        _player.restoreFromServerQueue(latest.songs);
        final serverRestoredSong = _player.currentSong;
        if (serverRestoredSong != null) {
          unawaited(
            _player.prepareRestoredSong(
              autoPlay: true,
              expectedSong: serverRestoredSong,
            ),
          );
        }
      } catch (_) {
        // 服务端恢复失败静默忽略，保持空状态。
      }
      return;
    }
    if (restoredSong != null) {
      if (!identical(_player.currentSong, restoredSong) ||
          _player.playAttemptSerial != 0) {
        return;
      }
      unawaited(_player.prepareRestoredSong(expectedSong: restoredSong));
      return;
    }
    // 读取开关期间用户已主动点歌，不能把这首新歌当成旧记录预加载。
    if (_player.currentSong != null) return;
    // 本地无播放记录时，等本地凭据注入后再尝试用服务端「继续播放」信息恢复。
    await _auth.localCredentialsRestored;
    if (!mounted || !_auth.isLoggedIn || _player.currentSong != null) return;
    try {
      final latest = await _api.latestListenSongs();
      if (!_player.canStartAutomatically ||
          _player.currentSong != null ||
          latest.songs.isEmpty) {
        return;
      }
      _player.restoreFromServerQueue(latest.songs);
      final serverRestoredSong = _player.currentSong;
      if (serverRestoredSong != null) {
        unawaited(
          _player.prepareRestoredSong(expectedSong: serverRestoredSong),
        );
      }
    } catch (_) {
      // 服务端恢复失败静默忽略，保持空状态。
    }
  }

  @override
  void dispose() {
    MacosSystemService.setMenuCommandHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    _auth.removeListener(_refreshSystemMediaControls);
    _player.removeListener(_refreshSystemMediaControls);
    widget.audioHandler.detachFavoriteControl();
    _auth.dispose();
    // 退出前保存播放状态
    _player.persistCurrentStateSync();
    _player.dispose();
    _localMusic.dispose();
    _downloads.dispose();
    _downloadService.dispose();
    _widgetSync.dispose();
    _client.close();
    super.dispose();
  }

  bool? _lastManageStorageGranted;

  Future<void> _refreshAudioAccess() async {
    final audioChanged = await _localMusic.refreshPermission();
    var storageChanged = false;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final granted = await Permission.manageExternalStorage.isGranted;
        if (_lastManageStorageGranted != null &&
            _lastManageStorageGranted != granted) {
          storageChanged = true;
        }
        _lastManageStorageGranted = granted;
      } catch (_) {}
    }
    if ((audioChanged || storageChanged) && mounted) {
      await _downloads.rescanDownloads();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    switch (state) {
      case AppLifecycleState.resumed:
        _player.setAppForeground(true);
        unawaited(_refreshAudioAccess());
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        _player.setAppForeground(false);
    }
  }

  void _ensureThemes() {
    final seed = _theme.seedColor;
    final transparent = _theme.backgroundEnabled;
    if (_cachedLightTheme != null &&
        _cachedDarkTheme != null &&
        _cachedThemeSeed == seed &&
        _cachedThemeTransparent == transparent) {
      return;
    }
    _cachedThemeSeed = seed;
    _cachedThemeTransparent = transparent;
    _cachedLightTheme = AppTheme.light(
      seedColor: seed,
      transparentBackground: transparent,
    );
    _cachedDarkTheme = AppTheme.dark(
      seedColor: seed,
      transparentBackground: transparent,
    );
  }

  @override
  Widget build(BuildContext context) {
    _theme.applyOrientations(AdaptiveLayout.isTablet(context));
    final desktop = AdaptiveLayout.isDesktop;
    return AnimatedBuilder(
      animation: _theme,
      builder: (context, _) {
        _ensureThemes();
        return MaterialApp(
          title: AppConfig.appName,
          debugShowCheckedModeBanner: false,
          navigatorKey: Toast.navigatorKey,
          // 只做中文：英文 arb 现挂在 `lib/l10n/app_en.arb.pending`，不参与生成。
          // 将来真要做英文，把 .pending 改回 .arb 即可，代码不用动。
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          scrollBehavior: desktop ? const _AppScrollBehavior() : null,
          themeMode: _theme.themeMode,
          theme: _cachedLightTheme,
          darkTheme: _cachedDarkTheme,
          builder: (context, child) {
            _syncFrameTheme(context);
            // 全局字体大小（保留系统无障碍缩放）。
            final baseScale = MediaQuery.textScalerOf(context).scale(1.0);
            final textScaler = TextScaler.linear(baseScale * _theme.fontScale);
            final background = _AppBackground(
              themeController: _theme,
              child: _SystemUiOverlay(child: child ?? const SizedBox.shrink()),
            );
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: textScaler),
              child: desktop
                  ? AppShortcutScope(
                      player: _player,
                      navigatorKey: Toast.navigatorKey,
                      onEscape: AppEvents.requestEscape,
                      onOpenSearch: () {
                        if (!_auth.isRestoring && _auth.isLoggedIn) {
                          AppEvents.requestSearch('');
                        }
                      },
                      onOpenSettings: () {
                        if (!_auth.isRestoring && _auth.isLoggedIn) {
                          AppEvents.requestOpenSettings();
                        }
                      },
                      child: MacosWindowFrame(child: background),
                    )
                  : background,
            );
          },
          // 游客优先：不再用登录页挡住整个应用。未登录时直接进 AppShell，
          // 首页展示本地/历史/收藏与音乐源内容，登录入口由用户在需要时主动点开
          // （首页头像位、设置页账号区），播放、搜索、歌单等核心功能不依赖登录。
          // 首次启动先过一道免责声明与三步向导（都可跳过，只出现一次）。
          home: FirstRunGate(
            theme: _theme,
            localMusic: _localMusic,
            child: AppShell(
              api: _api,
              auth: _auth,
              player: _player,
              cache: _cacheService,
              downloads: _downloads,
              theme: _theme,
              localMusic: _localMusic,
              playbackRestored: _playbackRestored,
            ),
          ),
        );
      },
    );
  }
}

/// 全局背景图层。
///
/// 当用户启用了自定义背景图时，在所有页面内容下方显示背景图，
/// 并叠加半透明遮罩（由 [ThemeController.backgroundOpacity] 控制）。
class _AppBackground extends StatefulWidget {
  const _AppBackground({required this.themeController, required this.child});

  final ThemeController themeController;
  final Widget child;

  @override
  State<_AppBackground> createState() => _AppBackgroundState();
}

class _AppBackgroundState extends State<_AppBackground> {
  ImageProvider? _imageProvider;
  String? _cachedPath;
  int? _cachedDecodeWidth;

  @override
  void initState() {
    super.initState();
    widget.themeController.addListener(_onThemeChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateProvider();
    _precacheBackground();
  }

  @override
  void didUpdateWidget(covariant _AppBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.themeController != widget.themeController) {
      oldWidget.themeController.removeListener(_onThemeChanged);
      widget.themeController.addListener(_onThemeChanged);
      _updateProvider();
      _precacheBackground();
    }
  }

  @override
  void dispose() {
    widget.themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    _updateProvider();
    _precacheBackground();
    setState(() {});
  }

  int _targetDecodeWidth() {
    final size = MediaQuery.maybeSizeOf(context);
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context);
    if (size == null || dpr == null) return 1440;
    final longestPx = (size.longestSide * dpr).round();
    // 量化到固定宽度档位，避免桌面窗口拖拽缩放或移动端键盘弹出时逐像素重读与冲刷 ImageCache。
    if (longestPx <= 720) return 720;
    if (longestPx <= 1080) return 1080;
    if (longestPx <= 1440) return 1440;
    return 1920;
  }

  void _updateProvider() {
    final path = widget.themeController.backgroundImagePath;
    if (path == null) {
      _cachedPath = null;
      _cachedDecodeWidth = null;
      _imageProvider = null;
      return;
    }
    final decodeWidth = _targetDecodeWidth();
    if (path != _cachedPath || decodeWidth != _cachedDecodeWidth) {
      _cachedPath = path;
      _cachedDecodeWidth = decodeWidth;
      _imageProvider = ResizeImage.resizeIfNeeded(
        decodeWidth,
        null,
        FileImage(File(path)),
      );
    }
  }

  void _precacheBackground() {
    if (_imageProvider != null && mounted) {
      precacheImage(_imageProvider!, context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.themeController.backgroundEnabled;
    final path = widget.themeController.backgroundImagePath;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // 观感规范 v1 §2：页底是 135° 极淡渐变（浅 6% / 深 8%），不是纯白/纯黑平色。
    // 玻璃要「有光可折」——底太平，卡片和背景就会糊成一块。
    final canvas = DecoratedBox(
      key: const ValueKey('app-canvas-gradient'),
      decoration: BoxDecoration(
        gradient: isDark ? AppGradient.canvasDark : AppGradient.canvasLight,
      ),
      child: const SizedBox.expand(),
    );

    if (!enabled || path == null || _imageProvider == null) {
      return Stack(
        children: [
          Positioned.fill(child: canvas),
          widget.child,
        ],
      );
    }

    final overlayColor = isDark ? const Color(0xFF06070A) : Colors.white;
    final opacity = widget.themeController.backgroundOpacity;

    return Stack(
      children: [
        Positioned.fill(child: canvas),
        // 背景图层（复用同一个 FileImage provider，避免重复解码）
        Positioned.fill(
          child: Image(
            image: _imageProvider!,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
        // 半透明遮罩（opacity 越大遮罩越透明，背景图越明显）
        Positioned.fill(
          child: ColoredBox(
            color: overlayColor.withValues(alpha: 1.0 - opacity),
          ),
        ),
        // 页面内容
        widget.child,
      ],
    );
  }
}

class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
  };
}

class _SystemUiOverlay extends StatelessWidget {
  const _SystemUiOverlay({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: colorScheme.surface,
      systemNavigationBarIconBrightness: isDark
          ? Brightness.light
          : Brightness.dark,
      systemStatusBarContrastEnforced: false,
      systemNavigationBarContrastEnforced: false,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: child,
    );
  }
}
