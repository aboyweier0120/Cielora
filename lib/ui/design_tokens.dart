import 'package:flutter/material.dart';

/// 全局设计规范 Token：圆角 / 间距 / 阴影。
/// 新代码请优先使用这里定义的常量，避免散落魔法数值。
abstract final class AppRadius {
  static const double xs = 6;
  static const double sm = 8;
  static const double md = 12;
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
  /// 常规面板阴影：保持克制，避免卡片漂浮感。
  static const List<BoxShadow> card = [
    BoxShadow(color: Color(0x12000000), blurRadius: 18, offset: Offset(0, 6)),
  ];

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

abstract final class AppLayout {
  static const double miniPlayerHeight = 68;
  static const double miniPlayerGap = 10;
  static const double detailBottomPadding = 96;
  static const double mobileDockHeight = 64;
  static const double mobileChromeHeight = 152;
}
