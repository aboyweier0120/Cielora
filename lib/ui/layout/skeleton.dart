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

  /// 顶栏高度（V3 三块玻璃：玻璃件 40 高、上下各留 12 呼吸）。
  static const double topBarHeight = 64;

  /// 播放条总高（单行 + 贴顶进度线，横跨全宽）。
  ///
  /// 2027-01-01 拍板「进度 P1 呼吸式」：总高 76→84，
  /// 就是给进度线让出独立的一条呼吸带，内容区少 8（首页几乎无感）。
  static const double playerBarHeight = 84;

  /// 播放条玻璃面高度：总高减掉底下 8 的悬浮缝。
  static const double playerBarGlassHeight = 76;

  /// P1 进度带（已被外框进度取代，仅保留给旧文档与测试引用）。
  /// 线在玻璃上沿 12 起、粗 3，滑块让到控件行上方。
  static const double playerProgressInset = 20;
  static const double playerProgressThickness = 3;

  // ---------------- 播放条外框进度（2027-01-01 定稿 M3+M6）----------------

  /// 进度画在条体自己的一圈外框上，四条边不一样重：
  /// 上 2 / 左 2 / 右 1.5 / 下 1 —— 主次靠把跟随边压细压暗做出来。
  static const double playerFrameTopThickness = 2;
  static const double playerFrameLeftThickness = 2;
  static const double playerFrameRightThickness = 1.5;
  static const double playerFrameBottomThickness = 1;

  /// hover 时上沿向下长到的粗细（只长上沿，其余三边不动）。
  static const double playerFrameTopThicknessHover = 5;

  /// 外框圆角，与玻璃面同值：框线就压在玻璃轮廓上。
  static const double playerFrameRadius = 20;

  /// 唯一交互区高度：上沿那一条带子，压在控件行（20）上方，不碰任何按钮。
  static const double playerFrameHitHeight = 13;

  /// 封面顶距：玻璃 76 里给进度带让 20，剩下 56 装 50 的封面。
  static const double playerContentTop = 20;

  /// 播放条封面尺寸。保持偶数 50 是为了解码尺寸（size×2 = 100）
  /// 与 ImageCache 键对齐，改这个值会影响封面缓存命中。
  static const double playerArtSize = 50;

  // ---------------- 整窗分层的玻璃几何（批 5 / PS 式两层）----------------

  /// 顶栏玻璃件高度。
  static const double topGlassHeight = 40;

  /// 玻璃件与窗口左右边的距离。
  static const double shellGlassInset = 8;

  /// 玻璃件之间的缝（三块玻璃靠缝分开，不靠描边）。
  static const double topGlassGap = 8;

  /// 顶栏左块宽度：品牌标 28 + ‹ 32 + › 32 + 内边距。
  static const double topBrandBlockWidth = 120;

  /// 顶栏右块宽度：主题 30 + 设置 30 + 三圆点 60 + 内边距。
  static const double topActionBlockWidth = 160;

  /// 顶栏常驻搜索框宽度 / 搜索态加宽一档。
  /// 280 由第三轮线稿 W2 定稿：刚好装下「图标 15 + 间距 8 + 提示语 11 字 ≈ 143
  /// + 左右内边距 24」，与左块 120 的比例 1 : 2.33（原 420 是 1 : 3.5，看着头重）。
  /// 聚焦后生长 +200 到 480，生长比 1.71×，右端落在 x=616、标题区仍余 518。
  static const double topSearchWidth = 280;
  static const double topSearchWidthExpanded = 480;

  /// 左栏玻璃面：左右各 8、上离顶栏 12、下离播放条 8。
  static const double railGlassTopGap = 12;
  static const double railGlassRadius = 16;

  /// 播放条与顶栏玻璃件的圆角。
  static const double playerGlassRadius = 20;

  /// 桌面窗口最小尺寸，低于此值不保证可用。
  static const double minWindowWidth = 1024;
  static const double minWindowHeight = 640;

  /// 出现侧边导航栏的窗口宽度门槛，低于此值走移动端底栏。
  static const double navRailBreakpoint = 720;

  // ---------------- 顶栏内部（docs/layout-skeleton.md §2.1）----------------

  /// 顶栏左内边距，与内容区 16 对齐。
  static const double topBarPaddingLeft = 16;

  /// 顶栏搜索框高度。36 是 60 高顶栏里留上下各 12 呼吸的最大值。
  static const double topBarSearchHeight = 36;

  /// 顶栏圆形图标按钮（主题 / 设置）边长。
  static const double topBarIconButtonSize = 34;

  /// 搜索框右侧确认按钮边长：比顶栏图标按钮小一号，正好塞进 36 高的框里。
  static const double searchConfirmSize = 28;

  /// 搜索框内「✕ 清空」按钮边长：再小一档，和 28 的确认按钮拉开主次。
  static const double searchClearSize = 24;

  /// 清空与确认之间的间距（线稿 2026-12-29 定的 4）。
  static const double searchClearGap = 4;

  /// 窗口三按钮的格位在 design_tokens 的 AppWindowChrome 里
  /// （3 个 26×26 格、格距 2、整组 82），
  /// 两套标题栏风格共用同一占位，这里不再单独定义单宽。

  /// 问候行字号与字距：顶栏里最主要的一行信息，比正文大一档并加粗。
  static const double greetingFontSize = 15;
  static const double greetingLetterSpacing = 0;

  /// 二级页标题字号（顶栏「← 标题」，docs §2.5 方案 A）。
  ///
  /// 比问候行高一档，落在 finesse product 固定字号阶梯的 18 档
  /// （12 / 14 / 16 / 18 / 20 / 24）：用户要凭它知道「自己停在哪一页」，
  /// 太小就和状态文字糊成一片。
  static const double topBarTitleFontSize = 18;

  /// 音源徽标字号（比问候行小一档）。
  static const double sourceChipFontSize = 12;

  /// 歌曲列表的限宽（居中）。
  ///
  /// 默认窗口 1336 下内容区 1096，若让行横跨整块展示区，歌名到行尾「更多」
  /// 之间会拉开近千像素，视线要来回跳；夹到 880 并把整列居中，行长回到
  /// 能一眼扫完的尺度（网易云桌面版歌单同样收窄居中）。
  static const double songListMaxWidth = 880;

  /// 歌曲行高：常态 / 紧凑两档。
  ///
  /// 52 太挤、64 太散，56 是列表里一屏能看十来行又够呼吸的位置。
  static const double songRowHeight = 60;
  static const double songRowHeightDense = 56;

  /// 搜索框宽度规则：内容区宽 × 比例，再夹到上下限。
  ///
  /// 三按钮换成圆点后单组从 138 宽收到 60，顶栏右侧松出 78px，
  /// 这段余量按观感规范 v1 §4 交给搜索框吃掉。
  static const double searchWidthMin = 200;
  static const double searchWidthMax = 470;
  static const double searchWidthRatio = .34;

  /// 结果页里搜索框略宽一档（有关键词要看），但仍不占满。
  static const double searchWidthMinSearching = 220;
  static const double searchWidthMaxSearching = 530;
  static const double searchWidthRatioSearching = .48;

  /// 内容区窄于此值时，问候行换成紧凑格式，避免 1024 宽被省略号截断。
  static const double greetingCompactBreakpoint = 860;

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
  double? get listMaxWidth => this == SkeletonBreakpoint.wide ? 1200 : null;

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
  }) => LayoutSkeleton.columnsFor(widthOf(context), targetWidth: targetWidth);

  @override
  bool updateShouldNotify(SkeletonScope oldWidget) =>
      contentWidth != oldWidget.contentWidth;
}
