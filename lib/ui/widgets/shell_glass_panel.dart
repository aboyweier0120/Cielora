import 'package:flutter/material.dart';

import '../layout/skeleton.dart';

/// 外壳级玻璃面：顶栏三块、左栏、播放条共用同一种「材料」。
///
/// 批 5 把整窗按 PS 图层拆成两层：
/// - L1 底色层：`CanvasBackdrop`（色场 + 环境光 + 极细颗粒），一整块，
///   不被任何板块切断；
/// - L2 板块层：就是这一块块玻璃，悬浮在底色上、四周留缝；
/// - L3 内容层：卡片实心，不上玻璃。
///
/// 材料配方（这是「有厚度」的全部来源，缺一项就退回成半透明贴纸）：
/// 1. 面：白 10%→3%（深）梯度，**上亮下暗**，不是均匀一层；
/// 2. 棱边：外圈 1px 白 12%（深）/ 55%（浅），只一道，不做厚白边；
/// 3. 内高光：顶部 12% 白从上灌下来，28% 处化开——玻璃厚度感靠它；
/// 4. 内暗边：底部 8% 黑压住，模拟光在厚底折射后变暗；
/// 5. 外阴影：黑 22% blur 18 下沉 6，让它真的离开底色浮起来。
///
/// 不给 BackdropFilter：底图是静态色场，背后没有内容在动，
/// 模糊只会白烧 GPU，深度感交给上面那五件套。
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
    final faceTop = dark ? (strong ? .105 : .085) : (strong ? .62 : .50);
    final faceBottom = dark ? (strong ? .045 : .030) : (strong ? .34 : .22);
    final edge = dark ? .12 : .55;

    return Container(
      padding: padding,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: faceTop),
            Colors.white.withValues(alpha: faceBottom),
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: edge)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? .22 : .07),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      // 内高光 + 内暗边叠在玻璃面里层：不吃指针，也不改任何内容的颜色，
      // 只是在面内刷一层「从上往下变薄」的透明梯度。
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, .28, .82, 1],
          colors: [
            Colors.white.withValues(alpha: dark ? .12 : .40),
            Colors.white.withValues(alpha: 0),
            Colors.black.withValues(alpha: 0),
            Colors.black.withValues(alpha: dark ? .10 : .05),
          ],
        ),
      ),
      child: child,
    );
  }
}
