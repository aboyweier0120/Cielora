import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import '../adaptive_layout.dart';
import '../design_tokens.dart';
import '../widgets/liquid_glass_ui.dart';
import '../widgets/choice_dialog.dart';
import '../widgets/settings_tiles.dart';
import '../widgets/status_bar_overlay.dart';

import '../../controllers/player_controller.dart';
import '../../controllers/theme_controller.dart';
import 'personalization_settings_page.dart';

/// 外观设置页里的三段，能单独取出任意一段嵌进设置页的小节里。
///
/// 2027-01-01 设置页改成三栏后，小节列（第二栏）里要有「外观模式与字体 /
/// 屏幕与布局 / 视觉特效」这些真实的节；如果整页塞成一个小节，正文里就会
/// 出现 12px 段头 + 20px 同名大标题叠在一起的四层套娃（实测很难看）。
enum AppearanceGroup { all, theme, layout, effects }

/// 外观设置页：主题配色、字体、横屏与车机、视觉特效。
class AppearanceSettingsPage extends StatelessWidget {
  const AppearanceSettingsPage({
    super.key,
    required this.theme,
    required this.player,
    this.embedded = false,
    this.group = AppearanceGroup.all,
  });

  final ThemeController theme;
  final PlayerController player;

  /// 内嵌进设置页右栏时不再套 Scaffold 与滚动容器（外层负责滚动）。
  final bool embedded;

  /// 只取其中一段（默认整页三段全给）。
  final AppearanceGroup group;

  bool get _wantTheme =>
      group == AppearanceGroup.all || group == AppearanceGroup.theme;
  bool get _wantLayout =>
      group == AppearanceGroup.all || group == AppearanceGroup.layout;
  bool get _wantEffects =>
      group == AppearanceGroup.all || group == AppearanceGroup.effects;

  /// 「屏幕与布局」这一段在当前平台有没有东西：Windows 有标题栏风格，
  /// 移动端有横屏开关，macOS/Linux 两样都没有 —— 那就别给它一个空卡片。
  bool get _layoutHasContent =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.windows ||
      (defaultTargetPlatform != TargetPlatform.macOS &&
          defaultTargetPlatform != TargetPlatform.linux);

  String _fontScaleLabel(double scale) {
    if (scale >= 1.2) return '特大';
    if (scale >= 1.1) return '大';
    return '标准';
  }

  Future<void> _selectFontScale(BuildContext context) async {
    final selected = await showChoiceDialog<double>(
      context: context,
      title: '字体大小',
      options: [
        for (final scale in ThemeController.fontScaleOptions)
          ChoiceOption(
            value: scale,
            label: _fontScaleLabel(scale),
            subtitle: scale == 1.0
                ? '默认大小'
                : scale == 1.1
                ? '整体放大 10%'
                : '整体放大 20%',
          ),
      ],
      current: theme.fontScale,
    );
    if (selected != null) {
      await theme.setFontScale(selected);
    }
  }

  Future<void> _selectThemeMode(BuildContext context) async {
    final selected = await showChoiceDialog<ThemeMode>(
      context: context,
      title: '外观模式',
      options: const [
        ChoiceOption(
          value: ThemeMode.system,
          label: '跟随系统',
          subtitle: '自动匹配系统深浅色设置',
        ),
        ChoiceOption(
          value: ThemeMode.light,
          label: '白天（白）',
          subtitle: '浅色渐变底 + 白玻璃',
        ),
        ChoiceOption(
          value: ThemeMode.dark,
          label: '夜间（黑）',
          subtitle: '深色渐变底 + 黑玻璃',
        ),
      ],
      current: theme.themeMode,
    );
    if (selected != null) {
      await theme.setThemeMode(selected);
    }
  }

  /// 窗口右上角三按钮的形态（观感规范 v1 §4）。
  ///
  /// 这里刻意**不用弹层二选一**：这台 Windows 上弹层里的行点不动
  /// （playlists_hub / local_songs 两处已实测记录），而设置页里的行一点就灵。
  /// 只有两个取值，改成「点一下翻转」既少一层弹层，也不踩那个坑。
  Future<void> _toggleTitleBarStyle() async {
    await theme.setTitleBarStyle(
      theme.titleBarStyle == TitleBarStyle.apple
          ? TitleBarStyle.windows
          : TitleBarStyle.apple,
    );
  }

  /// 视觉特效总开关：同时控制液态玻璃动效与歌词景深模糊。
  Future<void> _setVisualEffects(bool enabled) async {
    await theme.setLiquidGlassEnabled(enabled);
    await player.setLyricBlurEnabled(enabled);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final content = AnimatedBuilder(
      animation: Listenable.merge([theme, player]),
      builder: (context, _) {
        final children = <Widget>[];
        void gap() {
          if (children.isNotEmpty) children.add(const SizedBox(height: 24));
        }

        if (_wantTheme) {
          children.addAll([
            const SettingsSectionHeader(title: '主题与配色'),
            const SizedBox(height: 8),
            SettingsCard(
              children: [
                // 内嵌进设置页时，皮肤与背景的配色、背景图就在下方这一栏里，不再给一个跳页入口。
                if (!embedded) ...[
                  SettingsTile(
                    icon: Icons.palette_rounded,
                    title: '皮肤与背景',
                    subtitle: '配色方案与自定义全局背景图',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            PersonalizationSettingsPage(themeController: theme),
                      ),
                    ),
                  ),
                  const SettingsDivider(),
                ],
                SettingsTile(
                  icon: Icons.dark_mode_rounded,
                  title: '外观模式',
                  subtitle: theme.themeModeLabel,
                  onTap: () => _selectThemeMode(context),
                ),
                const SettingsDivider(),
                SettingsTile(
                  icon: Icons.text_fields_rounded,
                  title: '字体大小',
                  subtitle: _fontScaleLabel(theme.fontScale),
                  onTap: () => _selectFontScale(context),
                ),
              ],
            ),
          ]);
        }

        if (_wantLayout && _layoutHasContent) {
          gap();
          children.addAll([
            const SettingsSectionHeader(title: '屏幕与布局'),
            const SizedBox(height: 8),
            SettingsCard(
              children: [
                if (kIsWeb ||
                    (defaultTargetPlatform != TargetPlatform.macOS &&
                        defaultTargetPlatform != TargetPlatform.windows &&
                        defaultTargetPlatform != TargetPlatform.linux)) ...[
                  SettingsSwitchTile(
                    icon: Icons.screen_rotation_rounded,
                    title: '横屏模式',
                    subtitle: '允许手机横屏时自动旋转（平板默认开启）',
                    value: theme.landscapeEnabled,
                    onChanged: (value) {
                      theme.setLandscapeEnabled(
                        value,
                        AdaptiveLayout.isTablet(context),
                      );
                    },
                  ),
                  const SettingsDivider(),
                ],
                if (defaultTargetPlatform == TargetPlatform.windows)
                  SettingsTile(
                    icon: Icons.web_asset_rounded,
                    title: '标题栏风格',
                    subtitle: theme.titleBarStyle == TitleBarStyle.apple
                        ? '当前：苹果三圆点 · 点一下换成 Windows 方块'
                        : '当前：Windows 方块 · 点一下换成苹果三圆点',
                    onTap: _toggleTitleBarStyle,
                  ),
              ],
            ),
          ]);
        }

        if (_wantEffects) {
          gap();
          children.addAll([
            const SettingsSectionHeader(title: '视觉特效'),
            const SizedBox(height: 8),
            SettingsCard(
              children: [
                SettingsSwitchTile(
                  icon: Icons.blur_linear_rounded,
                  title: '特效总开关',
                  subtitle: '全屏流体极光、悬浮磨砂质感与歌词景深模糊（若掉帧建议关闭）',
                  value: theme.liquidGlassEnabled,
                  onChanged: _setVisualEffects,
                ),
                const SettingsDivider(),
                SettingsSwitchTile(
                  icon: Icons.gradient_rounded,
                  title: '切歌封面过渡动画',
                  subtitle: '切歌时封面与背景淡入淡出，可独立开启',
                  value: theme.coverCrossfadeEnabled,
                  onChanged: (value) => theme.setCoverCrossfadeEnabled(value),
                ),
                const SettingsDivider(),
                SettingsSliderTile(
                  icon: Icons.blur_on_rounded,
                  title: '播放器背景模糊',
                  subtitle: '独立调节播放页背景，0 表示关闭模糊',
                  value: theme.playerBackgroundBlur,
                  min: 0,
                  max: ThemeController.maxPlayerBackgroundBlur,
                  step: ThemeController.playerBackgroundBlurStep,
                  unit: 'px',
                  onChanged: (value) => theme.setPlayerBackgroundBlur(value),
                ),
              ],
            ),
          ]);
        }

        if (embedded) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          );
        }
        return AdaptiveContentPadding(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
            children: children,
          ),
        );
      },
    );

    if (embedded) return content;

    return StatusBarOverlay(
      brightness: colorScheme.brightness,
      child: LiquidGlassBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            title: const Text('外观'),
          ),
          body: content,
        ),
      ),
    );
  }
}
