import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'glass_surface.dart';

/// 浮在内容上的小菜单（右键 / 「⋯」共用）。
///
/// 没用 `showMenu`：Material 的 PopupMenu 行高 48、圆角与外边距都改不动，
/// 跟线稿（宽 220 · 行高 34 · 圆角 10 · 内边距 6 · 字号 13）差得明显。
enum CardMenuTone { normal, danger }

class CardMenuItem {
  const CardMenuItem({
    required this.id,
    required this.label,
    this.enabled = true,
    this.tone = CardMenuTone.normal,
    this.trailing,
  });

  final String id;
  final String label;
  final bool enabled;
  final CardMenuTone tone;

  /// 右侧的小字提示（例如「Enter」「开关」）。
  final String? trailing;
}

/// 在 [globalPosition] 处弹一个菜单，返回被点中的 item id；点外面 / Esc 返回 null。
/// [items] 里的 null 表示一条分隔线。
Future<String?> showCardContextMenu(
  BuildContext context, {
  required Offset globalPosition,
  required List<CardMenuItem?> items,
  double width = 220,
  double rowHeight = 34,
  double radius = 10,
  double padding = 6,
}) async {
  final overlay = Overlay.of(context, rootOverlay: true);
  final box = overlay.context.findRenderObject() as RenderBox?;
  final size = box?.size ?? MediaQuery.sizeOf(context);
  final origin = box?.localToGlobal(Offset.zero) ?? Offset.zero;
  final local = globalPosition - origin;

  const dividerHeight = 9.0;
  final rows = items.whereType<CardMenuItem>().length;
  final dividers = items.where((item) => item == null).length;
  final height = rows * rowHeight + dividers * dividerHeight + padding * 2;

  var left = local.dx;
  var top = local.dy;
  if (left + width > size.width - 8) left = size.width - width - 8;
  if (top + height > size.height - 8) top = size.height - height - 8;
  if (left < 8) left = 8;
  if (top < 8) top = 8;

  final completer = Completer<String?>();
  late final OverlayEntry entry;
  void close(String? value) {
    if (completer.isCompleted) return;
    if (entry.mounted) entry.remove();
    entry.dispose();
    completer.complete(value);
  }

  entry = OverlayEntry(
    builder: (context) => _MenuLayer(
      left: left,
      top: top,
      width: width,
      rowHeight: rowHeight,
      radius: radius,
      padding: padding,
      dividerHeight: dividerHeight,
      items: items,
      onClose: close,
    ),
  );
  overlay.insert(entry);
  return completer.future;
}

class _MenuLayer extends StatefulWidget {
  const _MenuLayer({
    required this.left,
    required this.top,
    required this.width,
    required this.rowHeight,
    required this.radius,
    required this.padding,
    required this.dividerHeight,
    required this.items,
    required this.onClose,
  });

  final double left;
  final double top;
  final double width;
  final double rowHeight;
  final double radius;
  final double padding;
  final double dividerHeight;
  final List<CardMenuItem?> items;
  final ValueChanged<String?> onClose;

  @override
  State<_MenuLayer> createState() => _MenuLayerState();
}

class _MenuLayerState extends State<_MenuLayer> {
  String? _hoverId;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      children: <Widget>[
        // 点空白处（左右键）关闭；不吃滚动，菜单期间页面仍可滚动。
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.onClose(null),
            onSecondaryTapDown: (_) => widget.onClose(null),
          ),
        ),
        Positioned(
          left: widget.left,
          top: widget.top,
          width: widget.width,
          child: CallbackShortcuts(
            bindings: <ShortcutActivator, VoidCallback>{
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  widget.onClose(null),
            },
            child: Focus(
              autofocus: true,
              child: Material(
                type: MaterialType.transparency,
                // 菜单挂在 Overlay 上，玻璃面板本身只有半透明填充、没有取景，
                // 压在深色页面上就退成一块死黑的方块（用户实机反馈「没做玻璃材质」）。
                // 这里补一层 BackdropFilter：把菜单背后的内容糊开再透上来，
                // 深色主题下也读得出「浮在内容上的一块玻璃」。
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(widget.radius),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: GlassSurface(
                      radius: widget.radius,
                      weight: GlassWeight.panel,
                      padding: EdgeInsets.all(widget.padding),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          for (final item in widget.items)
                            if (item == null)
                              _divider(scheme)
                            else
                              _row(scheme, item),
                        ],
                      ),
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

  Widget _divider(ColorScheme scheme) => Container(
    height: widget.dividerHeight,
    alignment: Alignment.center,
    child: Container(
      height: 1,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: scheme.outlineVariant.withValues(alpha: .85),
    ),
  );

  Widget _row(ColorScheme scheme, CardMenuItem item) {
    final hover = _hoverId == item.id && item.enabled;
    final color = !item.enabled
        ? scheme.onSurface.withValues(alpha: .35)
        : item.tone == CardMenuTone.danger
        ? scheme.error
        : scheme.onSurface;
    return MouseRegion(
      cursor: SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hoverId = item.id),
      onExit: (_) => setState(() {
        if (_hoverId == item.id) _hoverId = null;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: item.enabled ? () => widget.onClose(item.id) : null,
        child: Container(
          height: widget.rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: hover
                ? scheme.onSurface.withValues(alpha: .07)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: color),
                ),
              ),
              if (item.trailing != null) ...<Widget>[
                const SizedBox(width: 8),
                Text(
                  item.trailing!,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant.withValues(alpha: .8),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
