import 'dart:ui';

import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../design_tokens.dart';
import '../../controllers/theme_controller.dart';
import 'glass_surface.dart';

/// 全局中性背景：只叠"环境光"，**不再铺纯黑/纯白底**。
///
/// 批 4 方案 B 改这里：以前这个组件自己刷一层 `#000000 / #FFFFFF`，
/// 把 main.dart 里那条精心配的色场整个盖住了——页底实测永远是中性灰，
/// 玻璃自然没东西可透。现在底交给 `CanvasBackdrop`，这里只补光团，
/// 而且光团从"白/黑柔光"换成蓝紫系的彩色光（仍很淡），
/// 让左栏、播放条、弹层这些半透面后面有真颜色可吸。
class LiquidGlassBackground extends StatelessWidget {
  const LiquidGlassBackground({
    super.key,
    required this.child,
    this.showOrbs = true,
  });

  final Widget child;
  final bool showOrbs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final glass = context.glass;

    return DecoratedBox(
      // 底一律交给 main.dart 的 CanvasBackdrop（色场 + 环境光）。
      decoration: const BoxDecoration(color: Colors.transparent),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showOrbs && ThemeController.instance.liquidGlassEnabled)
            RepaintBoundary(
              child: IgnorePointer(
                child: _GlassAmbience(isDark: isDark, glass: glass),
              ),
            ),
          child,
        ],
      ),
    );
  }
}

/// 柔光氛围层：几个大半径径向渐变，静止时也像有光在玻璃后面。
class _GlassAmbience extends StatelessWidget {
  const _GlassAmbience({required this.isDark, required this.glass});

  final bool isDark;
  final AppGlassTheme glass;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _AmbiencePainter(isDark: isDark),
      size: Size.infinite,
    );
  }
}

class _AmbiencePainter extends CustomPainter {
  const _AmbiencePainter({required this.isDark});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    void blob(Offset center, double radius, Color color, double alpha) {
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: alpha),
            color.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    // 三团光：冷蓝左上、微紫右上、淡蓝紫底部，构成对角线的体积感。
    // 深色比浅色更收一点，避免在近黑底上发脏。
    final cool = isDark ? const Color(0xFF4B74D8) : const Color(0xFFBBD4FF);
    final warm = isDark ? const Color(0xFF8A5BD6) : const Color(0xFFE3D3FF);
    blob(Offset(w * .12, -h * .1), w * .75, cool, isDark ? .12 : .55);
    blob(Offset(w * .95, h * .28), w * .55, warm, isDark ? .09 : .38);
    blob(Offset(w * .35, h * 1.02), w * .8, cool, isDark ? .07 : .30);
  }

  @override
  bool shouldRepaint(covariant _AmbiencePainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}

/// 全局通用的液态玻璃卡片容器组件。
/// 采用原生 GPU 高斯模糊 + 物理菲涅尔微光高光边框 + 触控弹性。
/// 彻底杜绝滑动过头时的 Shader 越界采样黑块与色彩脏斑。
class LiquidGlassCard extends StatefulWidget {
  const LiquidGlassCard({
    super.key,
    required this.child,
    this.borderRadius = AppRadius.xl,
    this.padding,
    this.margin,
    this.width,
    this.height,
    this.onTap,
    this.enableTouchFlex = true,
    this.backgroundColor,
    this.borderColor,
    this.blurSigma = 0.0,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double? width;
  final double? height;
  final VoidCallback? onTap;
  final bool enableTouchFlex;
  final Color? backgroundColor;
  final Color? borderColor;
  final double blurSigma;

  @override
  State<LiquidGlassCard> createState() => _LiquidGlassCardState();
}

class _LiquidGlassCardState extends State<LiquidGlassCard> {
  bool _isPressed = false;

  /// 桌面端鼠标悬停：只做极轻的放大 + 边框提亮，模仿玻璃被「托起」的感觉。
  bool _isHovered = false;

  void _handleTapDown(TapDownDetails _) {
    if (widget.enableTouchFlex && widget.onTap != null) {
      setState(() => _isPressed = true);
    }
  }

  void _handleTapUp(TapUpDetails _) {
    if (widget.enableTouchFlex && widget.onTap != null) {
      setState(() => _isPressed = false);
    }
  }

  void _handleTapCancel() {
    if (widget.enableTouchFlex && widget.onTap != null) {
      setState(() => _isPressed = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hovered = _isHovered && widget.onTap != null;

    Widget cardBody = Container(
      width: widget.width,
      height: widget.height,
      padding: widget.padding ?? const EdgeInsets.all(AppSpacing.md),
      child: widget.child,
    );

    if (widget.onTap != null) {
      cardBody = Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          onTap: widget.onTap,
          splashColor: colorScheme.primary.withValues(alpha: .12),
          highlightColor: colorScheme.primary.withValues(alpha: .06),
          child: cardBody,
        ),
      );
    }

    final isLiquidGlass = ThemeController.instance.liquidGlassEnabled;
    final hasBlur = isLiquidGlass && widget.blurSigma > 0;

    // 材料统一：不自己拼「底色 + 顶部高光 + 1px 亮边」，
    // 直接走 GlassSurface 那一套（方向性棱边 + 上左软受光 + 落影）。
    // 以前这里是一圈亮度均匀的 1px 边，和外壳玻璃不是同一种东西。
    Widget innerContent = cardBody;
    if (hasBlur) {
      innerContent = BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: widget.blurSigma,
          sigmaY: widget.blurSigma,
        ),
        child: innerContent,
      );
    }

    final surface = GlassSurface(
      radius: widget.borderRadius,
      weight: GlassWeight.card,
      solidFill: widget.backgroundColor,
      rimColor: widget.borderColor,
      child: innerContent,
    );

    Widget glassSurface = Container(margin: widget.margin, child: surface);

    if (widget.enableTouchFlex && widget.onTap != null) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: GestureDetector(
          onTapDown: _handleTapDown,
          onTapUp: _handleTapUp,
          onTapCancel: _handleTapCancel,
          behavior: HitTestBehavior.translucent,
          child: AnimatedScale(
            scale: _isPressed ? 0.982 : 1.0,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            // 批 3：hover 只上移 2px，不放大。放大是"变胖"，上移才是"被托起"。
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: hovered ? -2 : 0),
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              builder: (context, dy, child) =>
                  Transform.translate(offset: Offset(0, dy), child: child),
              child: glassSurface,
            ),
          ),
        ),
      );
    }

    return glassSurface;
  }
}

/// 可点卡片的悬停抬起：整块上移 2px、160ms easeOut，不放大。
///
/// 「放大」是变胖，「上移」才是被托起来——这是批 3 定下的口径。
/// 只给卡片级的大块用；列表行不位移，只换底色。
///
/// 需要悬停时顺带改阴影/边框的，用 [builder] 而不是 [child]，
/// 它会拿到当前是否悬停。
class HoverLift extends StatefulWidget {
  const HoverLift({
    super.key,
    this.child,
    this.builder,
    this.dy = 2,
    this.enabled = true,
    this.onHoverChanged,
  }) : assert(child != null || builder != null, 'child 和 builder 至少给一个');

  /// 内容。[builder] 为 null 时用它。
  final Widget? child;

  /// 拿到 hovered 后自己重建内容（想改阴影、边框亮度时用）。
  final Widget Function(BuildContext context, bool hovered)? builder;

  /// 上移多少像素。
  final double dy;

  final bool enabled;
  final ValueChanged<bool>? onHoverChanged;

  @override
  State<HoverLift> createState() => _HoverLiftState();
}

class _HoverLiftState extends State<HoverLift> {
  bool _hovered = false;

  void _setHovered(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
    widget.onHoverChanged?.call(value);
  }

  Widget _content(BuildContext context, bool hovered) =>
      widget.builder?.call(context, hovered) ?? widget.child!;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return _content(context, false);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => _setHovered(true),
      onExit: (_) => _setHovered(false),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: _hovered ? -widget.dy : 0),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        builder: (context, offsetY, _) => Transform.translate(
          offset: Offset(0, offsetY),
          child: _content(context, _hovered),
        ),
      ),
    );
  }
}

/// 全局通用的液态玻璃胶囊按钮/标签组件（Stadium/Pill 形态）。
class LiquidGlassCapsule extends StatefulWidget {
  const LiquidGlassCapsule({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    this.margin,
    this.onTap,
    this.isActive = false,
    this.activeColor,
    this.blurSigma = 0.0,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final VoidCallback? onTap;
  final bool isActive;
  final Color? activeColor;
  final double blurSigma;

  @override
  State<LiquidGlassCapsule> createState() => _LiquidGlassCapsuleState();
}

class _LiquidGlassCapsuleState extends State<LiquidGlassCapsule> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final effectiveActiveColor = widget.activeColor ?? colorScheme.primary;

    final effectiveBgColor = widget.isActive
        ? effectiveActiveColor.withValues(alpha: isDark ? .20 : .11)
        : colorScheme.surfaceContainerLow;

    Widget content = Padding(padding: widget.padding, child: widget.child);

    if (widget.onTap != null) {
      content = Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(100),
          onTap: widget.onTap,
          splashColor: effectiveActiveColor.withValues(alpha: .15),
          highlightColor: effectiveActiveColor.withValues(alpha: .08),
          child: content,
        ),
      );
    }

    final isLiquidGlass = ThemeController.instance.liquidGlassEnabled;
    final hasBlur = isLiquidGlass && widget.blurSigma > 0;

    // 胶囊也走同一套玻璃材料：选中态给一层半透色当"实心"，未选中完全透。
    // 以前是一圈颜色固定的 1px 边框，选中/未选中都像贴纸。
    Widget innerContent = content;
    if (hasBlur) {
      innerContent = BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: widget.blurSigma,
          sigmaY: widget.blurSigma,
        ),
        child: innerContent,
      );
    }

    final capsule = Container(
      margin: widget.margin,
      child: GlassSurface(
        radius: 100,
        weight: GlassWeight.card,
        solidFill: widget.isActive ? effectiveBgColor : null,
        rimColor: widget.isActive
            ? effectiveActiveColor.withValues(alpha: .52)
            : null,
        child: innerContent,
      ),
    );

    if (widget.onTap != null) {
      return GestureDetector(
        onTapDown: (_) => setState(() => _isPressed = true),
        onTapUp: (_) => setState(() => _isPressed = false),
        onTapCancel: () => setState(() => _isPressed = false),
        behavior: HitTestBehavior.translucent,
        child: AnimatedScale(
          scale: _isPressed ? 0.96 : 1.0,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: capsule,
        ),
      );
    }

    return capsule;
  }
}

/// 全局通用的液态玻璃列表行组件（LiquidGlassTile）。
class LiquidGlassTile extends StatelessWidget {
  const LiquidGlassTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.borderRadius = AppRadius.md,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final double borderRadius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return LiquidGlassCard(
      borderRadius: borderRadius,
      padding: padding,
      onTap: onTap,
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 12)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                title,
                if (subtitle != null) ...[const SizedBox(height: 3), subtitle!],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 10), trailing!],
        ],
      ),
    );
  }
}

/// 全局通用的液态玻璃底板面板（用于 BottomSheet、Dialog 等）。
class LiquidGlassSheetContainer extends StatelessWidget {
  const LiquidGlassSheetContainer({
    super.key,
    required this.child,
    this.borderRadius = AppRadius.xxl,
    this.padding,
    this.constraints,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final BoxConstraints? constraints;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // 弹层底板也从「不透明 surface + 一圈边框 + 20px 模糊」换成同款玻璃材料。
    // 之前是全场唯一一处 .94 不透明的面，一开弹层就和主界面不是一套。
    // 但弹层里是密排文字，面必须给够（78%），再配一层模糊当磨砂，
    // 否则底下的页面会透上来、字叠字。
    return Container(
      constraints: constraints,
      child: GlassSurface(
        radius: borderRadius,
        weight: GlassWeight.panel,
        solidFill: dark
            ? const Color(0xFF12151C).withValues(alpha: .80)
            : Colors.white.withValues(alpha: .80),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Padding(
            padding: padding ?? const EdgeInsets.all(AppSpacing.lg),
            child: child,
          ),
        ),
      ),
    );
  }
}
