import 'package:flutter/material.dart';

/// 应用内的矢量品牌标。
///
/// 原来的左栏 logo 用的是深炭底 1024 位图，放到白色主题里就是一个黑疙瘩，
/// 和周围的浅灰、白玻璃都不搭。这里改成随主题取墨色的矢量标：
/// 浅色主题用近黑描边、深色主题用纯白描边，边缘始终是干净的 1px 弧线，
/// 也省掉了位图缩放带来的模糊。
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 40, this.color});

  final double size;

  /// 留空时跟随主题：浅色取 onSurface，深色取纯白。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = color ?? scheme.onSurface;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _BrandMarkPainter(ink: ink)),
    );
  }
}

class _BrandMarkPainter extends CustomPainter {
  const _BrandMarkPainter({required this.ink});

  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2;

    // 底盘：几乎不可见的墨色填充，只用来在纯白背景上托住描边。
    canvas.drawCircle(
      center,
      radius - size.width * .02,
      Paint()..color = ink.withValues(alpha: .05),
    );

    // 外圈：主描边。
    canvas.drawCircle(
      center,
      radius - size.width * .06,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * .055
        ..color = ink.withValues(alpha: .92),
    );

    // 内圈：弱化的第二层，制造玻璃感。
    canvas.drawCircle(
      center,
      radius * .60,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * .032
        ..color = ink.withValues(alpha: .30),
    );

    // 音波竖条：五根等差高度的圆头竖线，居中排布。
    const heights = <double>[.34, .58, .86, .58, .34];
    final barWidth = size.width * .072;
    final gap = size.width * .052;
    final totalWidth = heights.length * barWidth + (heights.length - 1) * gap;
    final maxBarHeight = radius * .78;
    var left = center.dx - totalWidth / 2;
    final paint = Paint()..color = ink.withValues(alpha: .90);

    for (final factor in heights) {
      final height = maxBarHeight * factor;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          left,
          center.dy - height / 2,
          barWidth,
          height,
        ),
        Radius.circular(barWidth / 2),
      );
      canvas.drawRRect(rect, paint);
      left += barWidth + gap;
    }
  }

  @override
  bool shouldRepaint(_BrandMarkPainter oldDelegate) => oldDelegate.ink != ink;
}
