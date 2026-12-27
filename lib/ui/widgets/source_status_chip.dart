import 'package:flutter/material.dart';

import '../../services/app_events.dart';
import '../../sources/plugin_manifest.dart';
import '../../sources/source_store.dart';
import '../design_tokens.dart';
import '../settings_section.dart';

/// 音源状态徽标：绿点=已配置，红点=未配置，点一下进「设置 → 音源」。
///
/// 它被放在外壳顶栏的问候行右边，所以默认是紧凑模式：
/// 字号比问候行小一档，只留「已配置 / 未配置」两个词，数量进 tooltip。
class SourceStatusChip extends StatefulWidget {
  const SourceStatusChip({
    super.key,
    this.compact = false,
    this.showCount = true,
  });

  /// 紧凑模式：11 号字、更薄的内边距，用在顶栏。
  final bool compact;

  /// 是否在文案里带上数量。紧凑模式一般只留状态词。
  final bool showCount;

  @override
  State<SourceStatusChip> createState() => _SourceStatusChipState();
}

class _SourceStatusChipState extends State<SourceStatusChip> {
  int? _enabled;

  @override
  void initState() {
    super.initState();
    _load();
    // 设置页里增删/启用音源后，顶栏是常驻的，必须靠这个信号刷新。
    AppEvents.sourceStatusRevision.addListener(_load);
  }

  @override
  void dispose() {
    AppEvents.sourceStatusRevision.removeListener(_load);
    super.dispose();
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
    // 不 push 独立音源页：走「设置 → 音源」这一栏（PRD FR-01.11）。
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

    final String label;
    if (count == null) {
      label = '读取中';
    } else if (!active) {
      label = widget.compact ? '未配置' : '未配置音源';
    } else if (!widget.showCount) {
      label = widget.compact ? '已配置' : '已配置音源';
    } else {
      label = widget.compact ? '已配置 $count 个' : '$count 个音源已启用';
    }

    // 未配置必须是「红」而不是琥珀：这是个需要用户动手的信号。
    final dotColor = count == null
        ? scheme.onSurfaceVariant
        : (active ? const Color(0xFF34C759) : const Color(0xFFFF3B30));

    final labelStyle = widget.compact
        ? textTheme.labelSmall?.copyWith(
            fontSize: 11,
            height: 1.2,
            color: scheme.onSurfaceVariant,
            letterSpacing: .1,
          )
        : textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
            letterSpacing: .2,
          );

    return Tooltip(
      message: count == null
          ? '正在读取已安装的音源'
          : (active
                ? '$count 个音乐源已启用 · 点这里管理'
                : '还没有配置任何音乐源 · 点这里去导入插件'),
      waitDuration: const Duration(milliseconds: 320),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _openSources,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 8 : 10,
              vertical: widget.compact ? 2.5 : 4,
            ),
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
                  width: widget.compact ? 5 : 6,
                  height: widget.compact ? 5 : 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dotColor,
                  ),
                ),
                SizedBox(width: widget.compact ? 5 : 6),
                Text(label, style: labelStyle),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
