import 'dart:math';

import 'package:flutter/material.dart';

import '../design_tokens.dart';

/// 窗口底：135° 方向性色场 + 两团极淡的环境色光。
///
/// 批 4 方案 B 的地基。之前页底是「浅 #FCFDFF → #EDF1F9 / 深 #0A0B0F → #161922」
/// 几乎无彩的灰阶渐变，结果是：**玻璃没有东西可透**，左栏、播放条、弹层这些
/// 半透面后面永远是一块差不多的灰，模糊多少都像一块浅一点的灰板。
///
/// 现在换成「冷蓝 → 微紫」的方向性色场，再叠两团很淡的色光当"背景内容"：
/// - 左下冷蓝：让左栏和播放条左侧透出冷调；
/// - 右上微紫：让顶栏右侧和弹层边缘透出暖调。
///
/// 浓度上限：深色 .20/.16，浅色 .55/.38 —— 再高就不是"氛围"而是"彩色海报"了
/// （规范里那条「不许铺浓彩」）。
class CanvasBackdrop extends StatelessWidget {
  const CanvasBackdrop({super.key, required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final base = isDark
        ? AppGradient.canvasDark
        : AppGradient.canvasLight;

    return Stack(
      key: const ValueKey('app-canvas-gradient'),
      fit: StackFit.expand,
      children: [
        DecoratedBox(decoration: BoxDecoration(gradient: base)),
        // 批 5：光场只有一个光源，落在整窗上，不从任何板块里发。
        //
        // 上一版把主光场挂在「每日推荐」卡的 boxShadow 上，结果是那团光
        // 只围着一张卡、到导航栏边界就断——一眼就看得出是画的。
        // 现在全部铺在底色层（L1），上面三块玻璃各自透自己的那一截：
        // ① 主光：左上，收得比以前紧，才像一盏灯而不是一片雾；
        // ② 斜向光束：再加一条从左上扫到右下的白，全窗统一「光从哪来」。
        //    没有这一条，三团圆光各自为政，读起来像印刷渐变；有了它，
        //    每块玻璃左上的棱、上沿的软光带和背景光就落在同一条方向上。
        // ③ 副光：右下偏弱的一团紫，当反弹光用，不能和主光一样重；
        // ④ 底光：底部一条，把播放条那一带的玻璃托起来。
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: const Alignment(-1, -1),
                end: const Alignment(.55, .75),
                colors: [
                  Colors.white.withValues(alpha: isDark ? .050 : .34),
                  Colors.white.withValues(alpha: isDark ? .020 : .14),
                  Colors.white.withValues(alpha: 0),
                ],
                stops: const [0, .28, .72],
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-.78, -.95),
                radius: 1.18,
                colors: [
                  (isDark ? const Color(0xFF3E6BD0) : const Color(0xFF8FB4FF))
                      .withValues(alpha: isDark ? .44 : .85),
                  // 收尾必须用「同色 + alpha 0」，不能用 0x00000000：
                  // 渐变是在非预乘空间插值的，收到透明黑会把中段整片压暗，
                  // 浅色主题的底就是这么被压成灰蓝的。
                  (isDark ? const Color(0xFF3E6BD0) : const Color(0xFF8FB4FF))
                      .withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(.72, .18),
                radius: 1.02,
                colors: [
                  (isDark ? const Color(0xFF7B4BC4) : const Color(0xFFCFAEFF))
                      .withValues(alpha: isDark ? .20 : .38),
                  (isDark ? const Color(0xFF7B4BC4) : const Color(0xFFCFAEFF))
                      .withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(.85, 1.05),
                radius: .98,
                colors: [
                  (isDark ? const Color(0xFF4A3F8C) : const Color(0xFFB7C8FF))
                      .withValues(alpha: isDark ? .26 : .50),
                  (isDark ? const Color(0xFF4A3F8C) : const Color(0xFFB7C8FF))
                      .withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
        // 极细颗粒：一是压掉大面积渐变在 Windows 上的色带，
        // 二是让上面那几块玻璃真的有「一层材质」可透（纯渐变太干净，
        // 玻璃压上去会觉得底下什么都没有）。3% 的白点，静止看不出来。
        IgnorePointer(
          child: CustomPaint(
            painter: _GrainPainter(isDark: isDark),
            size: Size.infinite,
          ),
        ),
      ],
    );
  }
}

/// 颗粒层：固定种子的稀疏白点，扫一遍就不变，不参与每帧重绘。
/// 只在主题切换时重画一次。
class _GrainPainter extends CustomPainter {
  const _GrainPainter({required this.isDark});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: isDark ? .022 : .030);
    final random = Random(20260101);
    final count = (size.width * size.height / 900).round().clamp(200, 6000);
    for (var i = 0; i < count; i++) {
      final dx = random.nextDouble() * size.width;
      final dy = random.nextDouble() * size.height;
      canvas.drawRect(Rect.fromLTWH(dx, dy, 1, 1), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GrainPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}
