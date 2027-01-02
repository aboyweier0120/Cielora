import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../adaptive_layout.dart';
import 'glass_surface.dart';

/// 选项行：一个值 + 主文案 + 可选副文案。
///
/// 设置页里所有「三选一 / 多选一」都走这一个模型，不再各写一套 ListTile。
class ChoiceOption<T> {
  const ChoiceOption({required this.value, required this.label, this.subtitle});

  final T value;
  final String label;
  final String? subtitle;
}

/// 桌面弹层的统一玻璃容器。
///
/// 2027-01-02 定稿：设置页里「点一行弹出来的东西」只有一种长相——
/// 14 圆角、`GlassSurface.panel`、78% 实底、18 sigma 磨砂、`0x57101214` 遮罩。
/// 材料与音源二级弹层（`source_group_dialog.dart`）同源；以前各处是
/// `Dialog(backgroundColor: scheme.surface)`，于是同一页里会出现白卡、
/// 深卡、底部面板三种板子，跟玻璃外壳割裂。
///
/// 新加弹层一律套这个壳，不要再自己写 [Dialog]。
class GlassDialogShell extends StatelessWidget {
  const GlassDialogShell({
    super.key,
    required this.child,
    this.maxWidth = 480,
    this.maxHeightFactor = .8,
  });

  final Widget child;
  final double maxWidth;
  final double maxHeightFactor;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth,
          maxHeight: MediaQuery.sizeOf(context).height * maxHeightFactor,
        ),
        child: GlassSurface(
          radius: 14,
          weight: GlassWeight.panel,
          // 弹层里全是密排文字，面给到 78%：既透出一点底下的页面，
          // 又不会字叠字。
          solidFill: isDark
              ? const Color(0xFF12151C).withValues(alpha: .78)
              : Colors.white.withValues(alpha: .78),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 设置项统一弹层。
///
/// 规则（2026-12-28 拍板，2027-01-02 材质统一）：
/// - **桌面宽屏**：居中玻璃模态框（[GlassDialogShell]）；
/// - **手机窄屏**：底部弹出面板（bottom sheet）——移动端选择项的标准形态。
///
/// 两种容器共用同一个 [builder]，内容只写一遍，避免「同样一件事两种长相」。
Future<T?> showAdaptiveChoice<T>({
  required BuildContext context,
  required String title,
  String? description,
  required Widget Function(
    BuildContext context,
    void Function([T? value]) close,
  )
  builder,
  double maxWidth = 480,
  bool showCancel = true,
  String cancelLabel = '取消',
}) {
  return _showAdaptivePanel<T>(
    context: context,
    title: title,
    description: description,
    maxWidth: maxWidth,
    showCancel: showCancel,
    cancelLabel: cancelLabel,
    builder: builder,
  );
}

/// 玻璃二次确认弹层。
///
/// 2027-01-02 拍板：不可恢复操作（清空历史、删除歌单…）的确认框也走玻璃壳。
/// 以前各处是系统 [AlertDialog]——白卡、直角阴影，和玻璃外壳完全两套语言。
///
/// 返回 true 表示用户确认。取消 / 点遮罩 / Esc 都是 false。
Future<bool> showGlassConfirm({
  required BuildContext context,
  required String title,
  String? message,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool danger = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierColor: const Color(0x57101214),
    builder: (dialogContext) {
      final scheme = Theme.of(dialogContext).colorScheme;
      final textTheme = Theme.of(dialogContext).textTheme;
      return GlassDialogShell(
        maxWidth: 420,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (message != null) ...[
                const SizedBox(height: 8),
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.55,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: Text(cancelLabel),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      backgroundColor: danger ? scheme.error : null,
                      foregroundColor: danger ? scheme.onError : null,
                    ),
                    child: Text(confirmLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
  return result == true;
}

/// 选项列表的便捷封装：内部按 [current] 打勾。
Future<T?> showChoiceDialog<T>({
  required BuildContext context,
  required String title,
  String? description,
  required List<ChoiceOption<T>> options,
  required T? current,
  String cancelLabel = '取消',
  double maxWidth = 480,
}) {
  return showAdaptiveChoice<T>(
    context: context,
    title: title,
    description: description,
    maxWidth: maxWidth,
    cancelLabel: cancelLabel,
    builder: (context, close) {
      final scheme = Theme.of(context).colorScheme;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final option in options)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              leading: Icon(
                option.value == current
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 20,
                color: option.value == current
                    ? scheme.primary
                    : scheme.onSurfaceVariant,
              ),
              title: Text(option.label),
              subtitle: option.subtitle == null
                  ? null
                  : Text(
                      option.subtitle!,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
              onTap: () => close(option.value),
            ),
        ],
      );
    },
  );
}

/// 不带选项的内部实现：决定容器，并把标题与取消按钮统一掉。
Future<T?> _showAdaptivePanel<T>({
  required BuildContext context,
  required String title,
  String? description,
  required Widget Function(
    BuildContext context,
    void Function([T? value]) close,
  )
  builder,
  required double maxWidth,
  required bool showCancel,
  required String cancelLabel,
}) {
  if (AdaptiveLayout.isDesktop) {
    return showDialog<T>(
      context: context,
      barrierColor: const Color(0x57101214),
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        final textTheme = Theme.of(dialogContext).textTheme;
        return GlassDialogShell(
          maxWidth: maxWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 10, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (description != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                  child: Text(
                    description,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.55,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: builder(
                    dialogContext,
                    ([value]) => Navigator.of(dialogContext).pop(value),
                  ),
                ),
              ),
              if (showCancel)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(),
                      child: Text(cancelLabel),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    // 窄屏底部面板同样走玻璃：底板透明，内容自己包一块 GlassSurface。
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x57101214),
    elevation: 0,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (sheetContext) {
      final scheme = Theme.of(sheetContext).colorScheme;
      final dark = Theme.of(sheetContext).brightness == Brightness.dark;
      final textTheme = Theme.of(sheetContext).textTheme;
      return GlassSurface(
        radius: 18,
        weight: GlassWeight.panel,
        solidFill: dark
            ? const Color(0xFF12151C).withValues(alpha: .86)
            : Colors.white.withValues(alpha: .86),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title,
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  if (description != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.55,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Flexible(
                    child: SingleChildScrollView(
                      child: builder(
                        sheetContext,
                        ([value]) => Navigator.of(sheetContext).pop(value),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// [AlertDialog] 的玻璃版：参数名与 AlertDialog 完全一致，只把底板换掉。
///
/// 2027-01-02 用户拍板「看着别扭的，全部换成玻璃弹层」后，全站剩余的
/// 系统 [AlertDialog]（白底 / 近实底、直角阴影、无磨砂）统一改成这个，
/// 材料与设置页弹层、歌曲右键菜单同源：14 圆角、78% 实底、18 sigma 磨砂。
class GlassAlertDialog extends StatelessWidget {
  const GlassAlertDialog({
    super.key,
    this.title,
    this.icon,
    this.content,
    this.actions = const <Widget>[],
    this.scrollable = false,
    this.maxWidth = 460,
  });

  final Widget? title;
  final Widget? icon;
  final Widget? content;
  final List<Widget> actions;

  /// 正文可能很长时置 true：正文区自己可滚，按钮固定在底部。
  final bool scrollable;

  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final dialogTheme = Theme.of(context).textTheme;
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (icon != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 0),
            child: IconTheme.merge(
              data: IconThemeData(
                size: 30,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              child: icon!,
            ),
          ),
        if (title != null)
          Padding(
            padding: EdgeInsets.fromLTRB(22, icon == null ? 20 : 12, 22, 0),
            child: DefaultTextStyle(
              style:
                  dialogTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ) ??
                  const TextStyle(),
              child: title!,
            ),
          ),
        if (content != null)
          Padding(
            padding: EdgeInsets.fromLTRB(22, title == null ? 20 : 10, 22, 0),
            child: DefaultTextStyle(
              style: TextStyle(
                fontSize: 13,
                height: 1.55,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              child: content!,
            ),
          ),
        if (actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                for (var i = 0; i < actions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  // 最后一个是主操作，保持「右实左虚」的习惯。
                  Theme(
                    data: Theme.of(context).copyWith(
                      textButtonTheme: TextButtonThemeData(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 38),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                      ),
                    ),
                    child: actions[i],
                  ),
                ],
              ],
            ),
          ),
      ],
    );
    return GlassDialogShell(
      maxWidth: maxWidth,
      child: scrollable ? SingleChildScrollView(child: body) : body,
    );
  }
}
