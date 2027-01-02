import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'glass_surface.dart';

/// 底部弹层的统一玻璃壳。
///
/// 2027-01-02 用户拍板「看着别扭的，全部换成玻璃弹层」：此前全站
/// [showModalBottomSheet] 都用 `backgroundColor: surface`，是一块近实底的
/// 硬卡，和设置页弹层、歌曲右键菜单的玻璃完全不是一套材料。这里把底板
/// 设成透明，内容自己包一块 [GlassSurface] + 18 sigma 磨砂，圆角 18 只留上沿。
///
/// 调用方只管给 content，拖拽把手、圆角裁剪、遮罩色、磨砂都由这里负责。
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  double maxHeightRatio = .88,
  Color? barrierColor,
}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    scrollControlDisabledMaxHeightRatio: maxHeightRatio,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: barrierColor ?? const Color(0x57101214),
    builder: (sheetContext) {
      final scheme = Theme.of(sheetContext).colorScheme;
      return GlassSurface(
        radius: 18,
        weight: GlassWeight.panel,
        shadow: false,
        solidFill: dark
            ? const Color(0xFF12151C).withValues(alpha: .86)
            : Colors.white.withValues(alpha: .86),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  color: scheme.onSurface.withValues(alpha: .18),
                ),
              ),
              Flexible(child: builder(sheetContext)),
            ],
          ),
        ),
      );
    },
  );
}
