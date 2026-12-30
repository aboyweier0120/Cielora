import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:permission_handler/permission_handler.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../services/platform_file_dialog.dart';
import '../../services/window_bridge.dart';
import '../layout/skeleton.dart';
import '../widgets/liquid_glass_ui.dart';
import '../design_tokens.dart';
import '../settings_section.dart';
import '../widgets/status_bar_overlay.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/download_controller.dart';
import '../../controllers/player_controller.dart';
import '../../controllers/theme_controller.dart';
import '../../controllers/local_music_controller.dart';
import '../../services/cache_service.dart';
import '../../services/close_behavior.dart';
import '../../services/music_api.dart';
import '../../services/playback_tap_settings.dart';
import '../adaptive_layout.dart';
import '../widgets/desktop_player_bar.dart';
import '../widgets/mini_player.dart';
import '../widgets/settings_tiles.dart';
import '../widgets/sync_settings_block.dart';
import '../widgets/window_controls.dart';
import '../widgets/audio_effects_sheet.dart';
import '../widgets/audio_quality_sheet.dart';
import '../widgets/choice_dialog.dart';
import '../widgets/toast.dart';
import 'about_page.dart';
import 'appearance_settings_page.dart';
import 'personalization_settings_page.dart';
import 'sources_page.dart';
import 'audio_interruption_settings_page.dart';
import 'desktop_lyrics_settings_page.dart';
import 'diagnostics_block.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.api,
    required this.auth,
    required this.player,
    required this.theme,
    this.localMusic,
    this.cache,
    this.downloads,
    this.initialSection,
  });

  final MusicApi api;
  final AuthController auth;
  final PlayerController player;
  final ThemeController theme;
  final LocalMusicController? localMusic;
  final CacheService? cache;
  final DownloadController? downloads;

  /// 打开设置时直接落在某个分类上。
  ///
  /// 外壳里点品牌标、点音源徽标都走这里进对应分类，
  /// 不再 push 独立页面（PRD FR-01.11）。
  final SettingsSection? initialSection;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  MusicApi get api => widget.api;
  AuthController get auth => widget.auth;
  PlayerController get player => widget.player;
  ThemeController get theme => widget.theme;
  LocalMusicController? get localMusic => widget.localMusic;
  CacheService? get cache => widget.cache;
  DownloadController? get downloads => widget.downloads;

  /// 八个一级分类。文案走 AppLocalizations，所以在 didChangeDependencies 里
  /// 按当前语言重建，避免语言切换后左侧分类名还是旧语言。
  List<({SettingsSection id, String label, IconData icon})> _sections = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final t = AppLocalizations.of(context);
    _sections = <({SettingsSection id, String label, IconData icon})>[
      (id: SettingsSection.source, label: t.settingsSource, icon: Icons.hub_rounded),
      (
        id: SettingsSection.play,
        label: t.settingsPlay,
        icon: Icons.play_circle_outline_rounded,
      ),
      (id: SettingsSection.lyric, label: t.settingsLyric, icon: Icons.lyrics_outlined),
      (
        id: SettingsSection.appearance,
        label: t.settingsAppearance,
        icon: Icons.palette_outlined,
      ),
      (id: SettingsSection.local, label: t.settingsDownload, icon: Icons.download_outlined),
      (id: SettingsSection.storage, label: t.settingsStorage, icon: Icons.storage_outlined),
      (
        id: SettingsSection.sync,
        label: t.settingsSync,
        icon: Icons.sync_rounded,
      ),
      (
        id: SettingsSection.diagnostics,
        label: t.settingsDiagnostics,
        icon: Icons.troubleshoot_rounded,
      ),
      (id: SettingsSection.about, label: t.settingsAbout, icon: Icons.info_outline_rounded),
    ];
  }

  SettingsSection _section = SettingsSection.source;

  /// 窄屏下是否已经进入某个一级菜单的内容页。
  bool _compactOpen = false;

  /// 关闭窗口时的行为，null 表示还在读偏好。
  CloseBehavior? _closeBehavior;

  @override
  void initState() {
    super.initState();
    final requested = widget.initialSection;
    if (requested != null) _section = requested;
    unawaited(
      CloseBehaviorStore.load().then((value) {
        if (mounted) setState(() => _closeBehavior = value);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final showDetail = wide || _compactOpen;
    final current = _sections.firstWhere((item) => item.id == _section);

    final content = AnimatedBuilder(
      animation: Listenable.merge([
        auth,
        auth.vipClaim,
        player,
        ?localMusic,
        ?downloads,
        theme,
      ]),
      builder: (context, _) {
        return AdaptiveContentPadding(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(0, 6, 0, 40),
                children: [..._sectionChildren(context)],
              ),
            ),
          ),
        );
      },
    );

    // 设置是完全让位主框架的独立页：宽屏下左栏导航和顶栏都不在了，
    // 必须给一个明确的返回，否则用户只剩关窗一条路。
    final canPop = Navigator.of(context).canPop();
    final backAction = _compactOpen && !wide
        ? () => setState(() => _compactOpen = false)
        : (canPop ? () => Navigator.of(context).maybePop() : null);

    return StatusBarOverlay(
      brightness: colorScheme.brightness,
      child: LiquidGlassBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: PreferredSize(
            preferredSize: const Size.fromHeight(LayoutSkeleton.topBarHeight),
            child: _SettingsHeader(
              title: wide || !showDetail ? '设置' : current.label,
              onBack: backAction,
            ),
          ),
          body: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: 180, child: _buildSectionRail(context)),
                    Container(
                      width: 1,
                      color: colorScheme.onSurface.withValues(alpha: 0.06),
                    ),
                    Expanded(child: content),
                  ],
                )
              : (_compactOpen ? content : _buildSectionRail(context)),
          // 设置是独立框架：导航栏、顶栏、问候行全部让位，只留播放条，
          // 所以在设置里也能切歌、看进度，返回即回主框架。
          bottomNavigationBar: AdaptiveLayout.isDesktop
              ? DesktopPlayerBar(
                  player: player,
                  auth: auth,
                  onOpenPlayer: _openPlayerPage,
                  onToggleQueue: () {},
                )
              : null,
        ),
      ),
    );
  }

  /// 设置页里点封面/歌名：和主框架一样打开播放页，返回仍回到设置。
  void _openPlayerPage() {
    final navigator = Navigator.of(context, rootNavigator: true);
    navigator.push(PlayerRoute(player, auth));
  }

  /// 设置页自己的左侧一级菜单：一行一个菜单名，不挂副标题。
  Widget _buildSectionRail(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 24),
      children: [
        for (final item in _sections)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: _SettingsRailItem(
              label: item.label,
              icon: item.icon,
              selected: item.id == _section,
              onTap: () => setState(() {
                _section = item.id;
                _compactOpen = true;
              }),
            ),
          ),
      ],
    );
  }

  List<Widget> _sectionChildren(BuildContext context) {
    switch (_section) {
      case SettingsSection.source:
        return _sourceSectionChildren(context);
      case SettingsSection.play:
        return _playSectionChildren(context);
      case SettingsSection.lyric:
        return _lyricSectionChildren(context);
      case SettingsSection.appearance:
        return _appearanceSectionChildren(context);
      case SettingsSection.local:
        return _localSectionChildren(context);
      case SettingsSection.storage:
        return _storageSectionChildren(context);
      case SettingsSection.sync:
        return const [SyncSettingsBlock()];
      case SettingsSection.diagnostics:
        return _diagnosticsSectionChildren(context);
      case SettingsSection.about:
        return _aboutSectionChildren(context);
    }
  }

  // ---------------------------------------------------------------- 音源

  List<Widget> _sourceSectionChildren(BuildContext context) {
    // 音源是本页唯一有实质操作的板块，直接内嵌在右栏，不再往第三层跳。
    return const [SourcesPage(embedded: true)];
  }

  // ---------------------------------------------------------------- 播放

  List<Widget> _playSectionChildren(BuildContext context) {
    return [
      SettingsCard(
        children: [
          // 桌面端默认双击播放（防误触），这一行是把它改回单击播放的开关。
          ListenableBuilder(
            listenable: PlaybackTapSettings.instance.singleTapPlay,
            builder: (context, _) {
              final settings = PlaybackTapSettings.instance;
              final single = settings.singleTapPlay.value;
              return SettingsSwitchTile(
                icon: Icons.touch_app_rounded,
                title: '单击播放',
                subtitle: defaultTargetPlatform == TargetPlatform.android ||
                        defaultTargetPlatform == TargetPlatform.iOS
                    ? '移动端始终单击播放；这一项只影响桌面端'
                    : (single
                          ? '单击即播放；关掉后改为双击播放，单击只选中这一行'
                          : '当前为双击播放，单击只选中这一行；打开后点一下就播'),
                value: single,
                onChanged: (value) async {
                  await settings.setSingleTapPlay(value);
                  if (context.mounted) {
                    Toast.success(value ? '已改为单击播放' : '已改为双击播放');
                  }
                },
              );
            },
          ),
          const SettingsDivider(),
          SettingsTile(
            icon: Icons.high_quality_rounded,
            title: '音质',
            subtitle: player.audioQuality.label,
            onTap: () => _selectDefaultAudioQuality(context),
          ),
          const SettingsDivider(),
          SettingsSwitchTile(
            icon: Icons.auto_awesome_rounded,
            title: '智能音质',
            subtitle: '所选音质不可用时尝试较低档位',
            value: player.smartQualityEnabled,
            onChanged: player.setSmartQualityEnabled,
          ),
          if (player.isAudioSessionControlsSupported) ...[
            const SettingsDivider(),
            SettingsSwitchTile(
              icon: Icons.network_check_rounded,
              title: '移动网络节省流量',
              subtitle: '使用移动网络时，在线音质最高 320K',
              value: player.adaptiveQualityEnabled,
              onChanged: player.setAdaptiveQualityEnabled,
            ),
            const SettingsDivider(),
            SettingsSwitchTile(
              icon: Icons.bluetooth_rounded,
              title: '限制蓝牙音质',
              subtitle: '使用蓝牙输出时，在线音质最高 320K',
              value: !player.allowLosslessOnBluetooth,
              onChanged: (limit) => player.setAllowLosslessOnBluetooth(!limit),
            ),
          ],
          const SettingsDivider(),
          SettingsTile(
            icon: Icons.power_settings_new_rounded,
            title: '启动时',
            subtitle: _startupBehaviorLabel(player),
            onTap: () => _selectStartupBehavior(context),
          ),
          if (player.isAudioSessionControlsSupported) ...[
            const SettingsDivider(),
            SettingsSwitchTile(
              icon: Icons.bluetooth_audio_rounded,
              title: '连接新音频设备自动播放',
              subtitle: '连接蓝牙或耳机时自动恢复播放',
              value: player.autoPlayOnDeviceConnected,
              onChanged: player.setAutoPlayOnDeviceConnected,
            ),
          ],
          if (player.isBluetoothLyricsSupported) ...[
            const SettingsDivider(),
            SettingsSwitchTile(
              icon: Icons.directions_car_rounded,
              title: '车载蓝牙歌词',
              subtitle: '通过蓝牙媒体标题同步实时歌词，也支持车载歌词 App',
              value: player.bluetoothLyricsEnabled,
              onChanged: player.setBluetoothLyricsEnabled,
            ),
            if (player.bluetoothLyricsEnabled) ...[
              const SettingsDivider(),
              SettingsSwitchTile(
                icon: Icons.watch_rounded,
                title: '蓝牙标题显示歌词',
                subtitle: '普通车机、手环需开启；关闭后媒体标题显示歌名',
                value: player.bluetoothLyricsTitleSyncEnabled,
                onChanged: player.setBluetoothLyricsTitleSyncEnabled,
              ),
            ],
          ],
          if (player.isAudioEffectsSupported) ...[
            const SettingsDivider(),
            SettingsTile(
              icon: Icons.graphic_eq_rounded,
              title: '音效',
              subtitle: player.audioEffectsLabel,
              onTap: () =>
                  showAudioEffectsSheet(context: context, player: player),
            ),
            const SettingsDivider(),
            SettingsSwitchTile(
              icon: Icons.volume_up_rounded,
              title: '音量均衡',
              subtitle: '降低各首歌曲音量差异，自动控制音量',
              value: player.volumeNormalizationEnabled,
              onChanged: (value) async {
                final ok = await player.setVolumeNormalizationEnabled(value);
                if (!ok && value && context.mounted) {
                  Toast.info('当前设备或系统版本暂不支持音量均衡');
                }
              },
            ),
          ],
          if (player.isKeepScreenOnSupported) ...[
            const SettingsDivider(),
            SettingsSwitchTile(
              icon: Icons.stay_current_portrait_rounded,
              title: defaultTargetPlatform == TargetPlatform.macOS
                  ? '播放页面阻止屏幕休眠'
                  : '播放页面保持屏幕常亮',
              subtitle: defaultTargetPlatform == TargetPlatform.macOS
                  ? '开启后打开全屏播放页时阻止显示器自动休眠'
                  : '开启后全屏播放页保持常亮，关闭后跟随系统自动休眠',
              value: player.keepScreenOnEnabled,
              onChanged: player.setKeepScreenOnEnabled,
            ),
          ],
        ],
      ),
      if (player.isAudioSessionControlsSupported) ...[
        const SizedBox(height: 22),
        // 打断机制直接铺在同一栏里，不再跳第三层页面。
        AudioInterruptionSettingsPage(player: player, embedded: true),
      ],
      const SizedBox(height: 22),
      SettingsCard(
        children: [
          SettingsTile(
            icon: Icons.crop_square_rounded,
            title: '关闭窗口时',
            subtitle: _closeBehavior == null
                ? '读取中…'
                : CloseBehaviorStore.labelOf(_closeBehavior!),
            onTap: _selectCloseBehavior,
          ),
        ],
      ),
    ];
  }

  // ---------------------------------------------------------------- 歌词

  List<Widget> _lyricSectionChildren(BuildContext context) {
    return [
      SettingsCard(
        children: [
          if (player.isDesktopLyricsSupported) ...[
            SettingsSwitchTile(
              icon: Icons.lyrics_rounded,
              title: defaultTargetPlatform == TargetPlatform.macOS
                  ? '状态栏歌词'
                  : '桌面歌词',
              subtitle: defaultTargetPlatform == TargetPlatform.macOS
                  ? '在系统顶部菜单栏实时显示当前歌词与快捷播控'
                  : '在其他应用上方显示歌词悬浮窗',
              value: player.desktopLyricsEnabled,
              onChanged: (value) async {
                await player.setDesktopLyricsEnabled(value);
                if (!value || !context.mounted) return;
                if (!player.desktopLyricsEnabled) {
                  Toast.error('需要悬浮窗权限才能使用桌面歌词');
                  return;
                }
                // 仅在用户主动开启悬浮歌词后申请解锁通知。拒绝也可从设置解锁。
                if (defaultTargetPlatform == TargetPlatform.android) {
                  try {
                    await Permission.notification.request();
                  } on PlatformException catch (error) {
                    debugPrint('桌面歌词通知授权未完成: ${error.code}');
                  }
                }
              },
            ),
            const SettingsDivider(),
          ],
          SettingsTile(
            icon: Icons.timer_outlined,
            title: '歌词延迟',
            subtitle: _lyricOffsetLabel(player.lyricOffsetMs),
            onTap: () => _selectLyricOffset(context, player),
          ),
        ],
      ),
      if (player.desktopLyricsEnabled &&
          player.isDesktopLyricsStyleSupported) ...[
        const SizedBox(height: 22),
        // 桌面歌词的透明度、颜色、锁定位置直接铺在右栏，不再跳页。
        DesktopLyricsSettingsPage(player: player, embedded: true),
      ],
    ];
  }

  // ---------------------------------------------------------------- 外观

  List<Widget> _appearanceSectionChildren(BuildContext context) {
    // 外观内容整块内嵌：主题、字体、屏幕布局、视觉特效都在这一栏里调完。
    return [
      AppearanceSettingsPage(theme: theme, player: player, embedded: true),
      const SizedBox(height: 22),
      // 配色方案、全局背景图也铺在这一栏，不再跳「个性化」页。
      PersonalizationSettingsPage(
        themeController: theme,
        embedded: true,
        showThemeMode: false,
      ),
    ];
  }

  // ---------------------------------------------------------------- 本地与下载

  List<Widget> _localSectionChildren(BuildContext context) {
    final dl = downloads;
    if (kIsWeb || dl == null) {
      return [
        const SettingsCard(
          children: [
            SettingsTile(
              icon: Icons.download_outlined,
              title: '下载',
              subtitle: '当前环境不支持下载设置',
              onTap: null,
            ),
          ],
        ),
      ];
    }
    // 本地音乐已经在主界面「本地音乐」页里，设置里不再重复铺一遍，只留下载相关。
    return [_DownloadsSettingsBlock(downloads: dl)];
  }

  // ---------------------------------------------------------------- 存储

  List<Widget> _storageSectionChildren(BuildContext context) {
    if (kIsWeb) {
      return [
        SettingsCard(
          children: [
            const SettingsTile(
              icon: Icons.cloud_off_rounded,
              title: 'Web 预览版没有本地缓存',
              subtitle: '缓存、日志与诊断都在桌面端可用',
              onTap: null,
            ),
          ],
        ),
      ];
    }
    // 缓存占用与清理直接铺在右栏，不再弹「缓存管理」。
    return [_CacheSettingsBlock(cache: cache, downloads: downloads)];
  }

  // ---------------------------------------------------------------- 诊断

  List<Widget> _diagnosticsSectionChildren(BuildContext context) {
    return const [DiagnosticsBlock()];
  }

  // ---------------------------------------------------------------- 关于

  List<Widget> _aboutSectionChildren(BuildContext context) {
    // 顶部那张「关于 Cielora / 开源许可」双行卡与下面的品牌卡内容重复，删掉。
    return [SizedBox(height: 660, child: AboutPage(api: api, embedded: true))];
  }

  String _startupBehaviorLabel(PlayerController player) {
    if (player.resumeLastPlaylistOnStartupEnabled) return '恢复上次播放列表';
    if (player.autoPlayOnStartupEnabled) return '播放推荐歌单';
    return '不自动播放';
  }

  /// 启动行为三选一：不自动播放 / 恢复上次播放列表 / 播放推荐歌单。
  Future<void> _selectStartupBehavior(BuildContext context) async {
    final current = player.resumeLastPlaylistOnStartupEnabled
        ? 1
        : player.autoPlayOnStartupEnabled
        ? 2
        : 0;
    final selected = await showChoiceDialog<int>(
      context: context,
      title: '启动时',
      options: const [
        ChoiceOption(value: 0, label: '不自动播放', subtitle: '打开应用后停留在首页，由你手动选择播放'),
        ChoiceOption(value: 1, label: '恢复上次播放列表', subtitle: '自动加载并播放上一次播放的列表'),
        ChoiceOption(value: 2, label: '播放推荐歌单', subtitle: '自动加载并播放推荐歌单'),
      ],
      current: current,
    );
    if (selected == null) return;
    if (selected == 0) {
      await player.setAutoPlayOnStartupEnabled(false);
      await player.setResumeLastPlaylistOnStartupEnabled(false);
    } else if (selected == 1) {
      await player.setResumeLastPlaylistOnStartupEnabled(true);
    } else {
      await player.setAutoPlayOnStartupEnabled(true);
    }
  }

  /// 关闭窗口行为三选一：每次询问 / 直接退出 / 最小化到托盘。
  ///
  /// 托盘只对桌面端有意义，移动端只保留「每次询问」与「直接退出」。
  Future<void> _selectCloseBehavior() async {
    final options = CloseBehavior.values
        .where(
          (item) =>
              item != CloseBehavior.tray ||
              defaultTargetPlatform == TargetPlatform.windows ||
              defaultTargetPlatform == TargetPlatform.linux,
        )
        .toList();
    final current = _closeBehavior ?? CloseBehavior.ask;
    final selected = await showChoiceDialog<CloseBehavior>(
      context: context,
      title: '关闭窗口时',
      options: [
        for (final item in options)
          ChoiceOption(
            value: item,
            label: CloseBehaviorStore.labelOf(item),
            subtitle: CloseBehaviorStore.hintOf(item),
          ),
      ],
      current: current,
    );
    if (selected == null) return;
    setState(() => _closeBehavior = selected);
    await CloseBehaviorStore.save(selected);
  }

  Future<void> _selectDefaultAudioQuality(BuildContext context) async {
    final quality = await showAudioQualitySheet(
      context: context,
      selected: player.audioQuality,
      title: '默认音质',
      subtitle: '新播放的歌曲会使用这个音质',
    );
    if (quality == null) return;
    await player.setAudioQuality(quality);
  }

  String _lyricOffsetLabel(int offsetMs) {
    if (offsetMs == 0) return '不偏移';
    final sign = offsetMs > 0 ? '延后' : '提前';
    final seconds = (offsetMs.abs() / 1000).toStringAsFixed(1);
    return '$sign ${seconds}s（${offsetMs > 0 ? '+' : ''}$offsetMs ms）';
  }

  /// 歌词延迟补偿：蓝牙/车机等链路有固定延迟时手动微调（issue #205）。
  Future<void> _selectLyricOffset(
    BuildContext context,
    PlayerController player,
  ) async {
    var value = player.lyricOffsetMs;
    await showAdaptiveChoice<void>(
      context: context,
      title: '歌词延迟',
      description: '歌词比声音慢时向左调（提前），比声音快时向右调（延后）。',
      builder: (panelContext, close) {
        return StatefulBuilder(
          builder: (context, setPanelState) {
            final textTheme = Theme.of(context).textTheme;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Text(
                    _lyricOffsetLabel(value),
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Slider(
                  value: value.toDouble().clamp(-2000, 2000),
                  min: -2000,
                  max: 2000,
                  divisions: 40,
                  label: '${value}ms',
                  onChanged: (v) => setPanelState(() => value = v.round()),
                ),
                Row(
                  children: [
                    TextButton(
                      onPressed: () => setPanelState(() => value = 0),
                      child: const Text('重置'),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: () {
                        player.setLyricOffsetMs(value);
                        close();
                      },
                      child: const Text('保存'),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// 「本地与下载」里的下载设置块：直接铺在右栏，不再弹 BottomSheet。
class _DownloadsSettingsBlock extends StatefulWidget {
  const _DownloadsSettingsBlock({required this.downloads});

  final DownloadController downloads;

  @override
  State<_DownloadsSettingsBlock> createState() =>
      _DownloadsSettingsBlockState();
}

class _DownloadsSettingsBlockState extends State<_DownloadsSettingsBlock> {
  int? _downloadSize;
  String? _downloadDirPath;
  String? _customDownloadDir;

  /// 首次/每次开启前的免责确认行（页内联，不用 AlertDialog —— Windows 上
  /// AlertDialog 框内按钮点不动，2026-12-29 实机复现）。
  bool _consentVisible = false;

  DownloadController get downloads => widget.downloads;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    int? size;
    String? dir;
    String? custom;
    try {
      size = await downloads.getDownloadDirSize();
    } catch (_) {}
    try {
      dir = await downloads.getDownloadDirPath();
      custom = await downloads.getCustomDownloadDir();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _downloadSize = size;
      _downloadDirPath = dir;
      _customDownloadDir = custom;
    });
  }

  Future<void> _changeDownloadDir(String? path) async {
    try {
      await downloads.setCustomDownloadDir(path);
      await _load();
      if (!mounted) return;
      if (downloads.partialScan) {
        Toast.info('目录已保存，部分文件无法读取');
      } else {
        Toast.success(path == null ? '已恢复默认下载目录' : '已更改下载目录');
      }
    } catch (_) {
      if (mounted) Toast.error('未能保存下载目录');
    }
  }

  Future<void> _pickDownloadDir() async {
    final selected = await PlatformFileDialog.pickDirectory(
      dialogTitle: '选择下载目录',
    );
    if (selected != null && selected.isNotEmpty) {
      await _changeDownloadDir(selected);
    }
  }

  /// 文件名顺序二选一，用同层弹层完成，不跳页面。
  Future<void> _selectFileNameOrder() async {
    final selected = await showChoiceDialog<bool>(
      context: context,
      title: '下载文件名格式',
      options: const [
        ChoiceOption(
          value: false,
          label: '歌手 - 歌曲名',
          subtitle: '周杰伦-晴天[高品]-KG_HASH.mp3',
        ),
        ChoiceOption(
          value: true,
          label: '歌曲名 - 歌手',
          subtitle: '晴天-周杰伦[高品]-KG_HASH.mp3',
        ),
      ],
      current: downloads.downloadTitleFirst,
    );
    if (selected == null) return;
    await downloads.setDownloadTitleFirst(selected);
    if (mounted) setState(() {});
  }

  Future<void> _onToggleDownloadEnabled(bool enabled) async {
    if (!enabled) {
      await downloads.setDownloadEnabled(false);
      if (!mounted) return;
      setState(() => _consentVisible = false);
      Toast.info('已关闭下载，全站下载入口已收起');
      return;
    }
    // 开启必须过一次免责确认：二次确认放在页内联行，不用弹窗。
    setState(() => _consentVisible = true);
  }

  Future<void> _confirmDownloadConsent() async {
    await downloads.setDownloadEnabled(true);
    if (!mounted) return;
    setState(() => _consentVisible = false);
    Toast.success('已开启下载');
  }

  Widget _buildConsentRow(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SettingsIcon(icon: Icons.gavel_rounded, color: scheme.error),
              const SizedBox(width: 12),
              Text(
                '开启下载前请确认',
                style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Cielora 不提供任何音乐内容，也不托管任何文件。下载功能只是把你已导入的音源插件给出的播放地址，'
            '保存到本机供你自己离线收听。\n'
            '请确认你下载的内容你拥有合法授权，或属于可自由下载的作品；因下载与后续使用产生的版权责任由你自行承担。',
            style: text.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => setState(() => _consentVisible = false),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _confirmDownloadConsent,
                child: const Text('我已了解，开启下载'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsSectionHeader(title: '下载'),
        const SizedBox(height: 8),
        SettingsCard(
          children: [
            SettingsSwitchTile(
              icon: Icons.download_for_offline_outlined,
              title: '启用下载',
              subtitle: downloads.downloadEnabled
                  ? '已开启：歌曲行菜单里会出现「下载」，仅保存到你自己的电脑'
                  : '默认关闭。关闭时全站没有下载入口，已下载的文件照常播放和管理',
              value: downloads.downloadEnabled,
              onChanged: _onToggleDownloadEnabled,
            ),
            if (_consentVisible) ...[
              const SettingsDivider(),
              _buildConsentRow(context),
            ],
          ],
        ),
        const SizedBox(height: 12),
        SettingsCard(
          children: [
            SettingsSwitchTile(
              icon: Icons.lyrics_outlined,
              title: '同时保存 LRC 歌词',
              subtitle: '下载时保留独立歌词文件；内嵌失败时会自动保存',
              value: downloads.saveLyricsFile,
              onChanged: (enabled) async {
                await downloads.setSaveLyricsFile(enabled);
                if (mounted) setState(() {});
              },
            ),
            const SettingsDivider(),
            SettingsTile(
              icon: Icons.drive_file_rename_outline_rounded,
              title: '下载文件名格式',
              subtitle: downloads.downloadTitleFirst ? '歌曲名 - 歌手' : '歌手 - 歌曲名',
              onTap: () => _selectFileNameOrder(),
            ),
            const SettingsDivider(),
            SettingsTile(
              icon: Icons.folder_outlined,
              title: '下载存储目录',
              subtitle: _downloadDirPath ?? '正在获取路径…',
              onTap: () => _pickDownloadDir(),
            ),
            if (_customDownloadDir != null) ...[
              const SettingsDivider(),
              SettingsTile(
                icon: Icons.settings_backup_restore_rounded,
                title: '恢复默认下载目录',
                subtitle: '回到系统默认的下载文件夹',
                onTap: () => _changeDownloadDir(null),
              ),
            ],
            const SettingsDivider(),
            SettingsTile(
              icon: Icons.download_done_rounded,
              title: '已下载文件占用',
              subtitle: _formatBytes(_downloadSize),
              onTap: null,
            ),
          ],
        ),
      ],
    );
  }
}

/// 「存储」里的缓存块：占用、清理与上限，全部内嵌。
class _CacheSettingsBlock extends StatefulWidget {
  const _CacheSettingsBlock({this.cache, this.downloads});

  final CacheService? cache;
  final DownloadController? downloads;

  @override
  State<_CacheSettingsBlock> createState() => _CacheSettingsBlockState();
}

class _CacheSettingsBlockState extends State<_CacheSettingsBlock> {
  int? _dataCacheSize;
  int? _playCacheSize;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    int? dataCache;
    int? playCache;
    if (widget.cache != null) {
      try {
        dataCache = await widget.cache!.getCacheSize();
      } catch (_) {}
    }
    if (widget.downloads != null) {
      try {
        playCache = await widget.downloads!.getPlayCacheDirSize();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _dataCacheSize = dataCache;
      _playCacheSize = playCache;
    });
  }

  Future<void> _clearDataCache() async {
    final cache = widget.cache;
    if (cache == null) return;
    setState(() => _clearing = true);
    try {
      await cache.clearAllCache();
      await _load();
      if (mounted) Toast.success('数据缓存已清理');
    } catch (_) {
      if (mounted) Toast.error('清理失败');
    }
    if (mounted) setState(() => _clearing = false);
  }

  Future<void> _clearPlayCache() async {
    final downloads = widget.downloads;
    if (downloads == null) return;
    setState(() => _clearing = true);
    try {
      await downloads.clearPlayCache();
      await _load();
      if (mounted) Toast.success('播放缓存已清理');
    } catch (_) {
      if (mounted) Toast.error('清理失败');
    }
    if (mounted) setState(() => _clearing = false);
  }

  Future<void> _selectCacheLimit() async {
    final downloads = widget.downloads;
    if (downloads == null) return;

    final currentLimit = downloads.playCacheLimit;
    // -2 是「自定义」的哨兵值，不是真实上限。
    final isCustom =
        currentLimit > 0 && currentLimit != _recommendedPlayCacheBytes;
    final selected = await showChoiceDialog<int>(
      context: context,
      title: '设置播放缓存上限',
      description: '缓存越满越省流量；到上限后会自动清掉最早的那部分。',
      options: [
        const ChoiceOption(
          value: _recommendedPlayCacheBytes,
          label: '推荐 · 2 GB',
          subtitle: '约 60 首无损；一般够用，也不会占满硬盘',
        ),
        const ChoiceOption(
          value: -1,
          label: '不限制',
          subtitle: '硬盘有空间就一直留着；适合经常断网听歌',
        ),
        ChoiceOption(
          value: _customCacheSentinel,
          label: '自定义…',
          subtitle: isCustom
              ? '当前设的是 ${_formatLimit(currentLimit)}'
              : '自己填一个上限（MB）',
        ),
      ],
      current: currentLimit < 0
          ? -1
          : currentLimit == _recommendedPlayCacheBytes
          ? _recommendedPlayCacheBytes
          : _customCacheSentinel,
    );

    if (selected == null || !mounted) return;

    var next = selected;
    if (selected == _customCacheSentinel) {
      final mb = await showDialog<int>(
        context: context,
        barrierColor: const Color(0x57101214),
        builder: (_) => _CustomCacheDialog(
          initialMb: isCustom ? (currentLimit / (1024 * 1024)).round() : 2048,
        ),
      );
      if (mb == null || !mounted) return;
      next = mb * 1024 * 1024;
    }

    setState(() => _clearing = true);
    try {
      await downloads.setPlayCacheLimit(next);
      await _load();
      if (mounted) Toast.success('已修改缓存上限');
    } catch (_) {
      if (mounted) Toast.error('修改失败');
    }
    if (mounted) setState(() => _clearing = false);
  }

  @override
  Widget build(BuildContext context) {
    final downloads = widget.downloads;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsSectionHeader(title: '缓存'),
        const SizedBox(height: 8),
        _CacheItem(
          icon: Icons.storage_rounded,
          title: '数据缓存',
          size: _formatBytes(_dataCacheSize),
          onClear: widget.cache != null && (_dataCacheSize ?? 0) > 0
              ? () {
                  unawaited(_clearDataCache());
                }
              : null,
        ),
        const SizedBox(height: 10),
        _CacheItem(
          icon: Icons.cached_rounded,
          title: '播放缓存',
          size: _formatBytes(_playCacheSize),
          onClear: downloads != null && (_playCacheSize ?? 0) > 0
              ? () {
                  unawaited(_clearPlayCache());
                }
              : null,
        ),
        if (downloads != null) ...[
          const SizedBox(height: 12),
          SettingsCard(
            children: [
              SettingsTile(
                icon: Icons.rule_rounded,
                title: '播放缓存上限',
                subtitle: _formatLimit(downloads.playCacheLimit),
                onTap: () => _selectCacheLimit(),
              ),
            ],
          ),
        ],
        if (_clearing) ...[
          const SizedBox(height: 12),
          const Center(child: CircularProgressIndicator()),
        ],
      ],
    );
  }
}

String _formatBytes(int? bytes) {
  if (bytes == null) return '计算中…';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// 播放缓存上限的推荐值：2 GB（约 60 首无损）。
const int _recommendedPlayCacheBytes = 2 * 1024 * 1024 * 1024;

/// 「自定义上限」的哨兵值，不是真实上限。
const int _customCacheSentinel = -2;

String _formatLimit(int? bytes) {
  if (bytes == null) return '2 GB';
  if (bytes < 0) return '无限制';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).round()} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).round()} GB';
}

/// 自定义缓存上限：填 MB，50–20480，保存后返回字节数。
class _CustomCacheDialog extends StatefulWidget {
  const _CustomCacheDialog({required this.initialMb});

  final int initialMb;

  @override
  State<_CustomCacheDialog> createState() => _CustomCacheDialogState();
}

class _CustomCacheDialogState extends State<_CustomCacheDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.initialMb}',
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final value = int.tryParse(_controller.text.trim());
    if (value == null || value < 50 || value > 20480) {
      setState(() => _error = '请输入 50–20480 之间的整数（MB）');
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Dialog(
      backgroundColor: scheme.surface,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '自定义缓存上限',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    iconSize: 18,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 10),
                child: Text(
                  '上限按 MB 填，50 MB 起；到上限后会自动清掉最早缓存的部分。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.55,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: TextField(
                  controller: _controller,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _save(),
                  decoration: InputDecoration(
                    labelText: '上限',
                    suffixText: 'MB',
                    errorText: _error,
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton(
                    onPressed: () {
                      setState(() {
                        _error = null;
                        _controller.text = '2048';
                      });
                    },
                    child: const Text('重置'),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(onPressed: _save, child: const Text('保存')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 缓存管理中的单项条目。
class _CacheItem extends StatelessWidget {
  const _CacheItem({
    required this.icon,
    required this.title,
    required this.size,
    this.onClear,
  });

  final IconData icon;
  final String title;
  final String size;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: colorScheme.primary.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(icon, size: 19, color: colorScheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
                Text(
                  size,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (onClear != null)
            TextButton(
              onPressed: onClear,
              child: Text('清理', style: TextStyle(color: colorScheme.error)),
            ),
        ],
      ),
    );
  }
}

// 分类枚举在 lib/ui/settings_section.dart，外壳入口与事件总线共用同一份。

/// 设置页左栏的一行：只有菜单名，选中用浅色圆角块 + 右侧竖条。
class _SettingsRailItem extends StatelessWidget {
  const _SettingsRailItem({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final foreground = selected
        ? colorScheme.onSurface
        : colorScheme.onSurfaceVariant;
    return Material(
      color: selected
          ? colorScheme.onSurface.withValues(alpha: 0.07)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
          child: Row(
            children: [
              Icon(icon, size: 17, color: foreground),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: foreground,
                  ),
                ),
              ),
              if (selected)
                Container(
                  width: 3,
                  height: 14,
                  decoration: BoxDecoration(
                    color: colorScheme.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 设置页的自绘头部：和主框架顶栏同高（60），整条空白都是窗口拖动区。
///
/// 无边框之后系统标题栏没有了，设置又完全让位了主框架顶栏，
/// 结果用户在设置里既拖不动窗口、也找不到最小化/关闭按钮。
class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader({required this.title, this.onBack});

  final String title;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: LayoutSkeleton.topBarHeight,
      // 拖动层必须包在外面：标题是段落，会自己吃掉命中测试，
      // 若拖动层垫在下面，整条头部就只剩两侧窄缝能拖。
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) => WindowBridge.startDrag(),
        onDoubleTap: () => WindowBridge.toggleMaximize(),
        child: Row(
          children: [
            if (onBack != null)
              IconButton(
                tooltip: '返回',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: onBack,
              )
            else
              const SizedBox(width: LayoutSkeleton.topBarPaddingLeft),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: colorScheme.onSurface,
                ),
              ),
            ),
            const WindowControls(),
          ],
        ),
      ),
    );
  }
}
