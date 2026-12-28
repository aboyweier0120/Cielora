import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:permission_handler/permission_handler.dart';
import '../../services/platform_file_dialog.dart';
import '../../services/window_bridge.dart';
import '../layout/skeleton.dart';
import '../widgets/liquid_glass_ui.dart';
import '../design_tokens.dart';
import '../settings_section.dart';
import '../widgets/status_bar_overlay.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/download_controller.dart';
import '../../controllers/player_controller.dart';
import '../../controllers/theme_controller.dart';
import '../../controllers/local_music_controller.dart';
import '../../services/app_update_service.dart';
import '../../services/cache_service.dart';
import '../../services/close_behavior.dart';
import '../../services/music_api.dart';
import '../adaptive_layout.dart';
import '../widgets/desktop_player_bar.dart';
import '../widgets/mini_player.dart';
import '../widgets/settings_tiles.dart';
import '../widgets/window_controls.dart';
import '../widgets/audio_effects_sheet.dart';
import '../widgets/audio_quality_sheet.dart';
import '../widgets/toast.dart';
import 'about_page.dart';
import 'appearance_settings_page.dart';
import 'log_viewer_page.dart';
import 'personalization_settings_page.dart';
import 'sources_page.dart';
import 'audio_interruption_settings_page.dart';
import 'desktop_lyrics_settings_page.dart';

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

  static const List<({SettingsSection id, String label, IconData icon})>
  _sections = [
    (id: SettingsSection.source, label: '音源', icon: Icons.hub_rounded),
    (
      id: SettingsSection.play,
      label: '播放',
      icon: Icons.play_circle_outline_rounded,
    ),
    (id: SettingsSection.lyric, label: '歌词', icon: Icons.lyrics_outlined),
    (id: SettingsSection.appearance, label: '外观', icon: Icons.palette_outlined),
    (id: SettingsSection.local, label: '下载', icon: Icons.download_outlined),
    (id: SettingsSection.storage, label: '存储与诊断', icon: Icons.storage_outlined),
    (id: SettingsSection.about, label: '关于', icon: Icons.info_outline_rounded),
  ];

  static const Map<SettingsSection, String> _sectionHints = {
    SettingsSection.source: '应用不内置任何音源。导入你自己的插件后，搜索、榜单与歌单才会出现在各页面。',
    SettingsSection.play: '音质、启动行为与音频中断处理，都只影响这台设备。',
    SettingsSection.lyric: '桌面歌词外观、显示时机与歌词延迟。',
    SettingsSection.appearance: '黑白双主题、配色与字体，整屏视觉都在这里决定。',
    SettingsSection.local: '下载文件放在哪、叫什么名字，以及要不要单独存一份歌词。',
    SettingsSection.storage: '缓存占用、运行日志与问题排查入口。',
    SettingsSection.about: '版本信息、更新日志与开源许可。',
  };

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
                children: [
                  _buildSectionHeader(context),
                  const SizedBox(height: 14),
                  ..._sectionChildren(context),
                ],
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

  /// 右栏顶部的分区标题与一句说明，避免内容区"凭空开始"。
  Widget _buildSectionHeader(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final current = _sections.firstWhere((item) => item.id == _section);
    if (!wide) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          current.label,
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            color: colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _sectionHints[current.id] ?? '',
          style: TextStyle(
            fontSize: 12.5,
            height: 1.4,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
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

  // ---------------------------------------------------------------- 存储与诊断

  List<Widget> _storageSectionChildren(BuildContext context) {
    return [
      if (!kIsWeb) ...[
        // 缓存占用与清理直接铺在右栏，不再弹「缓存管理」。
        _CacheSettingsBlock(cache: cache, downloads: downloads),
        const SizedBox(height: 22),
      ],
      SettingsCard(
        children: [
          SettingsTile(
            icon: Icons.receipt_long_rounded,
            title: '运行日志与诊断',
            subtitle: kIsWeb ? '查看和复制当前运行日志' : '实时日志就在下面，可搜索、复制与导出',
            onTap: null,
          ),
        ],
      ),
      const SizedBox(height: 16),
      // 日志视窗内嵌（固定高度，自己滚动），不再跳页。
      const LogViewerPage(embedded: true),
    ];
  }

  // ---------------------------------------------------------------- 关于

  List<Widget> _aboutSectionChildren(BuildContext context) {
    return [
      SettingsCard(
        children: [
          SettingsTile(
            icon: Icons.info_outline_rounded,
            title: '关于 ${AppConfig.appName}',
            subtitle: AppUpdateService.isSupportedPlatform
                ? '版本 ${AppConfig.appVersion}、更新日志与检查更新都在下面'
                : '版本 ${AppConfig.appVersion} 与更新日志都在下面',
            onTap: null,
          ),
          const SettingsDivider(),
          const SettingsTile(
            icon: Icons.gavel_rounded,
            title: '开源许可',
            subtitle: 'AGPL-3.0 · 只提供播放器与插件接口，不提供任何音乐内容',
          ),
        ],
      ),
      const SizedBox(height: 16),
      // 关于页整块内嵌，更新检查、仓库地址、打赏都在同一栏里。
      SizedBox(height: 660, child: AboutPage(api: api, embedded: true)),
    ];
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
    final options = [
      (0, '不自动播放', '打开应用后停留在首页，由你手动选择播放'),
      (1, '恢复上次播放列表', '自动加载并播放上一次播放的列表'),
      (2, '播放推荐歌单', '自动加载并播放推荐歌单'),
    ];
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) {
        final colorScheme = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '启动时',
                  style: Theme.of(
                    sheetContext,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 8),
                for (final item in options) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      item.$1 == current
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      color: item.$1 == current
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    title: Text(item.$2),
                    subtitle: Text(item.$3),
                    onTap: () => Navigator.of(sheetContext).pop(item.$1),
                  ),
                ],
              ],
            ),
          ),
        );
      },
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
    final selected = await showModalBottomSheet<CloseBehavior>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) {
        final colorScheme = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '关闭窗口时',
                  style: Theme.of(
                    sheetContext,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 8),
                for (final item in options)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      item == current
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded,
                      color: item == current
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    title: Text(CloseBehaviorStore.labelOf(item)),
                    subtitle: Text(CloseBehaviorStore.hintOf(item)),
                    onTap: () => Navigator.of(sheetContext).pop(item),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (selected == null) return;
    setState(() => _closeBehavior = selected);
    await CloseBehaviorStore.save(selected);
  }

  String _audioInterruptionSummary(PlayerController player) {
    final parts = <String>[];
    if (!player.audioInterruptionEnabled) parts.add('已阻止打断');
    if (player.autoResumeAfterInterruption) parts.add('自动恢复');
    return parts.isEmpty ? '未开启' : parts.join(' · ');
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
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '歌词延迟',
                      style: Theme.of(sheetContext).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '歌词比声音慢时向左调（提前），比声音快时向右调（延后）。',
                      style: Theme.of(sheetContext).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    Center(
                      child: Text(
                        _lyricOffsetLabel(value),
                        style: Theme.of(sheetContext).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                    ),
                    Slider(
                      value: value.toDouble().clamp(-2000, 2000),
                      min: -2000,
                      max: 2000,
                      divisions: 40,
                      label: '${value}ms',
                      onChanged: (v) => setSheetState(() => value = v.round()),
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: () => setSheetState(() => value = 0),
                          child: const Text('重置'),
                        ),
                        const Spacer(),
                        FilledButton(
                          onPressed: () {
                            player.setLyricOffsetMs(value);
                            Navigator.of(sheetContext).pop();
                          },
                          child: const Text('保存'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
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
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (sheetContext) {
        final selected = downloads.downloadTitleFirst;
        Widget option(bool titleFirst, String title, String sample) {
          final checked = titleFirst == selected;
          return ListTile(
            leading: Icon(
              checked
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
            ),
            title: Text(title),
            subtitle: Text(sample),
            onTap: () async {
              await downloads.setDownloadTitleFirst(titleFirst);
              if (sheetContext.mounted) Navigator.of(sheetContext).pop();
              if (mounted) setState(() {});
            },
          );
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '下载文件名格式',
                    style: Theme.of(sheetContext).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w900),
                  ),
                ),
              ),
              option(false, '歌手 - 歌曲名', '周杰伦-晴天[高品]-KG_HASH.mp3'),
              option(true, '歌曲名 - 歌手', '晴天-周杰伦[高品]-KG_HASH.mp3'),
              const SizedBox(height: 12),
            ],
          ),
        );
      },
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

/// 「存储与诊断」里的缓存块：占用、清理与上限，全部内嵌。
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
    final options = [
      (label: '100 MB', value: 100 * 1024 * 1024),
      (label: '300 MB', value: 300 * 1024 * 1024),
      (label: '500 MB', value: 500 * 1024 * 1024),
      (label: '1 GB', value: 1024 * 1024 * 1024),
      (label: '2 GB', value: 2 * 1024 * 1024 * 1024),
      (label: '5 GB', value: 5 * 1024 * 1024 * 1024),
      (label: '无限制', value: -1),
    ];

    final selected = await showDialog<int>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('设置播放缓存上限'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: options.map((opt) {
                return RadioListTile<int>(
                  title: Text(opt.label),
                  value: opt.value,
                  // ignore: deprecated_member_use
                  groupValue: currentLimit,
                  // ignore: deprecated_member_use
                  onChanged: (val) {
                    Navigator.of(dialogContext).pop(val);
                  },
                );
              }).toList(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
          ],
        );
      },
    );

    if (selected != null && mounted) {
      setState(() => _clearing = true);
      try {
        await downloads.setPlayCacheLimit(selected);
        await _load();
        if (mounted) Toast.success('已修改缓存上限');
      } catch (_) {
        if (mounted) Toast.error('修改失败');
      }
      if (mounted) setState(() => _clearing = false);
    }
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

String _formatLimit(int? bytes) {
  if (bytes == null) return '300 MB';
  if (bytes < 0) return '无限制';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).round()} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).round()} GB';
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
