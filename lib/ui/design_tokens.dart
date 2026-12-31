import 'package:flutter/material.dart';

/// 全局设计规范 Token：圆角 / 间距 / 阴影。
/// 新代码请优先使用这里定义的常量，避免散落魔法数值。
abstract final class AppRadius {
  static const double xs = 6;
  static const double sm = 8;
  static const double md = 12;
  static const double listRow = 9;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double pill = 999;
}

abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

abstract final class AppShadow {
  /// 干净层卡片阴影（浅色）：0 6 18 -10 rgba(0,0,0,.14)。
  /// 批 2 起全站卡片只用这一个来源，不再各写各的模糊半径。
  static const List<BoxShadow> cardLight = [
    BoxShadow(
      color: Color(0x24000000),
      blurRadius: 18,
      spreadRadius: -10,
      offset: Offset(0, 6),
    ),
  ];

  /// 干净层卡片阴影（深色）：0 10 26 -14 rgba(0,0,0,.85)。
  static const List<BoxShadow> cardDark = [
    BoxShadow(
      color: Color(0xD9000000),
      blurRadius: 26,
      spreadRadius: -14,
      offset: Offset(0, 10),
    ),
  ];

  /// 按当前明暗取干净层卡片阴影。
  static List<BoxShadow> cardOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? cardDark : cardLight;

  /// 常规面板阴影：保持克制，避免卡片漂浮感。
  static const List<BoxShadow> card = cardLight;

  /// 悬浮导航、播放器等高层组件的深阴影。
  static const List<BoxShadow> floating = [
    BoxShadow(
      color: Color(0x26000000),
      blurRadius: 36,
      spreadRadius: -8,
      offset: Offset(0, 16),
    ),
    BoxShadow(color: Color(0x0F000000), blurRadius: 12, offset: Offset(0, 3)),
  ];
}

abstract final class AppMotion {
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration normal = Duration(milliseconds: 240);
  static const Curve ease = Cubic(0.2, 0.8, 0.2, 1);
}

/// 封面缺省色板（2026-12-31 · 发现页 C-1 线稿 §5.6 ④）。
///
/// 没有封面图的集合用一个「首字色块」顶上：深底 + 白色首字。
/// 颜色按标题哈希从固定 8 色里取位，**同一个标题永远同一色**，
/// 切页、重进都不闪；色板本身都是深色，白字对比度稳定在 4.5 以上。
abstract final class AppPalette {
  /// 首字色块的基准深色（线稿指定的 #20242C，收成 token 不散裸 hex）。
  static const Color coverFallback = Color(0xFF20242C);

  static const List<Color> coverPalette = <Color>[
    Color(0xFF20242C),
    Color(0xFF26313A),
    Color(0xFF2C2A38),
    Color(0xFF33291F),
    Color(0xFF1F3230),
    Color(0xFF31262B),
    Color(0xFF242C33),
    Color(0xFF2B2B2B),
  ];

  /// 标题 → 色板下标。用自算哈希而不是 `String.hashCode`：
  /// 后者在 Dart 各实现间不保证一致，跨端会同一首歌两个颜色。
  static int coverIndex(String title) {
    var hash = 0;
    for (final unit in title.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return hash % coverPalette.length;
  }

  static Color coverOf(String title) => coverPalette[coverIndex(title)];
}

/// 窗口标题栏风格（观感规范 v1 §4）。设置页可切换，默认苹果三圆点。
enum TitleBarStyle {
  /// Windows 方块：46 宽、贴窗口右上角，和系统原生一致。
  windows,

  /// 苹果三圆点：直径 12、间隙 8，悬停整组才浮出符号。
  apple,
}

/// 窗口底渐变（观感规范 v1 §2 · 中间档：浅 6% / 深 8%，135°）。
///
/// 玻璃要"有光可折"，页底就不能是纯白或纯黑的平色；
/// 但差值必须小到看不出"有颜色"，所以两端只差 6%/8%。
abstract final class AppGradient {
  static const LinearGradient canvasLight = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFCFDFF), Color(0xFFEDF1F9)],
  );

  static const LinearGradient canvasDark = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF0A0B0F), Color(0xFF161922)],
  );

  /// 页面自己铺底时用的中间色：不透明的 Scaffold 也不会退回纯白/纯黑。
  static const Color canvasFallbackLight = Color(0xFFF3F6FC);
  static const Color canvasFallbackDark = Color(0xFF12141A);

  /// 亮层表面的顶部高光：模拟受光面，覆盖上方约 40% 高度。
  static const LinearGradient glassSheen = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x14FFFFFF), Color(0x00FFFFFF)],
  );
}

/// 窗口三按钮的尺寸规格（观感规范 v1 §4）。
///
/// 不是照抄苹果：圆点 12 是顶栏图标 24 的一半，间隙 8 与顶栏图标间隙同一套，
/// 命中区宽 20 刚好相切不打架、高 28 与图标命中区齐平。
abstract final class AppWindowChrome {
  static const double dotDiameter = 12;
  static const double dotGap = 8;
  static const double hitWidth = 20;
  static const double hitHeight = 28;

  /// 整组宽 = 3 × 命中区宽，别再按 3 × 46 的方块算。
  static const double groupWidth = hitWidth * 3;

  /// 距窗口右边：与卡片内留白 16 同节奏，不贴边。
  static const double rightInset = 12;

  /// 与左侧功能键之间。顶栏已有 spaceXs(8)，这里再加 8 凑成 16。
  static const double gapToIcons = 8;

  /// 浅色主题用原色，深色主题用压一档，避免在近黑底上变成红绿灯。
  static const List<Color> trafficLoud = [
    Color(0xFFFF5F57),
    Color(0xFFFEBC2E),
    Color(0xFF28C840),
  ];
  static const List<Color> trafficSoft = [
    Color(0xFFC7554F),
    Color(0xFFC29A48),
    Color(0xFF4E9A5C),
  ];
}

abstract final class AppLayout {
  static const double miniPlayerHeight = 68;
  static const double miniPlayerGap = 10;
  static const double detailBottomPadding = 96;
  static const double mobileDockHeight = 64;
  static const double mobileChromeHeight = 152;
}
