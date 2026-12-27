import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../controllers/local_music_controller.dart';
import '../../controllers/theme_controller.dart';
import '../../services/app_events.dart';
import '../../services/platform_file_dialog.dart';
import '../widgets/toast.dart';

/// 首次启动的两道门槛：免责声明 → 三步向导。
///
/// 两道门槛各记一个偏好键，都已确认后不再出现；向导任何一步都能跳过，
/// 用户后面在设置里仍能补做。Cielora 是空壳播放器，这里只解释「壳」的边界，
/// 不提供、也不推荐任何具体音源。
class FirstRunGate extends StatefulWidget {
  const FirstRunGate({
    super.key,
    required this.theme,
    required this.localMusic,
    required this.child,
  });

  final ThemeController theme;
  final LocalMusicController localMusic;
  final Widget child;

  @override
  State<FirstRunGate> createState() => _FirstRunGateState();
}

enum _Stage { loading, disclaimer, wizard, done }

class _FirstRunGateState extends State<FirstRunGate> {
  static const _disclaimerKey = 'onboarding.disclaimer.v1';
  static const _wizardKey = 'onboarding.wizard.v1';

  _Stage _stage = _Stage.loading;
  int _step = 0;
  bool _picking = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      prefs = null;
    }
    final agreed = prefs?.getBool(_disclaimerKey) ?? false;
    final guided = prefs?.getBool(_wizardKey) ?? false;
    if (!mounted) return;
    setState(() {
      _stage = !agreed
          ? _Stage.disclaimer
          : (!guided ? _Stage.wizard : _Stage.done);
    });
  }

  Future<void> _remember(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, true);
    } catch (_) {
      // 偏好写失败不影响本次使用，最多下次再提示一遍。
    }
  }

  Future<void> _acceptDisclaimer() async {
    await _remember(_disclaimerKey);
    if (!mounted) return;
    setState(() => _stage = _Stage.wizard);
  }

  Future<void> _finishWizard() async {
    await _remember(_wizardKey);
    if (!mounted) return;
    setState(() => _stage = _Stage.done);
  }

  Future<void> _pickLocalFolder() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final folder = await PlatformFileDialog.pickDirectory(
        dialogTitle: '选择存放音乐文件的文件夹',
      );
      if (folder == null || folder.isEmpty) return;
      final added = await widget.localMusic.addFolder(folder);
      if (!mounted) return;
      Toast.success(added ? '已加入音乐文件夹' : '这个文件夹里没找到可识别的音频');
    } catch (error) {
      if (mounted) Toast.error('选择文件夹失败：$error');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_stage == _Stage.done || _stage == _Stage.loading) {
      return widget.child;
    }
    final colorScheme = Theme.of(context).colorScheme;
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: ColoredBox(
            color: colorScheme.scrim.withValues(alpha: 0.55),
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Material(
                    color: colorScheme.surface,
                    borderRadius: BorderRadius.circular(22),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(28, 26, 28, 22),
                      child: _stage == _Stage.disclaimer
                          ? _buildDisclaimer(context)
                          : _buildWizard(context),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------ 免责声明

  Widget _buildDisclaimer(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    const points = <(String, String)>[
      (
        '这是一个播放器，不是内容渠道',
        'Cielora 不内置、不提供、也不代理任何在线音乐内容、接口或音源。',
      ),
      (
        '在线内容来自你自己导入的插件',
        '导入哪个插件、从哪儿获取，全部由你决定；插件指向的内容是否可用、是否合法，'
            '由你自行判断并负责。',
      ),
      (
        '请支持正版，遵守当地法律',
        '使用在线内容时，请同时遵守你所在地区的法律与相应平台的服务条款。',
      ),
      (
        '本地音乐永远可用',
        '不导入任何插件时，Cielora 仍然可以扫描本地文件、导入单曲、播放与看歌词。',
      ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('使用前请了解', style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          'Cielora 采用「空壳 + 插件」模式，先把边界说清楚。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 18),
        for (final (title, body) in points) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.check_circle_outline_rounded,
                size: 16,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 2),
                    Text(
                      body,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        height: 1.6,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            FilledButton(
              onPressed: _acceptDisclaimer,
              child: const Text('我已了解，继续'),
            ),
          ],
        ),
      ],
    );
  }

  // ------------------------------------------------------------ 三步向导

  Widget _buildWizard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final steps = <Widget>[
      _wizardStep(
        context,
        icon: Icons.extension_rounded,
        title: '第一步：导入音源插件',
        body: 'Cielora 自带零个音源。你手上如果有以 .js 结尾的插件地址，'
            '可以在「设置 → 音乐源」里粘贴导入；没有也没关系，先用本地音乐。',
        actions: [
          FilledButton(
            onPressed: () {
              AppEvents.requestOpenSettings();
              _nextStep();
            },
            child: const Text('去设置里导入'),
          ),
          TextButton(onPressed: _nextStep, child: const Text('稍后')),
        ],
      ),
      _wizardStep(
        context,
        icon: Icons.library_music_rounded,
        title: '第二步：选一个本地音乐文件夹',
        body: 'Cielora 会记住这个文件夹，之后可以从这里扫描全部可识别的音频文件；'
            '单曲导入和拖拽导入也随时可用。',
        actions: [
          FilledButton(
            onPressed: _picking ? null : _pickLocalFolder,
            child: Text(_picking ? '正在读取…' : '选择文件夹'),
          ),
          TextButton(onPressed: _nextStep, child: const Text('跳过')),
        ],
      ),
      _wizardStep(
        context,
        icon: Icons.brightness_6_rounded,
        title: '第三步：挑一个外观',
        body: '界面按黑白双主题做，之后随时可以在设置里切换或改字体大小。',
        actions: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in const [
                ThemeMode.system,
                ThemeMode.light,
                ThemeMode.dark,
              ])
                ChoiceChip(
                  label: Text(switch (mode) {
                    ThemeMode.system => '跟随系统',
                    ThemeMode.light => '白天',
                    ThemeMode.dark => '夜间',
                  }),
                  selected: widget.theme.themeMode == mode,
                  onSelected: (_) => widget.theme.setThemeMode(mode),
                ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _finishWizard,
            child: const Text('开始使用'),
          ),
        ],
      ),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('三步上手', style: theme.textTheme.titleLarge),
            ),
            TextButton(
              onPressed: _finishWizard,
              child: const Text('跳过向导'),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            for (var i = 0; i < 3; i++) ...[
              Container(
                width: i == _step ? 22 : 8,
                height: 8,
                decoration: BoxDecoration(
                  color: i <= _step
                      ? colorScheme.primary
                      : colorScheme.onSurface.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              if (i != 2) const SizedBox(width: 6),
            ],
          ],
        ),
        const SizedBox(height: 18),
        steps[_step],
      ],
    );
  }

  Widget _wizardStep(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String body,
    required List<Widget> actions,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colorScheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 20, color: colorScheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          body,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
            height: 1.7,
          ),
        ),
        const SizedBox(height: 18),
        Wrap(spacing: 10, runSpacing: 8, children: actions),
      ],
    );
  }

  void _nextStep() {
    if (_step >= 2) {
      _finishWizard();
      return;
    }
    setState(() => _step += 1);
  }
}
