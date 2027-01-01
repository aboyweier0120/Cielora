import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design_tokens.dart';

/// 液态玻璃视觉 token。
///
/// 黑白双套主题共用同一套「玻璃」参数，只是明暗两套的填充与描边亮度不同，
/// 这样页面里调用 [glassFillOf] 之类的工具函数时，不需要再判断明暗。
@immutable
class AppGlassTheme extends ThemeExtension<AppGlassTheme> {
  const AppGlassTheme({
    required this.fill,
    required this.fillStrong,
    required this.border,
    required this.highlight,
    required this.shadow,
    required this.blurSigma,
  });

  /// 玻璃基底（叠在模糊层之上），半透明。
  final Color fill;

  /// 更实的玻璃基底，用于悬浮播放条、侧栏这类需要压住底层内容的容器。
  final Color fillStrong;

  /// 玻璃边缘描边（菲涅尔高光的一侧）。
  final Color border;

  /// 顶部内高光，模拟玻璃折射出的亮边。
  final Color highlight;

  final Color shadow;

  /// 默认高斯模糊半径。
  final double blurSigma;

  @override
  AppGlassTheme copyWith({
    Color? fill,
    Color? fillStrong,
    Color? border,
    Color? highlight,
    Color? shadow,
    double? blurSigma,
  }) {
    return AppGlassTheme(
      fill: fill ?? this.fill,
      fillStrong: fillStrong ?? this.fillStrong,
      border: border ?? this.border,
      highlight: highlight ?? this.highlight,
      shadow: shadow ?? this.shadow,
      blurSigma: blurSigma ?? this.blurSigma,
    );
  }

  @override
  AppGlassTheme lerp(covariant AppGlassTheme? other, double t) {
    if (other == null) return this;
    return AppGlassTheme(
      fill: Color.lerp(fill, other.fill, t)!,
      fillStrong: Color.lerp(fillStrong, other.fillStrong, t)!,
      border: Color.lerp(border, other.border, t)!,
      highlight: Color.lerp(highlight, other.highlight, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      blurSigma: lerpDouble(blurSigma, other.blurSigma, t)!,
    );
  }
}

extension AppGlassThemeX on BuildContext {
  AppGlassTheme get glass =>
      Theme.of(this).extension<AppGlassTheme>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? AppTheme.darkGlass
          : AppTheme.lightGlass);
}

/// Cielora 的全局视觉基线。
///
/// 默认采用**黑白双套配色**：深色是纯黑底 + 白色主色，浅色是纯白底 + 黑色主色，
/// 配合液态玻璃（Liquid Glass）的玻璃层、细描边与顶部高光。
/// 用户若在个性化里另选强调色，则黑白中性色保持不变，只把该色作为 accent 注入。
class AppTheme {
  static const blue = Color(0xFF2B6DE5);
  static const musicRed = Color(0xFFFF2D55);

  /// 黑白模式的哨兵种子色：seed 等于它时不注入任何彩色强调色。
  static const monochromeSeed = Color(0xFF0A0A0B);

  /// 深色（夜间）主题的玻璃参数。
  static const darkGlass = AppGlassTheme(
    fill: Color(0xB30F1012),
    fillStrong: Color(0xE6141517),
    border: Color(0x13FFFFFF),
    highlight: Color(0x1FFFFFFF),
    shadow: Color(0x66000000),
    // 批 2：干净层一律不模糊。这里只保留给「雾层」组件（弹层/播放详情底板）
    // 显式传值时参考，主题不再把 22/24 当默认值往内容卡上抹。
    blurSigma: 0,
  );

  /// 浅色（白天）主题的玻璃参数。
  static const lightGlass = AppGlassTheme(
    fill: Color(0xB8FFFFFF),
    fillStrong: Color(0xEDFFFFFF),
    border: Color(0x0D000000),
    highlight: Color(0xCCFFFFFF),
    shadow: Color(0x1A000000),
    // 同上：干净层不模糊，白天的内容卡靠不透明底色 + 1px 亮边立住。
    blurSigma: 0,
  );

  /// 全局界面字体：拉丁与中文都随应用打包。
  /// - 拉丁/数字：Inter（OFL-1.1）
  /// - 中文：未来荧黑 Glow Sans SC（OFL-1.1，三档静态字重 400/500/700）
  /// 两者都是 OFL，可商用、可修改、可子集、不可撤销、无需署名，
  /// 这样三端字形一致，不再各吃一套系统字体。
  static const fontFamily = 'GlowSansSC';

  /// 缺字与极少数符号的兜底链：子集之外的生僻字回落系统字体，避免出现豆腐块。
  static const fontFamilyFallback = <String>[
    'Inter',
    'Microsoft YaHei UI', // Windows
    'Microsoft YaHei',
    'PingFang SC', // macOS / iOS
    'Hiragino Sans GB',
    'Noto Sans CJK SC', // Linux / Android
    'Noto Sans SC',
    'Source Han Sans SC',
    'WenQuanYi Micro Hei',
    'sans-serif',
  ];

  static ThemeData light({
    Color? seedColor,
    bool transparentBackground = false,
  }) {
    return _theme(
      Brightness.light,
      seedColor: seedColor ?? monochromeSeed,
      transparentBackground: transparentBackground,
    );
  }

  static ThemeData dark({
    Color? seedColor,
    bool transparentBackground = false,
  }) {
    return _theme(
      Brightness.dark,
      seedColor: seedColor ?? monochromeSeed,
      transparentBackground: transparentBackground,
    );
  }

  static ThemeData _theme(
    Brightness brightness, {
    Color seedColor = monochromeSeed,
    bool transparentBackground = false,
  }) {
    final isDark = brightness == Brightness.dark;
    final monochrome = seedColor == monochromeSeed;
    final scheme = monochrome
        ? _monochromeScheme(isDark)
        : _accentScheme(isDark, seedColor);

    // 观感规范 v1 §2：页底不再用纯白/纯黑。
    // 真渐变画在 `_AppBackground`，这里只让不透明的 Scaffold 也不退回纯色。
    final canvas = transparentBackground
        ? Colors.transparent
        : (isDark
              ? AppGradient.canvasFallbackDark
              : AppGradient.canvasFallbackLight);

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
      scaffoldBackgroundColor: canvas,
      canvasColor: scheme.surfaceContainerLowest,
      shadowColor: Colors.black.withValues(alpha: isDark ? .5 : .1),
      dividerColor: scheme.outlineVariant,
      // 弹层底板：以前 modal sheet 是不透明的 surface，一拉起来就是一块和
      // 主界面不同材质的灰板。这里统一成和外壳同浓度的半透面 + 大圆角，
      // 底下的墙纸能透出来，弹层才和主界面是同一套玻璃。
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: Colors.white.withValues(alpha: isDark ? .11 : .62),
        modalBackgroundColor: Colors.white.withValues(alpha: isDark ? .11 : .62),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalElevation: 0,
        dragHandleColor: scheme.onSurfaceVariant.withValues(alpha: .45),
      ),
      // InkSparkle 需要 shaders/ink_sparkle.frag，部分 release 包会缺这个资源，
      // 点击时直接抛 asset not found；改用不依赖 shader 的水波。
      splashFactory: InkRipple.splashFactory,
      extensions: <ThemeExtension<dynamic>>[isDark ? darkGlass : lightGlass],
    );

    final textTheme = base.textTheme
        .copyWith(
          labelSmall: const TextStyle(
            fontSize: 10,
            height: 1.2,
            fontWeight: FontWeight.w500,
            letterSpacing: .2,
          ),
          bodySmall: const TextStyle(fontSize: 12, height: 1.4),
          labelMedium: const TextStyle(
            fontSize: 12,
            height: 1.35,
            fontWeight: FontWeight.w500,
          ),
          bodyMedium: const TextStyle(fontSize: 14, height: 1.45),
          labelLarge: const TextStyle(
            fontSize: 14,
            height: 1.4,
            fontWeight: FontWeight.w700,
          ),
          bodyLarge: const TextStyle(fontSize: 16, height: 1.45),
          titleSmall: const TextStyle(
            fontSize: 15,
            height: 1.35,
            fontWeight: FontWeight.w700,
          ),
          titleMedium: const TextStyle(
            fontSize: 18,
            height: 1.35,
            fontWeight: FontWeight.w700,
          ),
          titleLarge: const TextStyle(
            fontSize: 21,
            height: 1.3,
            fontWeight: FontWeight.w700,
            letterSpacing: -.2,
          ),
          headlineSmall: const TextStyle(
            fontSize: 24,
            height: 1.2,
            fontWeight: FontWeight.w700,
            letterSpacing: -.4,
          ),
          headlineMedium: const TextStyle(
            fontSize: 30,
            height: 1.14,
            fontWeight: FontWeight.w700,
            letterSpacing: -.6,
          ),
          displaySmall: const TextStyle(
            fontSize: 34,
            height: 1.08,
            fontWeight: FontWeight.w700,
            letterSpacing: -.8,
          ),
        )
        .apply(
          bodyColor: scheme.onSurface,
          displayColor: scheme.onSurface,
          fontFamily: fontFamily,
          fontFamilyFallback: fontFamilyFallback,
        );

    return base.copyWith(
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        titleSpacing: 20,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w700,
        ),
        iconTheme: IconThemeData(color: scheme.onSurface, size: 22),
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          systemNavigationBarColor: isDark
              ? const Color(0xFF000000)
              : const Color(0xFFFFFFFF),
          systemNavigationBarIconBrightness: isDark
              ? Brightness.light
              : Brightness.dark,
        ),
      ),
      iconTheme: IconThemeData(color: scheme.onSurfaceVariant, size: 21),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: scheme.onSurface,
          minimumSize: const Size.square(40),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          highlightColor: scheme.onSurface.withValues(alpha: .055),
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: (isDark ? darkGlass : lightGlass).fillStrong,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 44),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: textTheme.labelLarge,
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          elevation: 0,
          shape: const StadiumBorder(),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 42),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          textStyle: textTheme.labelLarge,
          foregroundColor: scheme.onSurface,
          side: BorderSide(color: scheme.outlineVariant),
          shape: const StadiumBorder(),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.onSurface,
          textStyle: textTheme.labelLarge,
          shape: const StadiumBorder(),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? const Color(0xFF141416) : const Color(0xFFF3F3F5),
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          borderSide: BorderSide(
            color: isDark ? const Color(0x14FFFFFF) : const Color(0x11000000),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          borderSide: BorderSide(
            color: isDark ? const Color(0x66FFFFFF) : const Color(0x66000000),
            width: 1.3,
          ),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          borderSide: BorderSide(color: scheme.error),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        elevation: 0,
        pressElevation: 0,
        backgroundColor: isDark
            ? const Color(0xFF141416)
            : const Color(0xFFF3F3F5),
        selectedColor: isDark
            ? const Color(0x1FFFFFFF)
            : const Color(0x0F000000),
        side: BorderSide(
          color: isDark ? const Color(0x14FFFFFF) : const Color(0x11000000),
        ),
        shape: const StadiumBorder(),
        labelStyle: textTheme.labelMedium?.copyWith(color: scheme.onSurface),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        textColor: scheme.onSurface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        minLeadingWidth: 20,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: (isDark ? darkGlass : lightGlass).fillStrong,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: (isDark ? darkGlass : lightGlass).fillStrong,
        modalBarrierColor: Colors.black.withValues(alpha: isDark ? .62 : .34),
        showDragHandle: true,
        dragHandleColor: scheme.outline,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.xxl),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: (isDark ? darkGlass : lightGlass).fillStrong,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.xxl),
          side: BorderSide(color: (isDark ? darkGlass : lightGlass).border),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: Colors.transparent,
        indicatorColor: isDark
            ? const Color(0x1FFFFFFF)
            : const Color(0x0F000000),
        selectedIconTheme: IconThemeData(color: scheme.onSurface, size: 22),
        unselectedIconTheme: IconThemeData(
          color: scheme.onSurfaceVariant,
          size: 21,
        ),
        selectedLabelTextStyle: textTheme.labelSmall?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelTextStyle: textTheme.labelSmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        useIndicator: true,
      ),
      navigationBarTheme: NavigationBarThemeData(
        elevation: 0,
        height: 66,
        backgroundColor: Colors.transparent,
        indicatorColor: isDark
            ? const Color(0x1FFFFFFF)
            : const Color(0x0F000000),
        labelTextStyle: WidgetStatePropertyAll(
          textTheme.labelSmall?.copyWith(
            color: scheme.onSurface,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark
            ? const Color(0xFF232326)
            : const Color(0xFF15161A),
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: Colors.white),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF2A2A2E) : const Color(0xFF17181C),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        textStyle: textTheme.bodySmall?.copyWith(color: Colors.white),
      ),
    );
  }

  /// 黑白双套基础配色：深色纯黑、浅色纯白，主色与底色互为反色。
  static ColorScheme _monochromeScheme(bool isDark) {
    if (isDark) {
      return const ColorScheme(
        brightness: Brightness.dark,
        primary: Color(0xFFFFFFFF),
        onPrimary: Color(0xFF000000),
        primaryContainer: Color(0xFF1B1B1E),
        onPrimaryContainer: Color(0xFFF5F5F7),
        secondary: Color(0xFFC7C8CD),
        onSecondary: Color(0xFF000000),
        secondaryContainer: Color(0xFF232326),
        onSecondaryContainer: Color(0xFFEDEDEF),
        tertiary: Color(0xFF9EA0A7),
        onTertiary: Color(0xFF000000),
        tertiaryContainer: Color(0xFF1D1D20),
        onTertiaryContainer: Color(0xFFE4E4E7),
        error: Color(0xFFFF6B6B),
        onError: Color(0xFF1A0000),
        errorContainer: Color(0xFF3A1414),
        onErrorContainer: Color(0xFFFFD9D9),
        // 批 2：深色卡底色整体提亮一档，并保持「底 → 卡 → 浮层」的层次顺序，
        // 让内容卡在深色页底之上立得住，不必等批 3 的光来救层次。
        surface: Color(0xFF171A21),
        onSurface: Color(0xFFFFFFFF),
        onSurfaceVariant: Color(0xFF9A9BA2),
        surfaceContainerLowest: Color(0xFF0A0B0E),
        surfaceContainerLow: Color(0xFF15181F),
        surfaceContainer: Color(0xFF1B1F26),
        surfaceContainerHigh: Color(0xFF21252C),
        surfaceContainerHighest: Color(0xFF282C34),
        outline: Color(0xFF3A3B40),
        outlineVariant: Color(0xFF1E1F22),
        shadow: Color(0xFF000000),
        scrim: Color(0xFF000000),
        inverseSurface: Color(0xFFF5F5F7),
        onInverseSurface: Color(0xFF0B0B0C),
        inversePrimary: Color(0xFF16161A),
        surfaceTint: Color(0xFFFFFFFF),
      );
    }
    return const ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF000000),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFEFEFF2),
      onPrimaryContainer: Color(0xFF101013),
      secondary: Color(0xFF4A4B50),
      onSecondary: Color(0xFFFFFFFF),
      secondaryContainer: Color(0xFFEDEDF0),
      onSecondaryContainer: Color(0xFF1A1A1D),
      tertiary: Color(0xFF6C6D73),
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFFF0F0F3),
      onTertiaryContainer: Color(0xFF1D1D20),
      error: Color(0xFFC62828),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFFDE7E7),
      onErrorContainer: Color(0xFF5F1212),
      surface: Color(0xFFFFFFFF),
      onSurface: Color(0xFF000000),
      onSurfaceVariant: Color(0xFF6E6F76),
      surfaceContainerLowest: Color(0xFFFFFFFF),
      surfaceContainerLow: Color(0xFFF6F6F8),
      surfaceContainer: Color(0xFFEFEFF2),
      surfaceContainerHigh: Color(0xFFE7E7EB),
      surfaceContainerHighest: Color(0xFFDEDEE3),
      outline: Color(0xFFC6C7CC),
      outlineVariant: Color(0xFFE8E8EC),
      shadow: Color(0xFF000000),
      scrim: Color(0xFF000000),
      inverseSurface: Color(0xFF0B0B0C),
      onInverseSurface: Color(0xFFF7F7F9),
      inversePrimary: Color(0xFFEDEDEF),
      surfaceTint: Color(0xFF000000),
    );
  }

  /// 用户自选强调色时：中性色仍走黑白，只把强调色注入 primary 系。
  static ColorScheme _accentScheme(bool isDark, Color seedColor) {
    final base = _monochromeScheme(isDark);
    final accent = isDark
        ? Color.lerp(seedColor, Colors.white, .3)!
        : Color.lerp(seedColor, Colors.black, .12)!;
    return base.copyWith(
      primary: accent,
      onPrimary: isDark ? const Color(0xFF07070A) : Colors.white,
      primaryContainer: Color.lerp(
        accent,
        isDark ? Colors.black : Colors.white,
        .78,
      )!,
      onPrimaryContainer: isDark
          ? Color.lerp(accent, Colors.white, .82)!
          : Color.lerp(accent, Colors.black, .62)!,
      surfaceTint: accent,
    );
  }
}
