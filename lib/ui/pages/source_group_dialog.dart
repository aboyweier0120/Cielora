import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../sources/plugin_manifest.dart';
import '../../sources/source_flavor.dart';
import '../../sources/source_probe.dart';

/// 一组音源的「二级视图」——居中模态对话框。
///
/// 聚合卡在版面上只占一行，点「管理 N 个源」才把逐源清单浮起来：
/// 不推走下面的分组、不需要滚回原位，关掉即回到刚才的位置。
/// 单源卡也走同一个对话框（只有一个源时隐藏搜索与筛选行，只留一行 + 完成）。
class SourceGroupDialog extends StatefulWidget {
  const SourceGroupDialog({
    super.key,
    required this.title,
    required this.members,
    required this.flavors,
    required this.probes,
    required this.probing,
    required this.busy,
    required this.onToggle,
    required this.onProbe,
    required this.onDisableNonMusic,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final List<InstalledPlugin> members;
  final Map<String, SourceFlavorInfo> flavors;
  final Map<String, SourceProbe> probes;
  final Set<String> probing;
  final bool busy;
  final void Function(InstalledPlugin plugin, bool value) onToggle;
  final ValueChanged<InstalledPlugin> onProbe;
  final void Function(List<InstalledPlugin> nonMusic) onDisableNonMusic;

  @override
  State<SourceGroupDialog> createState() => _SourceGroupDialogState();
}

enum _Filter { all, music, nonMusic, failed }

class _SourceGroupDialogState extends State<SourceGroupDialog> {
  final TextEditingController _query = TextEditingController();
  _Filter _filter = _Filter.all;

  /// 对话框内的二次确认条（「全部关掉非音乐」不套第二层弹窗）。
  bool _confirmDisable = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  SourceFlavorInfo _flavorOf(InstalledPlugin plugin) =>
      widget.flavors[plugin.id] ??
      (flavor: SourceFlavor.music, reason: '', manual: false);

  bool _isNonMusic(InstalledPlugin plugin) =>
      _flavorOf(plugin).flavor == SourceFlavor.nonMusic;

  List<InstalledPlugin> get _nonMusic => widget.members
      .where((plugin) => _isNonMusic(plugin) && plugin.enabled)
      .toList();

  List<InstalledPlugin> _visible() {
    final keyword = _query.text.trim().toLowerCase();
    return widget.members.where((plugin) {
      if (_filter == _Filter.music && _isNonMusic(plugin)) return false;
      if (_filter == _Filter.nonMusic && !_isNonMusic(plugin)) return false;
      if (_filter == _Filter.failed &&
          widget.probes[plugin.id]?.light != SourceLight.red) {
        return false;
      }
      if (keyword.isEmpty) return true;
      return plugin.manifest.name.toLowerCase().contains(keyword) ||
          plugin.manifest.id.toLowerCase().contains(keyword);
    }).toList();
  }

  String _stats() {
    final green = widget.members
        .where((p) => widget.probes[p.id]?.light == SourceLight.green)
        .length;
    final red = widget.members
        .where((p) => widget.probes[p.id]?.light == SourceLight.red)
        .length;
    final untested = widget.members.length - green - red;
    final enabled = widget.members.where((p) => p.enabled).length;
    return '$green 有结果 · $untested 没测 · $red 失败 · $enabled 启用';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final media = MediaQuery.sizeOf(context);
    final single = widget.members.length <= 1;
    final rows = _visible();
    final maxHeight = math.min(640.0, media.height - 160);

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 720, maxHeight: maxHeight),
        child: Container(
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: .45),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _header(context),
              if (!single) ...[
                _tools(context),
                Divider(
                  height: 1,
                  color: colorScheme.outlineVariant.withValues(alpha: .30),
                ),
              ] else
                Divider(
                  height: 1,
                  color: colorScheme.outlineVariant.withValues(alpha: .30),
                ),
              Flexible(
                child: rows.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
                        child: Text(
                          '这个筛选下没有源，换个词或点「全部」。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: rows.length,
                        itemBuilder: (context, index) => _row(
                          context,
                          rows[index],
                          index: index,
                        ),
                      ),
              ),
              Divider(
                height: 1,
                color: colorScheme.outlineVariant.withValues(alpha: .30),
              ),
              _footer(context, single: single),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final single = widget.members.length <= 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 8, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  single
                      ? (widget.subtitle ?? _stats())
                      : '${widget.members.length} 个源 · ${widget.subtitle ?? _stats()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '关闭',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _tools(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final counts = <(_Filter, String)>[
      (_Filter.all, '全部 ${widget.members.length}'),
      (
        _Filter.music,
        '音乐 ${widget.members.where((p) => !_isNonMusic(p)).length}',
      ),
      (
        _Filter.nonMusic,
        '非音乐 ${widget.members.where(_isNonMusic).length}',
      ),
      (
        _Filter.failed,
        '失败 ${widget.members.where((p) => widget.probes[p.id]?.light == SourceLight.red).length}',
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 16, 12),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 200,
            height: 30,
            child: TextField(
              controller: _query,
              style: const TextStyle(fontSize: 12.5),
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜源名',
                hintStyle: TextStyle(
                  fontSize: 12.5,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: .7),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        padding: EdgeInsets.zero,
                        iconSize: 15,
                        tooltip: '清空',
                        onPressed: () => setState(_query.clear),
                        icon: const Icon(Icons.close_rounded),
                      ),
                filled: true,
                fillColor: colorScheme.onSurface.withValues(alpha: .04),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(15),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const Spacer(),
          for (final item in counts) ...[
            _FilterChip(
              label: item.$2,
              selected: _filter == item.$1,
              onTap: () => setState(() => _filter = item.$1),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }

  Widget _row(BuildContext context, InstalledPlugin plugin, {required int index}) {
    final colorScheme = Theme.of(context).colorScheme;
    final flavor = _flavorOf(plugin);
    final nonMusic = flavor.flavor == SourceFlavor.nonMusic;
    final probe = widget.probes[plugin.id];
    final probing = widget.probing.contains(plugin.id);
    final manifest = plugin.manifest;
    final subParts = <String>[
      manifest.isLxScript ? '洛雪' : 'MF',
      'v${manifest.version}',
      if (manifest.qualities.isNotEmpty) '${manifest.qualities.length} 档音质',
      if (nonMusic && flavor.reason.isNotEmpty) flavor.reason,
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Container(
        decoration: BoxDecoration(
          color: index.isEven
              ? Colors.transparent
              : colorScheme.onSurface.withValues(alpha: .022),
          borderRadius: BorderRadius.circular(8),
        ),
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        child: Row(
          children: <Widget>[
            _LightDot(probe: probe),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          manifest.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: plugin.enabled
                                ? colorScheme.onSurface
                                : colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (nonMusic) ...[
                        const SizedBox(width: 6),
                        _Tag(text: '非音乐', color: const Color(0xFF9A6B00)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    plugin.enabled
                        ? subParts.join(' · ')
                        : '${subParts.join(' · ')} · 已关闭',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: colorScheme.onSurfaceVariant.withValues(alpha: .9),
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: widget.busy || probing ? null : () => widget.onProbe(plugin),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 30),
              ),
              child: Text(
                probing ? '检测中…' : '检测',
                style: const TextStyle(fontSize: 12),
              ),
            ),
            Transform.scale(
              scale: .78,
              child: Switch(
                value: plugin.enabled,
                onChanged: widget.busy
                    ? null
                    : (value) => widget.onToggle(plugin, value),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _footer(BuildContext context, {required bool single}) {
    final colorScheme = Theme.of(context).colorScheme;
    final rows = _visible();
    final nonMusic = _nonMusic;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (_confirmDisable) ...[
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(
                color: colorScheme.error.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '把这 ${nonMusic.length} 个非音乐源一起关掉？随时可以再打开。',
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _confirmDisable = false),
                    child: const Text('取消', style: TextStyle(fontSize: 12)),
                  ),
                  TextButton(
                    onPressed: () {
                      widget.onDisableNonMusic(nonMusic);
                      setState(() => _confirmDisable = false);
                    },
                    child: Text(
                      '关掉',
                      style: TextStyle(fontSize: 12, color: colorScheme.error),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: <Widget>[
              Text(
                single
                    ? '这一组的开关与检测都在这里，改完点「完成」。'
                    : '显示 ${rows.length} / ${widget.members.length} 个源',
                style: TextStyle(
                  fontSize: 11.5,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              if (!single && nonMusic.isNotEmpty) ...<Widget>[
                TextButton(
                  onPressed: widget.busy
                      ? null
                      : () => setState(() => _confirmDisable = true),
                  child: const Text(
                    '全部关掉非音乐',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                const SizedBox(width: 4),
              ],
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('完成'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? colorScheme.onSurface.withValues(alpha: .10)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: selected
                ? Colors.transparent
                : colorScheme.outlineVariant.withValues(alpha: .55),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected
                ? colorScheme.onSurface
                : colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _LightDot extends StatelessWidget {
  const _LightDot({required this.probe});

  final SourceProbe? probe;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final probe = this.probe;
    final color = switch (probe?.light) {
      SourceLight.green => const Color(0xFF22A06B),
      SourceLight.red => colorScheme.error,
      _ => colorScheme.onSurfaceVariant.withValues(alpha: .45),
    };
    final at = probe?.at;
    final message = probe == null
        ? '还没检测过，点「检测」跑一次'
        : '${at == null ? '' : '${at.month}/${at.day} '
                        '${at.hour.toString().padLeft(2, '0')}:'
                        '${at.minute.toString().padLeft(2, '0')} · '}'
              '${probe.reason}';
    return Tooltip(
      message: message,
      waitDuration: const Duration(milliseconds: 350),
      child: Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 10, height: 1.2, color: color),
      ),
    );
  }
}

/// 统一入口：页内所有「管理 N 个源 / 单源详情」都走这里。
Future<void> showSourceGroupDialog(
  BuildContext context, {
  required String title,
  required List<InstalledPlugin> members,
  required Map<String, SourceFlavorInfo> flavors,
  required Map<String, SourceProbe> probes,
  required Set<String> probing,
  required bool busy,
  required void Function(InstalledPlugin plugin, bool value) onToggle,
  required ValueChanged<InstalledPlugin> onProbe,
  required void Function(List<InstalledPlugin> nonMusic) onDisableNonMusic,
  String? subtitle,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: const Color(0x57101214),
    builder: (dialogContext) => SourceGroupDialog(
      title: title,
      subtitle: subtitle,
      members: members,
      flavors: flavors,
      probes: probes,
      probing: probing,
      busy: busy,
      onToggle: onToggle,
      onProbe: onProbe,
      onDisableNonMusic: onDisableNonMusic,
    ),
  );
}
