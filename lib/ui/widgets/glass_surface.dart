import 'package:flutter/material.dart';

/// 玻璃材料档位。
///
/// 整个窗口只有一种「材料」，靠档位调厚度，不再一个板块一套手调参数：
/// - [panel]：左栏、顶栏三块这类中等厚度的悬浮玻璃；
/// - [bar]：播放条，压在内容下沿、要更实、要能托住上面那条白线；
/// - [card]：内容卡（L3），实心保证可读，只吃到同一套「受光方向」，
///   不再自己画边框和阴影。
enum GlassWeight { panel, bar, card }

/// 一块玻璃：面 + 斜向高光带 + 内侧斜面 + 折射棱边 + 投影。
///
/// 全部按**一个光源**建模：光从左上来（135°），所以
/// 上/左内侧亮、下/右内侧暗，棱边在左上弧最亮、右下弧最沉。
/// 缺了「方向」这件事，玻璃就退回成一张半透明贴纸——这是之前最大的问题：
/// 白边一圈均匀、面是上下对称的竖直渐变，等于告诉眼睛「这里没有厚度」。
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 20,
    this.padding,
    this.weight = GlassWeight.panel,
    this.solidFill,
    this.lightDim = false,
    this.shadow = true,
    this.rim = true,
    this.rimColor,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final GlassWeight weight;

  /// 给了就实心铺（L3 内容卡），不给按 [weight] 走半透面。
  final Color? solidFill;

  /// 浅色主题的播放条：叠一层淡紫灰把面压暗，白线才站得住。
  final bool lightDim;

  /// 外投影。内容卡自己已有 [AppShadow] 那层，这里关掉避免叠两道。
  final bool shadow;

  /// 折射棱边。内容卡要换色时用 [rimColor] 指定，否则走默认方向性白边。
  final bool rim;

  /// 指定棱边颜色（此时只画一圈均匀细线，不画两条亮/沉弧）。
  final Color? rimColor;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return CustomPaint(
      painter: GlassSurfacePainter(
        radius: radius,
        weight: weight,
        dark: dark,
        solidFill: solidFill,
        lightDim: lightDim,
        shadow: shadow,
        rim: rim,
        rimColor: rimColor,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
      ),
    );
  }
}

/// L3 内容卡的表面：一块「实心亮面 + 上亮下暗 + 一圈细棱 + 落影」。
///
/// 之前内容区所有卡都是「同色叠 4.5% 的中性色 + 一圈边框」，浅色主题下
/// 卡比左栏还暗，整块内容区糊成一片。这里把方向反过来：
/// 浅色主题卡走“白面上浮”，比玻璃面板亮一档；深色主题卡比面板再暗一点，
/// 靠顶光和棱边读成一片压在玻璃上的实体。
BoxDecoration glassCardDecoration(
  BuildContext context, {
  bool hovered = false,
  double radius = 18,
  Color? fill,
}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  if (fill != null) {
    return BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: dark
            ? Colors.white.withValues(alpha: hovered ? .16 : .10)
            : Colors.black.withValues(alpha: hovered ? .12 : .07),
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: dark ? .22 : .06),
          blurRadius: hovered ? 22 : 14,
          offset: Offset(0, hovered ? 8 : 4),
        ),
      ],
    );
  }
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: dark
          ? [
              Colors.white.withValues(alpha: hovered ? .095 : .072),
              Colors.white.withValues(alpha: hovered ? .060 : .045),
            ]
          : [
              Colors.white.withValues(alpha: hovered ? .74 : .64),
              Colors.white.withValues(alpha: hovered ? .58 : .48),
            ],
    ),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: dark
          ? Colors.white.withValues(alpha: hovered ? .18 : .11)
          : Colors.white.withValues(alpha: hovered ? .95 : .80),
    ),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? .24 : .07),
        blurRadius: hovered ? 22 : 14,
        offset: Offset(0, hovered ? 8 : 4),
      ),
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? .10 : .04),
        blurRadius: 3,
        offset: const Offset(0, 1),
      ),
    ],
  );
}

/// 玻璃材料的实际笔触。公开只为离屏预览/截图测试能直接调。
class GlassSurfacePainter extends CustomPainter {
  const GlassSurfacePainter({
    required this.radius,
    required this.weight,
    required this.dark,
    this.solidFill,
    this.lightDim = false,
    this.shadow = true,
    this.rim = true,
    this.rimColor,
  });

  final double radius;
  final GlassWeight weight;
  final bool dark;
  final Color? solidFill;
  final bool lightDim;
  final bool shadow;
  final bool rim;
  final Color? rimColor;

  // ------------------------------------------------------------------ 数值
  double get _faceTop => switch (weight) {
    GlassWeight.panel => dark ? .120 : .42,
    GlassWeight.bar => dark ? .115 : .62,
    GlassWeight.card => dark ? .060 : .34,
  };

  double get _faceBottom => switch (weight) {
    GlassWeight.panel => dark ? .032 : .20,
    GlassWeight.bar => dark ? .050 : .36,
    GlassWeight.card => dark ? .020 : .16,
  };

  /// 斜向高光带：一条从左上扫到右下的软光，玻璃「反着环境」全靠它。
  double get _sheen => switch (weight) {
    GlassWeight.panel => dark ? .055 : .10,
    GlassWeight.bar => dark ? .055 : .09,
    GlassWeight.card => dark ? .045 : .09,
  };

  double get _bevelLight => switch (weight) {
    GlassWeight.panel => dark ? .20 : .34,
    GlassWeight.bar => dark ? .22 : .30,
    GlassWeight.card => dark ? .14 : .22,
  };

  double get _bevelSide => switch (weight) {
    GlassWeight.panel => dark ? .12 : .20,
    GlassWeight.bar => dark ? .13 : .18,
    GlassWeight.card => dark ? .09 : .14,
  };

  double get _bevelDark => switch (weight) {
    GlassWeight.panel => dark ? .10 : .06,
    GlassWeight.bar => dark ? .10 : .08,
    GlassWeight.card => dark ? .08 : .05,
  };

  double get _rimAlpha => switch (weight) {
    GlassWeight.panel => dark ? .18 : .40,
    GlassWeight.bar => dark ? .16 : .30,
    GlassWeight.card => dark ? .10 : .24,
  };

  double get _bevelWidth => weight == GlassWeight.card ? 2.0 : 3.2;

  // ------------------------------------------------------------------ 绘制
  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final outer = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(outer.deflate(.5), Radius.circular(radius));
    final path = Path()..addRRect(rrect);
    canvas.save();

    // ① 投影：一近一远。只画在面外，先落下去，面才「离开」底色浮起来。
    if (shadow) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(outer.deflate(2), Radius.circular(radius)),
        Paint()
          ..color = Colors.black.withValues(alpha: dark ? .18 : .05)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          outer.deflate(1.5).translate(0, 3),
          Radius.circular(radius),
        ),
        Paint()
          ..color = Colors.black.withValues(alpha: dark ? .08 : .03)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }

    // ② 面：上亮下暗的竖直梯度；实心卡直接铺自己的底色。
    if (solidFill != null) {
      canvas.drawRRect(rrect, Paint()..color = solidFill!);
    } else {
      canvas.drawRRect(
        rrect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: _faceTop),
              Colors.white.withValues(alpha: _faceBottom),
            ],
          ).createShader(outer),
      );
    }
    // 浅色播放条：叠一层淡紫灰压暗。不是不透明色块——墙纸仍要透出来。
    if (lightDim) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFF4A4468).withValues(alpha: .34),
              const Color(0xFF3B3655).withValues(alpha: .44),
            ],
          ).createShader(outer),
      );
    }

    canvas.clipPath(path);

    // ③ 受光带：高的板块走「斜向一条」（像一道天光斜扫过去），
    // 矮的横条走「左亮右暗」（横条上的对角线和水平差不多，
    // 斜带只会糊成一层均匀的雾）。
    final strip = size.height <= 88;
    canvas.drawRect(
      outer,
      Paint()
        ..shader =
            (strip
                    ? LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          Colors.white.withValues(alpha: _sheen * 1.25),
                          Colors.white.withValues(alpha: _sheen * .45),
                          Colors.black.withValues(alpha: _sheen * .7),
                        ],
                        stops: const [0, .38, 1],
                      )
                    : LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.white.withValues(alpha: 0),
                          Colors.white.withValues(alpha: _sheen),
                          Colors.white.withValues(alpha: 0),
                        ],
                        stops: const [.16, .44, .78],
                      ))
                .createShader(outer),
    );

    // ④ 内侧斜面：上、左吃光变亮，下、右背光变暗。厚度感主要靠这四道。
    final bw = _bevelWidth;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, bw),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: _bevelLight),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, bw)),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, bw, size.height),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Colors.white.withValues(alpha: _bevelSide),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTWH(0, 0, bw, size.height)),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - bw, size.width, bw),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Colors.black.withValues(alpha: _bevelDark),
            Colors.black.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTWH(0, size.height - bw, size.width, bw)),
    );
    canvas.drawRect(
      Rect.fromLTWH(size.width - bw, 0, bw, size.height),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerRight,
          end: Alignment.centerLeft,
          colors: [
            Colors.black.withValues(alpha: _bevelDark * .7),
            Colors.black.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTWH(size.width - bw, 0, bw, size.height)),
    );

    // ⑤ 折射棱边：一圈发丝线，左上弧最亮、右下弧最沉。
    if (rim) {
      if (rimColor != null) {
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = rimColor!,
        );
      } else {
        // 棱边不是一圈一样亮：光从左上进来，左上那截被照得最亮，
        // 右下那截只剩一点反光。做法是「细线打底 + 上边与左边提亮
        // + 左上角补一段圆弧 + 右下角压一段弧」，不能用整块椭圆的
        // drawArc（半径会变成 min(w,h)/2，画出巨大的白弧）。
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            // 浅色主题下玻璃的轮廓是「比面略深的一道」，不是白线：
            // 白面白线等于没有轮廓，这也是之前浅色整窗糊成一片的主因。
            ..color = dark
                ? Colors.white.withValues(alpha: _rimAlpha)
                : Colors.black.withValues(alpha: .10),
        );
        final bright = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white.withValues(
            alpha: (_rimAlpha * 2.4).clamp(0, .72),
          );
        final side = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = Colors.white.withValues(
            alpha: (_rimAlpha * 1.9).clamp(0, .62),
          );
        final dim = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Colors.white.withValues(alpha: _rimAlpha * .45);
        final r = radius;
        final isBar = weight == GlassWeight.bar;
        // 上沿不是一条「从头到尾一样亮」的白线：天光从左上斜进来，
        // 最亮的一点落在左端 30% 处，往右淡成一层薄光。
        final topLight = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Colors.white.withValues(alpha: (_rimAlpha * 1.5).clamp(0, .5)),
            Colors.white.withValues(alpha: (_rimAlpha * 2.6).clamp(0, .78)),
            Colors.white.withValues(alpha: (_rimAlpha * 1.1).clamp(0, .42)),
          ],
          stops: const [0, .3, 1],
        ).createShader(Rect.fromLTWH(0, 0, size.width, 2.6));
        final topPaint = Paint()
          ..shader = topLight
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, .6);
        if (!isBar) {
          // 上边整条 + 左上圆弧：玻璃被天光照到的那一截
          canvas.drawRect(Rect.fromLTWH(r, 0, size.width - 2 * r, 2.4), topPaint);
          canvas.drawArc(
            Rect.fromCircle(center: Offset(r, r), radius: r - 1),
            3.1416,
            1.5708,
            false,
            bright,
          );
        } else {
          // 播放条上沿是进度轨，不能被一条常亮白线盖住；
          // 只留左端那段圆弧，让「光从左上进来」这件事还在。
          canvas.drawArc(
            Rect.fromCircle(center: Offset(r, r), radius: r - 1),
            3.1416,
            1.05,
            false,
            bright,
          );
        }
        // 左边一段
        canvas.drawLine(Offset(1, r), Offset(1, size.height - r), side);
        // 下沿压一道暗线把体积收住：光从上面来，底边只能是最沉的那条。
        canvas.drawRect(
          Rect.fromLTWH(r, size.height - 2.2, size.width - 2 * r, 1.6),
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                Colors.black.withValues(alpha: _rimAlpha * .55),
                Colors.black.withValues(alpha: _rimAlpha * .85),
                Colors.black.withValues(alpha: _rimAlpha * .45),
              ],
              stops: const [0, .72, 1],
            ).createShader(
              Rect.fromLTWH(r, size.height - 2.2, size.width - 2 * r, 1.6),
            ),
        );
        // 右下圆弧：只剩一点点反光
        canvas.drawArc(
          Rect.fromCircle(
            center: Offset(size.width - r, size.height - r),
            radius: r - .5,
          ),
          0,
          1.4708,
          false,
          dim,
        );
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant GlassSurfacePainter old) =>
      old.radius != radius ||
      old.weight != weight ||
      old.dark != dark ||
      old.solidFill != solidFill ||
      old.lightDim != lightDim ||
      old.shadow != shadow ||
      old.rim != rim ||
      old.rimColor != rimColor;
}
