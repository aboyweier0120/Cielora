import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../services/window_bridge.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';
import '../navigation/content_route.dart';
import 'brand_mark.dart';
import 'shell_glass_panel.dart';
import 'window_controls.dart';

/// 外壳顶栏（批 5 / V3 三块玻璃 + logo 进左块）。
///
/// 结构：横跨**整窗**的一条 64 高带子，里面三块各自独立的玻璃件，
/// 靠 8 的缝分开而不是靠描边（Apple 工具栏那套「按操作分组共享受一块玻璃」）：
///
/// 1. 左块 120：品牌标 28 + ‹ + ›，和下面左栏玻璃同宽同轴；
/// 2. 中块 420/560：常驻搜索框，胶囊形（V1 左锚定：左边缘不动，往右长）；
/// 3. 右块固定：主题、设置、窗口三按钮（两套风格同占位 82，宽度不跳）。
///
/// 中间留空既是「拖动窗口」的把手，也给二级页标题让位。
/// 问候行（时间/日期）在批 5 撤掉——那块位置让给搜索框，由用户拍板。
class ShellTopBar extends StatefulWidget {
  const ShellTopBar({
    super.key,
    required this.searchController,
    required this.searchFocusNode,
    required this.searchMode,
    required this.onSearchSubmitted,
    required this.onExitSearch,
    required this.onToggleBrightness,
    required this.onOpenSettings,
    this.onOpenAbout,
    this.innerTitle,
    this.onNavBack,
    this.onNavForward,
    this.settingsMode = false,
    this.onSearchChanged,
  });

  final TextEditingController searchController;
  final FocusNode searchFocusNode;

  /// 是否已经在结果页。只有结果页才显示返回箭头。
  final bool searchMode;

  /// 只有回车/点确认才调用；边输边搜的行为已经拿掉了。
  final ValueChanged<String> onSearchSubmitted;
  final VoidCallback onExitSearch;
  final VoidCallback onToggleBrightness;
  final VoidCallback onOpenSettings;

  /// 点左块品牌标 → 设置页的「关于」分类（不 push 独立页面，
  /// 和 PRD FR-01.11「入口跳设置分类」一致）。
  final VoidCallback? onOpenAbout;

  /// 内容区里是否压着二级页：非空时中间留空处显示这一页的标题。
  ///
  /// 带 [InnerPageTitle.optionalOnWide] 的页在宽屏下不显示——那种页自己
  /// 在左栏写了标题（集合页 B 版式），顶栏再写一遍就是两处重复。
  final InnerPageTitle? innerTitle;

  /// 左块「‹」：内层页 → 回上一层；结果页 → 退回进来前那一格（快照留着）。
  /// 为 null 时按钮压暗不可点。
  final VoidCallback? onNavBack;

  /// 左块「›」：结果页快照还在但人已经退出来了 → 零请求回到结果页。
  /// 为 null 时按钮压暗不可点。
  final VoidCallback? onNavForward;

  /// 设置态（2027-01-01 设置页改版）：
  /// - 齿轮不再画（用户点完就站在那，入口已经"用掉了"）；
  /// - 月亮右移占掉齿轮的格位，和窗口三键贴成一条，右块宽度一点不变；
  /// - 搜索框的语义换成「搜索设置项」，边输边筛，回车不触发任何请求。
  final bool settingsMode;

  /// 设置态里搜索词变化（不 trim、不回车，原样交给外壳筛小节）。
  final ValueChanged<String>? onSearchChanged;

  @override
  State<ShellTopBar> createState() => _ShellTopBarState();
}

class _ShellTopBarState extends State<ShellTopBar> {
  bool _focused = false;

  /// 搜索框里有没有内容：有内容才在右侧出确认按钮。
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _hasText = widget.searchController.text.trim().isNotEmpty;
    widget.searchController.addListener(_onTextChanged);
    widget.searchFocusNode.addListener(_onFocusChanged);
  }

  void _onTextChanged() {
    if (!mounted) return;
    final has = widget.searchController.text.trim().isNotEmpty;
    if (has == _hasText) return;
    setState(() => _hasText = has);
  }

  void _onFocusChanged() {
    if (!mounted) return;
    final focused = widget.searchFocusNode.hasFocus;
    if (focused == _focused) return;
    setState(() => _focused = focused);
  }

  /// 回车/确认的统一出口。KeyEvent 与 onSubmitted 可能同时到，
  /// 250ms 内只认第一次，避免同一次回车发两遍请求。
  DateTime? _lastSubmit;
  void _submitFromKeyboard() {
    final now = DateTime.now();
    if (_lastSubmit != null &&
        now.difference(_lastSubmit!) < const Duration(milliseconds: 250)) {
      return;
    }
    _lastSubmit = now;
    final text = widget.searchController.text.trim();
    debugPrint('[Cielora][search] submit "$text"');
    if (text.isEmpty) return;
    widget.onSearchSubmitted(text);
  }

  /// 清空关键词。
  ///
  /// 只动 controller：外壳那边监听到「词变空」会自己销毁快照、退回进来前那一格，
  /// 这里再把焦点放回框里，光标继续闪，用户可以直接打下一个词。
  void _clearSearchText() {
    if (widget.searchController.text.isEmpty) return;
    widget.searchController.clear();
    widget.searchFocusNode.requestFocus();
  }

  @override
  void dispose() {
    widget.searchController.removeListener(_onTextChanged);
    widget.searchFocusNode.removeListener(_onFocusChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final windowWidth = MediaQuery.sizeOf(context).width;
    final rightBlockWidth = _rightBlockWidth();
    // 中间留空至少 24：三块玻璃之间必须有缝，缝就是「分层」的证据。
    final available =
        windowWidth -
        LayoutSkeleton.topBrandBlockWidth -
        rightBlockWidth -
        LayoutSkeleton.shellGlassInset * 2 -
        LayoutSkeleton.topGlassGap * 2 -
        24;
    final wanted = (widget.searchMode || _focused)
        ? LayoutSkeleton.topSearchWidthExpanded
        : LayoutSkeleton.topSearchWidth;
    final searchWidth = wanted < available ? wanted : available;

    return SizedBox(
      height: LayoutSkeleton.topBarHeight,
      // 拖动层包在外层：中间的空白是顶栏唯一能按住的把手，
      // 玻璃块里的按钮/输入框仍先命中自己。
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) => WindowBridge.startDrag(),
        onDoubleTap: () => WindowBridge.toggleMaximize(),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            LayoutSkeleton.shellGlassInset,
            (LayoutSkeleton.topBarHeight - LayoutSkeleton.topGlassHeight) / 2,
            LayoutSkeleton.shellGlassInset,
            0,
          ),
          child: Row(
            children: [
              // --------------------------------------- 左块：品牌标 + ‹ ›
              _glassBlock(
                context,
                width: LayoutSkeleton.topBrandBlockWidth,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _BrandButton(onTap: widget.onOpenAbout),
                    const SizedBox(width: LayoutSkeleton.spaceXs),
                    _NavArrow(
                      tooltip: '返回',
                      icon: Icons.arrow_back_rounded,
                      onTap: widget.onNavBack,
                    ),
                    _NavArrow(
                      tooltip: '前进（回到搜索结果）',
                      icon: Icons.arrow_forward_rounded,
                      onTap: widget.onNavForward,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: LayoutSkeleton.topGlassGap),
              // ------------------------------------------------ 中块：搜索
              // 拍板「搜索 V1 左锚定」：静止 280 贴左，聚焦/结果页长到 480，
              // 左边缘钉在 x136 不动，往右推标题区 —— 就是「一块玻璃变宽」，
              // 而不是整条顶栏重排。
              // 宽度取 280（第三轮线稿 W2）：左块 120 与它 1 : 2.33，比原来的
              // 1 : 3.5 收住了头重；280 刚好等于图标 15 + 间距 8 + 提示语 11 字
              // ≈143 + 左右内边距 24，提示语不用改文案就能完整显示。
              AnimatedContainer(
                duration: AppMotion.normal,
                curve: AppMotion.ease,
                width: searchWidth,
                height: LayoutSkeleton.topGlassHeight,
                child: ShellGlassPanel(
                  radius: AppRadius.pill,
                  child: _searchField(context),
                ),
              ),
              const SizedBox(width: LayoutSkeleton.topGlassGap),
              // 二级页标题占用中间留空，不抢搜索框的宽度。
              Expanded(child: _titleArea(context)),
              const SizedBox(width: LayoutSkeleton.topGlassGap),
              // ------------------------------- 右块：主题 / 设置 / 窗口三按钮
              // 设置态齿轮收掉之后，玻璃块本身也要跟着少一格宽：不然齿轮那格会
              // 空在月亮左边（2027-01-02 用户指出）。宽度和齿轮一起动画收，
              // 月亮仍然停在齿轮原来的格位上，右沿钉死不动。
              _animatedGlassBlock(
                context,
                width: rightBlockWidth,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _TopIconButton(
                      tooltip: Theme.of(context).brightness == Brightness.dark
                          ? '切换到白天'
                          : '切换到夜间',
                      icon: Theme.of(context).brightness == Brightness.dark
                          ? Icons.light_mode_rounded
                          : Icons.dark_mode_rounded,
                      onTap: widget.onToggleBrightness,
                    ),
                    // 设置态齿轮收起：整块宽度动画到 0，月亮顺势右移，
                    // 和三键贴成一排（用户 2027-01-01 要的就是这个效果）。
                    AnimatedSize(
                      duration: AppMotion.normal,
                      curve: AppMotion.ease,
                      alignment: Alignment.centerLeft,
                      child: widget.settingsMode
                          ? const SizedBox(width: 0, height: 0)
                          : _TopIconButton(
                              tooltip: '设置',
                              icon: Icons.settings_outlined,
                              onTap: widget.onOpenSettings,
                            ),
                    ),
                    // 三圆点自带 16 的左距与 12 的右距，正好当玻璃块的内边距。
                    const WindowControls(
                      barHeight: LayoutSkeleton.topGlassHeight,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 右块宽度：两套标题栏风格现在共用同一套格位（3×26 + 2 缝 = 82），
  /// 所以这里不再跟着标题栏样式变宽变窄，右块永远不横跳。
  ///
  /// 图标格数跟着设置态走：首页是「月亮 + 齿轮」两格，进设置后齿轮收掉，
  /// 只剩月亮一格 —— 玻璃块因此窄 34，不会在左边留一块空底。
  double _rightBlockWidth() {
    final iconSlots = widget.settingsMode ? 1 : 2;
    return AppWindowChrome.gapToIcons +
        AppWindowChrome.groupWidth +
        AppWindowChrome.rightInset +
        LayoutSkeleton.topBarIconButtonSize * iconSlots +
        LayoutSkeleton.shellGlassInset;
  }

  /// 一块玻璃：材料全交给 [ShellGlassPanel]，这里只管尺寸与形状。
  Widget _glassBlock(
    BuildContext context, {
    required double width,
    required Widget child,
    bool pill = false,
  }) {
    return SizedBox(
      width: width,
      height: LayoutSkeleton.topGlassHeight,
      child: ShellGlassPanel(radius: pill ? AppRadius.pill : 14, child: child),
    );
  }

  /// 宽度可动画的玻璃块：设置态右块要靠它从"两格"收成"一格"。
  Widget _animatedGlassBlock(
    BuildContext context, {
    required double width,
    required Widget child,
  }) {
    return AnimatedContainer(
      duration: AppMotion.normal,
      curve: AppMotion.ease,
      width: width,
      height: LayoutSkeleton.topGlassHeight,
      child: ShellGlassPanel(radius: 14, child: child),
    );
  }

  /// 中间留空：二级页时显示「标题」，其余时候是空的拖动把手。
  Widget _titleArea(BuildContext context) {
    final title = widget.innerTitle;
    if (title == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 「标题可选」的页（集合页 B 版式）在宽屏下把标题交给左栏：
        // 中段空出来，正好继续当窗口拖动把手。
        //
        // 阈值 620 是照着两种窗口宽度定的：1336 窗口的中段约 725（隐藏），
        // 1024 窗口约 414（显示）。这两个宽度对外正好对应「内容区分不分栏」，
        // 所以宽屏看得见左栏标题时顶栏是空的，窄屏退回单列时顶栏顶上。
        if (title.optionalOnWide && constraints.maxWidth >= 620) {
          return const SizedBox.shrink();
        }
        return Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: LayoutSkeleton.spaceXs),
            child: Text(
              title.text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LayoutSkeleton.topBarTitleFontSize,
                letterSpacing: -.2,
                height: 1.2,
                fontWeight: FontWeight.w800,
                color: scheme.onSurface.withValues(alpha: .94),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 搜索框：玻璃块本身就是底，框里不再描边、不再铺第二层色。
  Widget _searchField(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      children: [
        // 单框：一个输入框就是一个整体，聚焦时左侧图标让位给光标。
        _leadingOfSearchField(context),
        Expanded(
          child: Focus(
            // 回车提交的双保险：TextField 的 onSubmitted 偶尔拿不到
            // （输入法组合态、桌面上某些键盘来源），这里在输入框上一层
            // 直接收 Enter 键事件，两条路谁先到谁提交，重复由去重兜住。
            onKeyEvent: (node, event) {
              // 设置态里回车没有任何意义（结果已经在边输边筛了），
              // 直接放过去，别让"按回车"看起来像做了什么。
              if (widget.settingsMode) return KeyEventResult.ignored;
              final key = event.logicalKey;
              if (event is KeyDownEvent &&
                  (key == LogicalKeyboardKey.enter ||
                      key == LogicalKeyboardKey.numpadEnter)) {
                _submitFromKeyboard();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: TextField(
              controller: widget.searchController,
              focusNode: widget.searchFocusNode,
              textInputAction: TextInputAction.search,
              // 点了只聚焦、只让光标闪；内容区一点不动。
              onSubmitted: widget.settingsMode
                  ? null
                  : (_) => _submitFromKeyboard(),
              onChanged: widget.onSearchChanged,
              style: textTheme.bodyMedium?.copyWith(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                // 三个状态都要显式关掉描边：只写 border 时，聚焦态会退回
                // 主题里的 focusedBorder，在胶囊里画出一个「框套框」。
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                // 玻璃块本身就是底：这里必须显式关掉 Material 的填充，
                // 否则会盖出一个深色圆角方块，把玻璃打回「输入框贴纸」。
                filled: false,
                contentPadding: EdgeInsets.zero,
                hintText: _focused
                    ? ''
                    : (widget.settingsMode
                          ? '${AppLocalizations.of(context).settingsSearchHint}…'
                          : AppLocalizations.of(context).searchHint),
                hintStyle: textTheme.bodyMedium?.copyWith(
                  fontSize: 13,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
        // 有文字才出「✕ 清空」：一下清干净，不用一路退格
        // （线稿 2026-12-29：清空 24 在确认 28 左边，间距 4）。
        AnimatedSize(
          duration: AppMotion.fast,
          curve: AppMotion.ease,
          child: _hasText
              ? Padding(
                  padding: const EdgeInsets.only(
                    right: LayoutSkeleton.searchClearGap,
                  ),
                  child: _SearchClearButton(onTap: _clearSearchText),
                )
              : const SizedBox(width: 0, height: 0),
        ),
        // 聚焦或已输入才出确认按钮；无文字时压暗不可点。
        // 设置态不要确认按钮：这里没有"提交"这个动作。
        AnimatedSize(
          duration: AppMotion.fast,
          curve: AppMotion.ease,
          child: (!widget.settingsMode && (_focused || _hasText))
              ? Padding(
                  padding: const EdgeInsets.only(right: 3),
                  child: _SearchConfirmButton(
                    onTap: _submitFromKeyboard,
                    enabled: _hasText,
                  ),
                )
              : const SizedBox(width: 0, height: 0),
        ),
        const SizedBox(width: LayoutSkeleton.spaceS),
      ],
    );
  }

  /// 搜索框左侧的前导区：
  /// - 未聚焦：放大镜 + 12px 内缩；
  /// - 已聚焦：放大镜整块收起，只留一点点缩进给光标，形成"一个空框"。
  ///
  /// 结果页的「返回」已经上收到左块「‹」（批 5），框里不再放第二个返回箭头。
  Widget _leadingOfSearchField(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedSize(
      duration: AppMotion.fast,
      curve: AppMotion.ease,
      alignment: Alignment.centerLeft,
      child: _focused
          ? const SizedBox(width: 14, height: LayoutSkeleton.topGlassHeight)
          : Padding(
              padding: const EdgeInsets.only(left: 12, right: 8),
              child: Icon(
                Icons.search_rounded,
                size: 17,
                color: scheme.onSurfaceVariant,
              ),
            ),
    );
  }
}

/// 搜索框里的「✕ 清空」：只在有词时出现，点一下把关键词清干净。
///
/// 底底板常显（alpha .10），悬停提到 .18 —— 它是个实打实能点的动作，
/// 不像确认按钮那样可以压在灰底上（线稿 2026-12-29）。
class _SearchClearButton extends StatefulWidget {
  const _SearchClearButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_SearchClearButton> createState() => _SearchClearButtonState();
}

class _SearchClearButtonState extends State<_SearchClearButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: '清空关键词',
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.ease,
            width: LayoutSkeleton.searchClearSize,
            height: LayoutSkeleton.searchClearSize,
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: _hover ? .18 : .10),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.close_rounded,
              size: 13,
              color: scheme.onSurface.withValues(alpha: _hover ? .90 : .62),
            ),
          ),
        ),
      ),
    );
  }
}

/// 搜索框右侧的确认按钮：聚焦即出现，点它等价于回车；没有关键词时压暗不可点。
class _SearchConfirmButton extends StatefulWidget {
  const _SearchConfirmButton({required this.onTap, this.enabled = true});

  final VoidCallback onTap;
  final bool enabled;

  @override
  State<_SearchConfirmButton> createState() => _SearchConfirmButtonState();
}

class _SearchConfirmButtonState extends State<_SearchConfirmButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = widget.enabled;
    return Tooltip(
      message: '搜索（Enter）',
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.text,
        onEnter: (_) {
          if (enabled) setState(() => _hover = true);
        },
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? widget.onTap : null,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.ease,
            width: LayoutSkeleton.searchConfirmSize,
            height: LayoutSkeleton.searchConfirmSize,
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(
                alpha: enabled && _hover ? .10 : .045,
              ),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.arrow_forward_rounded,
              size: 16,
              color: scheme.onSurface.withValues(
                alpha: enabled ? (_hover ? .92 : .72) : .28,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 功能区里的圆形图标按钮：比窗口三按钮稍大，但同样不铺底板。
class _TopIconButton extends StatefulWidget {
  const _TopIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_TopIconButton> createState() => _TopIconButtonState();
}

class _TopIconButtonState extends State<_TopIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.ease,
            width: LayoutSkeleton.topBarIconButtonSize,
            height: LayoutSkeleton.topBarIconButtonSize,
            margin: const EdgeInsets.symmetric(horizontal: 1),
            decoration: BoxDecoration(
              color: _hover
                  ? scheme.onSurface.withValues(alpha: .07)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(widget.icon, size: 18, color: scheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}

/// 左块里的「‹ / ›」：32×32 圆角方，悬停铺一层极浅底，不可点时压到 28%。
///
/// 语义按浏览器那套：‹ 回上一层（内层页 / 结果页），
/// › 把刚退出的搜索结果原样拉回来（快照还在才有）。
class _NavArrow extends StatefulWidget {
  const _NavArrow({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  State<_NavArrow> createState() => _NavArrowState();
}

class _NavArrowState extends State<_NavArrow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = widget.onTap != null;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) {
          if (enabled) setState(() => _hover = true);
        },
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.ease,
            width: 32,
            height: 32,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: enabled && _hover
                  ? scheme.onSurface.withValues(alpha: .10)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
            child: Icon(
              widget.icon,
              size: 16,
              color: scheme.onSurface.withValues(
                alpha: enabled ? (_hover ? .92 : .62) : .26,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 左块品牌标：可点 → 设置页的「关于」分类。
///
/// 命中区 32×32（品牌标本体 28，留 2 的四边余量），悬停给一圈极淡的
/// 玻璃底，和旁边 ‹ › 的悬停语言一致；不放大、不位移。
class _BrandButton extends StatefulWidget {
  const _BrandButton({this.onTap});

  final VoidCallback? onTap;

  @override
  State<_BrandButton> createState() => _BrandButtonState();
}

class _BrandButtonState extends State<_BrandButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = widget.onTap != null;
    return Tooltip(
      message: '关于 Cielora（设置 · 关于）',
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) {
          if (enabled) setState(() => _hover = true);
        },
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.ease,
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: enabled && _hover
                  ? scheme.onSurface.withValues(alpha: .10)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
            child: const Center(child: BrandMark(size: 28)),
          ),
        ),
      ),
    );
  }
}
