import 'package:flutter/material.dart';

/// 三段式外壳的结构尺寸与响应式断点。
///
/// 规范见 `docs/layout-skeleton.md`。本文件**只定义结构**：
/// 导航栏宽度、顶栏与播放条高度、间距阶梯、网格列数算法、内容区 padding。
///
/// **不在这里定义**：颜色、圆角、玻璃模糊、阴影、字重、动效——那些属于视觉阶段，
/// 由设计 skill 统一落地。
///
/// 全部数值集中在本文件，视觉阶段只改这里，全局生效；不允许散落到各页面。
class LayoutSkeleton {
  const LayoutSkeleton._();

  // ---------------- 结构常量 ----------------

  /// 导航栏展开宽度。
  static const double sidebarExpandedWidth = 240;

  /// 导航栏折叠宽度（8pt 栅格对齐）。
  static const double sidebarCollapsedWidth = 64;

  /// 顶栏高度。
  static const double topBarHeight = 60;

  /// 播放条高度（横跨全宽）。
  static const double playerBarHeight = 84;

  /// 播放条封面尺寸。
  static const double playerArtSize = 56;

  /// 桌面窗口最小尺寸，低于此值不保证可用。
  static const double minWindowWidth = 1024;
  static const double minWindowHeight = 640;

  /// 出现侧边导航栏的窗口宽度门槛，低于此值走移动端底栏。
  static const double navRailBreakpoint = 720;

  // ---------------- 间距阶梯（只用这四档）----------------

  /// 图标与文字之间、标签内边距。
  static const double spaceXs = 8;

  /// 卡片网格 gap、列表行内间距。
  static const double spaceS = 16;

  /// 区块之间（标题与内容、卡片与卡片）。
  static const double spaceM = 24;

  /// 页面底部留白、大区块分隔。
  static const double spaceL = 40;

  // ---------------- 卡片网格 ----------------

  /// 卡片目标宽度（封面 1:1）。
  static const double targetCardWidth = 196;

  /// 网格间隙。
  static const double gridGap = 16;

  static const int minGridColumns = 2;
  static const int maxGridColumns = 8;

  /// 按**内容区可用宽度**计算列数。
  ///
  /// 封面是 1:1，列数必须由宽度算出来，不允许写死：
  /// `列数 = clamp(floor((可用宽 + gap) / (目标宽 + gap)), 2, 8)`
  static int columnsFor(
    double contentWidth, {
    double targetWidth = targetCardWidth,
  }) {
    if (!contentWidth.isFinite || contentWidth <= 0) return minGridColumns;
    final count = ((contentWidth + gridGap) / (targetWidth + gridGap)).floor();
    return count.clamp(minGridColumns, maxGridColumns);
  }

  /// 给定列数后卡片的实际宽度。
  static double cardWidthFor(double contentWidth, int columns) {
    if (columns <= 0 || !contentWidth.isFinite) return targetCardWidth;
    return (contentWidth - gridGap * (columns - 1)) / columns;
  }

  /// 断点按**内容区宽度**判定，不是窗口宽度（导航栏占走了一部分）。
  static SkeletonBreakpoint breakpointOfWidth(double contentWidth) {
    if (!contentWidth.isFinite) return SkeletonBreakpoint.standard;
    if (contentWidth < 600) return SkeletonBreakpoint.compact;
    if (contentWidth < 900) return SkeletonBreakpoint.comfortable;
    if (contentWidth < 1240) return SkeletonBreakpoint.standard;
    return SkeletonBreakpoint.wide;
  }
}

/// 四档断点。
enum SkeletonBreakpoint { compact, comfortable, standard, wide }

extension SkeletonBreakpointStyle on SkeletonBreakpoint {
  /// 内容区 padding（上 / 左右 / 下）。
  EdgeInsets get contentPadding => switch (this) {
    SkeletonBreakpoint.compact => const EdgeInsets.fromLTRB(16, 20, 16, 32),
    SkeletonBreakpoint.comfortable => const EdgeInsets.fromLTRB(20, 22, 20, 36),
    SkeletonBreakpoint.standard => const EdgeInsets.fromLTRB(26, 22, 26, 40),
    SkeletonBreakpoint.wide => const EdgeInsets.fromLTRB(32, 24, 32, 44),
  };

  /// 宽屏时行内表格/列表限宽，避免一行横跨两千像素难以阅读。
  double? get listMaxWidth =>
      this == SkeletonBreakpoint.wide ? 1200 : null;

  /// 紧凑档隐藏播放条的音量滑块。
  bool get showVolumeSlider => this != SkeletonBreakpoint.compact;

  /// 紧凑档强制折叠导航栏。
  bool get forceCollapseRail => this == SkeletonBreakpoint.compact;

  /// 评论等宽屏下的正文列宽上限。
  double get readingMaxWidth => switch (this) {
    SkeletonBreakpoint.compact => 560,
    SkeletonBreakpoint.comfortable => 680,
    SkeletonBreakpoint.standard => 860,
    SkeletonBreakpoint.wide => 980,
  };
}

/// 把内容区可用宽度（窗口宽减去导航栏）向下传递。
///
/// 这样任意深度的页面都能直接算列数与断点，不必自己扣导航栏宽度——
/// 之前按全窗口宽度算列数，导致宽屏下列数偏多、卡片偏窄。
class SkeletonScope extends InheritedWidget {
  const SkeletonScope({
    super.key,
    required this.contentWidth,
    required super.child,
  });

  /// 内容区可用宽度（逻辑像素）。
  final double contentWidth;

  static SkeletonScope? _maybe(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SkeletonScope>();

  /// 内容区宽度；未包裹时退回窗口宽度（移动端等无侧栏场景）。
  static double widthOf(BuildContext context) {
    final scope = _maybe(context);
    if (scope != null) return scope.contentWidth;
    return MediaQuery.sizeOf(context).width;
  }

  static SkeletonBreakpoint breakpointOf(BuildContext context) =>
      LayoutSkeleton.breakpointOfWidth(widthOf(context));

  static int columnsOf(
    BuildContext context, {
    double targetWidth = LayoutSkeleton.targetCardWidth,
  }) =>
      LayoutSkeleton.columnsFor(widthOf(context), targetWidth: targetWidth);

  @override
  bool updateShouldNotify(SkeletonScope oldWidget) =>
      contentWidth != oldWidget.contentWidth;
}
