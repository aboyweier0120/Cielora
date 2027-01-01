import 'package:flutter/material.dart';

import '../layout/skeleton.dart';
import 'glass_surface.dart';

/// 外壳级玻璃面：顶栏三块、左栏、播放条共用同一种「材料」。
///
/// 整窗按 PS 图层拆成三层：
/// - L1 底色层：`CanvasBackdrop`（色场 + 环境光 + 极细颗粒），一整块，
///   不被任何板块切断；
/// - L2 板块层：就是这一块块玻璃，悬浮在底色上、四周留缝；
/// - L3 内容层：卡片实心，不上半透面，但吃同一套受光方向。
///
/// 具体笔触在 `GlassSurfacePainter`：面 + 斜向高光带 + 内侧斜面 +
/// 折射棱边 + 两层投影，光源统一在左上。这里只负责选档位：
/// 播放条这种「压在内容下沿、要更实一点」的走 [GlassWeight.bar]，
/// 其余走 [GlassWeight.panel]；浅色主题下播放条还要压暗一档
/// （进度画的是「光沿棱边推进」，底色接近纯白时白线画不出来）。
class ShellGlassPanel extends StatelessWidget {
  const ShellGlassPanel({
    super.key,
    required this.child,
    this.radius = LayoutSkeleton.railGlassRadius,
    this.padding,
    this.strong = false,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;

  /// 播放条这种「压在内容下沿、要更实一点」的玻璃用 strong。
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return GlassSurface(
      radius: radius,
      padding: padding,
      weight: strong ? GlassWeight.bar : GlassWeight.panel,
      lightDim: !dark && strong,
      child: child,
    );
  }
}
