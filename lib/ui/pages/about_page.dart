import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../config/app_config.dart';
import '../../services/music_api.dart';
import '../design_tokens.dart';
import '../widgets/app_section.dart';
import '../widgets/brand_mark.dart';
import '../widgets/choice_dialog.dart';
import '../widgets/glass_page.dart';
import '../widgets/liquid_glass_ui.dart';
import '../widgets/toast.dart';
import '../../controllers/player_controller.dart';

/// 关于。
///
/// 一屏说清「这是什么、谁做的、跑在什么技术上、怎么更新、去哪反馈」，
/// 在线更新走 GitHub Releases（仓库还没有发布版本时给出明确提示，不假装成功）。
class AboutPage extends StatefulWidget {
  const AboutPage({
    super.key,
    required this.api,
    this.player,
    this.embedded = false,
  });

  /// 仓库地址：唯一一处写死的地方，换账号只改这里。
  static const String repoOwner = 'aboyweier0120';
  static const String repoName = 'Cielora';
  static final Uri repository = Uri.parse(
    'https://github.com/$repoOwner/$repoName',
  );
  static final Uri issues = Uri.parse(
    'https://github.com/$repoOwner/$repoName/issues',
  );
  static final Uri pluginSpec = Uri.parse(
    'https://github.com/$repoOwner/$repoName/blob/main/docs/plugin-spec.md',
  );
  static final Uri releasesApi = Uri.parse(
    'https://api.github.com/repos/$repoOwner/$repoName/releases/latest',
  );

  /// 打赏卡开关：二维码还没落地前保持 false，避免两块空占位像坏图。
  /// 非 const，避免静态分析把 `if (false)` 分支报成 dead code。
  static bool showDonateCard = false;

  final MusicApi api;
  final PlayerController? player;
  final bool embedded;

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  List<ChangelogVersion> _versions = const [];
  bool _updating = false;
  String? _updateMessage;

  @override
  void initState() {
    super.initState();
    _loadChangelog();
  }

  Future<void> _loadChangelog() async {
    try {
      final content = await rootBundle.loadString('update.md');
      if (!mounted) return;
      setState(() => _versions = ChangelogVersion.parse(content));
    } catch (_) {
      // 没有更新日志不影响页面
    }
  }

  Future<void> _open(Uri uri, String label) async {
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened) Toast.error('无法打开$label');
    } catch (_) {
      Toast.error('无法打开$label');
    }
  }

  Future<void> _checkUpdate() async {
    if (_updating) return;
    setState(() {
      _updating = true;
      _updateMessage = null;
    });
    try {
      final response = await http
          .get(
            AboutPage.releasesApi,
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 12));
      if (!mounted) return;
      if (response.statusCode == 404) {
        setState(() => _updateMessage = '仓库还没有发布版本，当前是最新的开发版。');
      } else if (response.statusCode != 200) {
        setState(
          () => _updateMessage = '检查失败（HTTP ${response.statusCode}），稍后再试。',
        );
      } else {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final tag = (data['tag_name'] as String?)?.trim() ?? '';
        final latest = _normalize(tag);
        final current = _normalize(AppConfig.appVersion);
        if (tag.isEmpty) {
          setState(() => _updateMessage = '仓库还没有发布版本。');
        } else if (latest.compareTo(current) > 0) {
          setState(() => _updateMessage = '发现新版本 $tag，点击「下载新版本」前往发布页。');
        } else {
          setState(() => _updateMessage = '已是最新版本（$tag）。');
        }
      }
    } on SocketException {
      if (mounted) setState(() => _updateMessage = '网络不通，检查一下代理或网络后重试。');
    } catch (_) {
      if (mounted) setState(() => _updateMessage = '检查更新失败，稍后再试。');
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  String _normalize(String version) {
    final cleaned = version.replaceAll(RegExp(r'^[vV]'), '').trim();
    final parts = cleaned.split(RegExp(r'[.+-]'));
    final buffer = <String>[];
    for (final part in parts.take(3)) {
      final digits = RegExp(r'^\d+').stringMatch(part) ?? '0';
      buffer.add(digits.padLeft(4, '0'));
    }
    while (buffer.length < 3) {
      buffer.add('0000');
    }
    return buffer.join('.');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return GlassPageScaffold(
      embedded: widget.embedded,
      slivers: [
        // 内嵌在设置页里时分区标题已经写了「关于」，这里不再重复一行。
        if (!widget.embedded)
          const SliverToBoxAdapter(child: GlassPageHeader(title: '关于')),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
          sliver: SliverList.list(
            children: [
              _HeroCard(version: AppConfig.appVersion),
              const SizedBox(height: 14),
              _SectionCard(
                title: '软件信息',
                children: [
                  _InfoRow(label: '名称', value: 'Cielora · 天空之音'),
                  _InfoRow(
                    label: '版本',
                    value:
                        '${AppConfig.appVersion} (${AppConfig.appVersionCode})',
                  ),
                  const _InfoRow(label: '开源许可', value: 'AGPL-3.0'),
                  const _InfoRow(label: '定位', value: '零内置音源的跨平台音乐播放器'),
                ],
              ),
              const SizedBox(height: 14),
              _UpdateCard(
                updating: _updating,
                message: _updateMessage,
                onCheck: _checkUpdate,
                onOpenReleases: () =>
                    _open(Uri.parse('${AboutPage.repository}/releases'), '发布页'),
              ),
              const SizedBox(height: 14),
              _SectionCard(
                title: '技术栈',
                children: const [
                  _ChipWrap(
                    items: [
                      'Flutter',
                      'Dart 3',
                      'just_audio',
                      'media_kit',
                      'dio',
                      'QuickJS（规划）',
                      '自绘液态玻璃',
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _SectionCard(
                title: '作者与致谢',
                children: [
                  _LinkRow(
                    label: '作者',
                    value: 'aboyweier0120',
                    onTap: () => _open(
                      Uri.parse('https://github.com/aboyweier0120'),
                      '作者主页',
                    ),
                  ),
                  _LinkRow(
                    label: '项目仓库',
                    value:
                        'github.com/${AboutPage.repoOwner}/${AboutPage.repoName}',
                    onTap: () => _open(AboutPage.repository, '项目仓库'),
                  ),
                  _LinkRow(
                    label: '问题反馈',
                    value: 'Issues',
                    onTap: () => _open(AboutPage.issues, '反馈页'),
                  ),
                  _LinkRow(
                    label: '插件协议',
                    value: 'docs/plugin-spec.md',
                    onTap: () => _open(AboutPage.pluginSpec, '协议文档'),
                  ),
                  const _InfoRow(label: '底座致谢', value: 'KA Music（umr-xiaomai）'),
                  const Padding(
                    padding: EdgeInsets.only(top: 6, bottom: 4),
                    child: Text(
                      '欢迎提交代码、音源脚本与设计建议，贡献者名单会随版本更新补充在这里。',
                      style: TextStyle(fontSize: 12, height: 1.6),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // 打赏入口先不展示：收款码还没有落地，两块空占位看起来像坏图。
              // 等二维码放进来把常量开关打 true 即可，卡片代码保留。
              if (AboutPage.showDonateCard) _DonateCard(),
              const SizedBox(height: 14),
              _LicenseCard(onOpen: _showLicense),
              if (_versions.isNotEmpty) ...[
                const SizedBox(height: 24),
                const AppSectionHeader(title: '更新日志'),
                const SizedBox(height: 10),
                for (var i = 0; i < _versions.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  _VersionCard(
                    version: _versions[i],
                    initiallyExpanded: i == 0,
                  ),
                ],
              ],
              const SizedBox(height: 12),
              Center(
                child: Text(
                  'Cielora 不提供任何音乐内容，所有内容由你自己配置的音源提供。',
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showLicense() async {
    await showAdaptiveChoice<void>(
      context: context,
      title: '开源许可与第三方组件',
      maxWidth: 540,
      cancelLabel: '关闭',
      builder: (dialogContext, close) => const Padding(
        padding: EdgeInsets.only(top: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('应用本体', style: TextStyle(fontWeight: FontWeight.w700)),
            SizedBox(height: 4),
            Text(
              'Cielora 以 AGPL-3.0 开源：可自由使用、修改、分发；'
              '修改后以网络服务形式提供时，需同样开放源码。',
            ),
            SizedBox(height: 14),
            Text('第三方组件', style: TextStyle(fontWeight: FontWeight.w700)),
            SizedBox(height: 4),
            Text(
              'Flutter / Dart（BSD-3-Clause）、just_audio（MIT）、'
              'media_kit（MIT）、dio（MIT）、archive（MIT）、'
              'QuickJS（MIT）、shared_preferences 等插件（BSD-3-Clause）。',
            ),
            SizedBox(height: 14),
            Text('字体', style: TextStyle(fontWeight: FontWeight.w700)),
            SizedBox(height: 4),
            Text(
              '拉丁字母与数字使用 Inter（SIL Open Font License 1.1，'
              '允许免费商用与随软件分发）。中文使用系统字体回退'
              '（Windows 为微软雅黑），不随软件打包，避免许可与体积问题。',
            ),
            SizedBox(height: 14),
            Text('完整清单', style: TextStyle(fontWeight: FontWeight.w700)),
            SizedBox(height: 4),
            Text('逐条许可见仓库根目录 THIRD_PARTY_NOTICES.md 与 docs/typography.md。'),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 卡片

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.version});

  final String version;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.xxl),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.onSurface.withValues(alpha: .06),
            scheme.onSurface.withValues(alpha: .015),
          ],
        ),
        border: Border.all(color: scheme.onSurface.withValues(alpha: .07)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Row(
          children: [
            Container(
              width: 84,
              height: 84,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.xl),
                color: scheme.surface.withValues(alpha: .7),
                border: Border.all(
                  color: scheme.onSurface.withValues(alpha: .08),
                ),
              ),
              child: const BrandMark(size: 52),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(
                        'Cielora',
                        style: textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                          letterSpacing: -.6,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '天空之音',
                        style: textTheme.titleSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '把声音接进来，剩下的交给播放器。',
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _Pill(text: 'v$version'),
                      const _Pill(text: '免费开源'),
                      const _Pill(text: 'AGPL-3.0'),
                      const _Pill(text: '零内置音源'),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: scheme.onSurface.withValues(alpha: .08)),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return LiquidGlassCard(
      backgroundColor: Theme.of(context).colorScheme.surface,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 84,
              child: Text(
                label,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Icon(
              Icons.arrow_outward_rounded,
              size: 15,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _ChipWrap extends StatelessWidget {
  const _ChipWrap({required this.items});

  final List<String> items;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [for (final item in items) _Pill(text: item)],
    );
  }
}

class _UpdateCard extends StatelessWidget {
  const _UpdateCard({
    required this.updating,
    required this.message,
    required this.onCheck,
    required this.onOpenReleases,
  });

  final bool updating;
  final String? message;
  final VoidCallback onCheck;
  final VoidCallback onOpenReleases;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return LiquidGlassCard(
      backgroundColor: Theme.of(context).colorScheme.surface,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.system_update_alt_rounded,
                size: 18,
                color: scheme.onSurface,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '在线更新',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton(
                onPressed: updating ? null : onCheck,
                child: Text(updating ? '检查中…' : '检查更新'),
              ),
              const SizedBox(width: 4),
              OutlinedButton(
                onPressed: onOpenReleases,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: const Text('下载新版本'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            message ?? '更新走 GitHub Releases：先检查，再跳到发布页下载安装包。',
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
        ],
      ),
    );
  }
}

class _DonateCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return LiquidGlassCard(
      backgroundColor: Theme.of(context).colorScheme.surface,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '打赏支持',
            style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            'Cielora 完全免费、不含任何广告；如果它帮到了你，可以请作者喝杯咖啡。',
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _DonateSlot(label: '微信'),
              const SizedBox(width: 12),
              _DonateSlot(label: '支付宝'),
            ],
          ),
        ],
      ),
    );
  }
}

class _DonateSlot extends StatelessWidget {
  const _DonateSlot({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Expanded(
      child: Container(
        height: 96,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.md),
          color: scheme.onSurface.withValues(alpha: .04),
          border: Border.all(
            color: scheme.onSurface.withValues(alpha: .08),
            style: BorderStyle.solid,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.qr_code_2_rounded,
              size: 26,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 6),
            Text(
              '$label · 待放二维码',
              style: textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LicenseCard extends StatelessWidget {
  const _LicenseCard({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return LiquidGlassCard(
      backgroundColor: Theme.of(context).colorScheme.surface,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      onTap: onOpen,
      child: Row(
        children: [
          Icon(Icons.verified_user_outlined, size: 18, color: scheme.onSurface),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '开源许可与第三方组件：AGPL-3.0 · 依赖 · 字体',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Icon(
            Icons.arrow_forward_ios_rounded,
            size: 13,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _VersionCard extends StatelessWidget {
  const _VersionCard({required this.version, this.initiallyExpanded = false});

  final ChangelogVersion version;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16),
        childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        collapsedShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        backgroundColor: scheme.onSurface.withValues(alpha: .03),
        collapsedBackgroundColor: scheme.onSurface.withValues(alpha: .03),
        title: Row(
          children: [
            Text(
              'v${version.version}',
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            if (version.date.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(
                version.date,
                style: textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
        children: [
          for (final line in version.items)
            if (line.startsWith(ChangelogVersion.sectionPrefix))
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    line.substring(ChangelogVersion.sectionPrefix.length),
                    style: textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 6, right: 8),
                      child: Icon(Icons.circle, size: 4),
                    ),
                    Expanded(
                      child: Text(
                        line,
                        style: textTheme.bodySmall?.copyWith(height: 1.6),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

/// update.md 里一条版本记录。
class ChangelogVersion {
  const ChangelogVersion({
    required this.version,
    required this.items,
    this.date = '',
  });

  final String version;
  final List<String> items;
  final String date;

  /// items 里分节标题的哨兵前缀，避免和真正的列表项混淆。
  static const sectionPrefix = '\u0000';

  /// 解析 `## v0.1.0 (2026-12-26)` 这种结构，列表项以 `- ` 开头。
  static List<ChangelogVersion> parse(String content) {
    final versions = <ChangelogVersion>[];
    String? currentVersion;
    String currentDate = '';
    var items = <String>[];

    void flush() {
      if (currentVersion == null) return;
      versions.add(
        ChangelogVersion(
          version: currentVersion,
          date: currentDate,
          items: List<String>.of(items),
        ),
      );
      items = <String>[];
      currentDate = '';
    }

    for (final rawLine in content.replaceAll('\r\n', '\n').split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('## ')) {
        flush();
        final heading = line.substring(3).trim();
        final match = RegExp(
          r'^([vV]?[\d.]+)\s*(?:\((.*?)\))?',
        ).firstMatch(heading);
        currentVersion = match?.group(1)?.replaceAll(RegExp(r'^[vV]'), '');
        currentDate = match?.group(2)?.trim() ?? '';
        if (currentVersion == null || currentVersion.isEmpty) {
          currentVersion = heading;
        }
        continue;
      }
      if (line.startsWith('# ')) continue;
      if (currentVersion == null) continue;
      if (line.startsWith('### ')) {
        // 分节小标题：用哨兵前缀传给渲染层，不当作一条 bullet。
        items.add('$sectionPrefix${line.substring(4).trim()}');
        continue;
      }
      final text = line.replaceFirst(RegExp(r'^[-*]\s+'), '');
      if (text.startsWith('##')) continue;
      items.add(text.replaceAll('`', ''));
    }
    flush();
    return versions;
  }
}
