import 'package:flutter/material.dart';

import '../../config/app_config.dart';

/// 关闭窗口时用户的最终选择。
enum CloseAction { cancel, quit, tray }

class CloseConfirmResult {
  const CloseConfirmResult(this.action, {this.remember = false});

  final CloseAction action;

  /// 勾了「记住我的选择」，由调用方写进偏好。
  final bool remember;
}

/// 关闭确认弹窗：取消 / 关闭软件 / 最小化到托盘，可以记住这次的选择。
///
/// 样式跟软件本体的黑白语言保持一致：一枚中性圆角面板、一句话说清两种后果，
/// 主按钮永远是「最小化到托盘」——因为误关窗口导致的播放中断更让人恼火。
Future<CloseConfirmResult?> showCloseConfirmDialog(BuildContext context) {
  return showDialog<CloseConfirmResult>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) => const _CloseConfirmDialog(),
  );
}

class _CloseConfirmDialog extends StatefulWidget {
  const _CloseConfirmDialog();

  @override
  State<_CloseConfirmDialog> createState() => _CloseConfirmDialogState();
}

class _CloseConfirmDialogState extends State<_CloseConfirmDialog> {
  bool _remember = false;

  void _finish(CloseAction action) {
    Navigator.of(context).pop(CloseConfirmResult(action, remember: _remember));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Dialog(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 18,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '关闭 ${AppConfig.appName}',
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                  fontSize: 17,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '关闭后会停止当前播放',
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              Divider(
                height: 1,
                color: scheme.onSurface.withValues(alpha: 0.08),
              ),
              const SizedBox(height: 14),
              Text(
                '你可以直接关闭软件，也可以最小化到托盘，让 ${AppConfig.appName} 继续在后台播放。',
                style: textTheme.bodyMedium?.copyWith(height: 1.6),
              ),
              const SizedBox(height: 14),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(() => _remember = !_remember),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 20,
                        height: 20,
                        child: Checkbox(
                          value: _remember,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onChanged: (value) =>
                              setState(() => _remember = value ?? false),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '记住我的选择',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => _finish(CloseAction.cancel),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    onPressed: () => _finish(CloseAction.quit),
                    style: TextButton.styleFrom(
                      foregroundColor: scheme.error,
                    ),
                    child: const Text('关闭软件'),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: () => _finish(CloseAction.tray),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                    ),
                    child: const Text('最小化到托盘'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
