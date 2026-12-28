import 'package:flutter/material.dart';

import '../adaptive_layout.dart';

/// 选项行：一个值 + 主文案 + 可选副文案。
///
/// 设置页里所有「三选一 / 多选一」都走这一个模型，不再各写一套 ListTile。
class ChoiceOption<T> {
  const ChoiceOption({required this.value, required this.label, this.subtitle});

  final T value;
  final String label;
  final String? subtitle;
}

/// 设置项统一弹层。
///
/// 规则（2026-12-28 拍板）：
/// - **桌面宽屏**：居中模态对话框，宽 [maxWidth]，圆角 14，遮罩与音源二级一致；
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
        return Dialog(
          backgroundColor: scheme.surface,
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              maxHeight: MediaQuery.sizeOf(dialogContext).height * .8,
            ),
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
          ),
        );
      },
    );
  }

  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (sheetContext) {
      final scheme = Theme.of(sheetContext).colorScheme;
      final textTheme = Theme.of(sheetContext).textTheme;
      return SafeArea(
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
      );
    },
  );
}
