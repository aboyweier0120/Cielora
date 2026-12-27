import 'package:flutter/material.dart';

import '../../services/app_events.dart';
import '../../sources/plugin_manifest.dart';
import '../../sources/source_store.dart';
import '../design_tokens.dart';
import '../settings_section.dart';

/// 首页标题旁的状态胶囊。
///
/// 原来这里写死的是「FLAC · 四端」——纯装饰，看不出软件现在到底能不能放歌。
/// 改成随音源状态变化的实信息：
/// 没配音源是琥珀色「未配置音源」，配了就变成绿色「N 个音源已启用」，
/// 点一下直接进音乐源页，等于把最常见的下一步操作放在最显眼的位置。
class SourceStatusChip extends StatefulWidget {
  const SourceStatusChip({super.key});

  @override
  State<SourceStatusChip> createState() => _SourceStatusChipState();
}

class _SourceStatusChipState extends State<SourceStatusChip> {
  int? _enabled;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final store = await SourceStore.open();
      final plugins = store.load();
      final count = plugins.where((InstalledPlugin p) => p.enabled).length;
      if (mounted) setState(() => _enabled = count);
    } catch (_) {
      if (mounted) setState(() => _enabled = 0);
    }
  }

  Future<void> _openSources() async {
    // 不再 push 独立的音源页：走「设置 → 音源」这一栏（PRD FR-01.11）。
    AppEvents.requestOpenSettings(section: SettingsSection.source);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final count = _enabled;
    final active = (count ?? 0) > 0;
    final label = count == null
        ? '读取音源…'
        : (active ? '$count 个音源已启用' : '未配置音源');
    final dotColor = count == null
        ? scheme.onSurfaceVariant
        : (active ? const Color(0xFF34C759) : const Color(0xFFE0A100));

    return Tooltip(
      message: '点这里管理音乐源（网易云 / QQ 音乐 / 汽水等插件）',
      waitDuration: const Duration(milliseconds: 300),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _openSources,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: .05),
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(
                color: scheme.onSurface.withValues(alpha: .12),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dotColor,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    letterSpacing: .2,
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
