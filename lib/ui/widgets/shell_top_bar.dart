import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../services/window_bridge.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';
import 'source_status_chip.dart';
import 'window_controls.dart';

/// 外壳顶栏：左边「问候行 + 音源徽标」，右边「功能区」。
///
/// 三块职责分清楚：
/// 1. 问候行是固定信息，随窗口宽度自适应，太窄就省略号，不换行；
/// 2. 功能区只放「全局且和听歌无关」的东西——搜索、日夜切换、设置、窗口三按钮；
/// 3. 导航栏不再放设置，它只管听歌的四个入口。
///
/// 窗口是无边框的（Windows 自绘），所以这条顶栏直接贴着窗口上沿，
/// 三按钮也贴着右上角，整体视觉是一条线而不是两层。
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
    this.innerTitle,
    this.onBackFromInner,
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

  /// 内容区里是否压着二级页：非空时左侧问候行换成「← 标题」。
  final String? innerTitle;

  /// 点「← 标题」回到上一页（内容区内层路由栈）。
  final VoidCallback? onBackFromInner;

  @override
  State<ShellTopBar> createState() => _ShellTopBarState();
}

class _ShellTopBarState extends State<ShellTopBar> {
  Timer? _ticker;
  bool _focused = false;

  /// 搜索框里有没有内容：有内容才在右侧出确认按钮。
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _hasText = widget.searchController.text.trim().isNotEmpty;
    widget.searchController.addListener(_onTextChanged);
    // 问候行带时间，每 20 秒对齐一次就够了，不需要每秒重建。
    _ticker = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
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
    _ticker?.cancel();
    widget.searchController.removeListener(_onTextChanged);
    widget.searchFocusNode.removeListener(_onFocusChanged);
    super.dispose();
  }

  String get _greeting {
    final hour = DateTime.now().hour;
    if (hour < 5) return '夜深了';
    if (hour < 11) return '早上好';
    if (hour < 14) return '中午好';
    if (hour < 18) return '下午好';
    return '晚上好';
  }

  String get _clock {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  /// 宽格式：晚上好，21:47 · 12 月 27 日 · 星期日
  String get _fullLine {
    final now = DateTime.now();
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    return '$_greeting，$_clock · ${now.month} 月 ${now.day} 日 · '
        '星期${weekdays[now.weekday - 1]}';
  }

  /// 紧凑格式：内容区窄于 860 时启用，保证 1024 宽下不出现省略号。
  /// 晚上好 · 21:47 · 12/27 周日
  String get _compactLine {
    final now = DateTime.now();
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    return '$_greeting · $_clock · ${now.month}/${now.day} '
        '周${weekdays[now.weekday - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final contentWidth = SkeletonScope.widthOf(context);

    // 搜索框不占满：按内容区宽度取比例，再夹到上下限（docs §2.1）。
    final searchWidth =
        (contentWidth *
                (widget.searchMode
                    ? LayoutSkeleton.searchWidthRatioSearching
                    : LayoutSkeleton.searchWidthRatio))
            .clamp(
              widget.searchMode
                  ? LayoutSkeleton.searchWidthMinSearching
                  : LayoutSkeleton.searchWidthMin,
              widget.searchMode
                  ? LayoutSkeleton.searchWidthMaxSearching
                  : LayoutSkeleton.searchWidthMax,
            );

    return SizedBox(
      height: LayoutSkeleton.topBarHeight,
      // 拖动层包在外层：标题/文字是段落，会自己吃掉命中测试，
      // 垫在下面的透明层只能接到两侧窄缝。包在外层时，
      // 搜索框、图标按钮、窗口三按钮仍先命中自己。
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) => WindowBridge.startDrag(),
        child: Stack(
          children: [
            Row(
              children: [
                // -------------------------------------------- 问候行 + 音源徽标
                Expanded(
                  child: _greetingBlock(
                    context,
                    compact:
                        contentWidth < LayoutSkeleton.greetingCompactBreakpoint,
                  ),
                ), // -------------------------------------------------- 功能区
                _searchField(context, searchWidth),
                const SizedBox(width: LayoutSkeleton.spaceXs),
                _TopIconButton(
                  tooltip: isDark ? '切换到白天' : '切换到夜间',
                  icon: isDark
                      ? Icons.light_mode_rounded
                      : Icons.dark_mode_rounded,
                  onTap: widget.onToggleBrightness,
                ),
                _TopIconButton(
                  tooltip: '设置',
                  icon: Icons.settings_outlined,
                  onTap: widget.onOpenSettings,
                ),
                const SizedBox(width: LayoutSkeleton.spaceXs),
                // 贴着窗口右上角，和顶栏等高。
                const WindowControls(),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 问候块兼作窗口拖动区：文本这块没有别的交互，按住能拖、双击能最大化。
  /// 徽标紧跟在文本后面（不是被推到最右），两者一起靠左。
  ///
  /// 内容区压着二级页时整块换成「← 标题」：标题同样能拖窗口、双击最大化，
  /// 左侧箭头是唯一的返回入口（docs §2.3 方案 A）。
  Widget _greetingBlock(BuildContext context, {required bool compact}) {
    final title = widget.innerTitle;
    if (title != null) return _innerTitleBlock(context, title);
    // 搜索快照还在时（搜索条保持「← 词 →」形态）问候行让位：
    // 顶栏一条只读一处，不和搜索条抢注意力。空白仍归外层拖动层。
    if (widget.searchMode) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        Flexible(
          flex: 999,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanStart: (_) => WindowBridge.startDrag(),
            // 无边框窗口丢掉了系统「双击标题栏最大化」，这里补回来。
            onDoubleTap: () => WindowBridge.toggleMaximize(),
            child: Padding(
              padding: const EdgeInsets.only(
                left: LayoutSkeleton.topBarPaddingLeft,
                right: LayoutSkeleton.spaceXs,
              ),
              child: Text(
                compact ? _compactLine : _fullLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium?.copyWith(
                  fontSize: LayoutSkeleton.greetingFontSize,
                  letterSpacing: LayoutSkeleton.greetingLetterSpacing,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface.withValues(alpha: .88),
                ),
              ),
            ),
          ),
        ),
        // 徽标比问候行小一档，状态只用圆点表达；紧随问候行，不顶到最右。
        const SourceStatusChip(compact: true, showCount: false),
        const Spacer(),
      ],
    );
  }

  /// 二级页标题块：「← 标题」。占的宽度和问候行一致，右侧功能区不跳位。
  ///
  /// 标题字号比问候行高一档（18 vs 15）：这里是唯一的「我在哪」提示，
  /// 太小会和状态文字糊成一片（用户 2026-12-28 拍板）。
  Widget _innerTitleBlock(BuildContext context, String title) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        _InnerBackButton(tooltip: '返回（Esc）', onTap: widget.onBackFromInner),
        Flexible(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanStart: (_) => WindowBridge.startDrag(),
            onDoubleTap: () => WindowBridge.toggleMaximize(),
            child: Padding(
              padding: const EdgeInsets.only(
                left: LayoutSkeleton.spaceXs,
                right: LayoutSkeleton.spaceXs,
              ),
              child: Text(
                title,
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
          ),
        ),
        const Spacer(),
      ],
    );
  }

  Widget _searchField(BuildContext context, double width) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final highlighted = _focused || widget.searchMode;

    return SizedBox(
      width: width,
      height: LayoutSkeleton.topBarSearchHeight,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.ease,
        decoration: BoxDecoration(
          color: scheme.onSurface.withValues(alpha: _focused ? .07 : .045),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: highlighted
                ? scheme.onSurface.withValues(alpha: .26)
                : scheme.onSurface.withValues(alpha: .10),
          ),
        ),
        child: Row(
          children: [
            // 单框：一个输入框就是一个整体，聚焦时左侧图标让位给光标。
            _leadingOfSearchField(context),
            Expanded(
              child: Focus(
                // 回车提交的双保险：TextField 的 onSubmitted 偶尔拿不到
                // （输入法组合态、桌面上某些键盘来源），这里在输入框上一层
                // 直接收 Enter 键事件，两条路谁先到谁提交，重复由去重兜住。
                onKeyEvent: (node, event) {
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
                  onSubmitted: (_) => _submitFromKeyboard(),
                  style: textTheme.bodyMedium?.copyWith(fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintText: _focused ? '' : AppLocalizations.of(context).searchHint,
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
            AnimatedSize(
              duration: AppMotion.fast,
              curve: AppMotion.ease,
              child: (_focused || _hasText)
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
        ),
      ),
    );
  }

  /// 搜索框左侧的前导区：
  /// - 结果页：常驻返回箭头；
  /// - 首页未聚焦：放大镜 + 12px 内缩；
  /// - 首页已聚焦：放大镜整块收起，只留一点点缩进给光标，形成"一个空框"。
  Widget _leadingOfSearchField(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (widget.searchMode) {
      return _InlineIconButton(
        tooltip: '返回（Esc）',
        icon: Icons.arrow_back_rounded,
        onTap: widget.onExitSearch,
      );
    }
    return AnimatedSize(
      duration: AppMotion.fast,
      curve: AppMotion.ease,
      alignment: Alignment.centerLeft,
      child: _focused
          ? const SizedBox(width: 14, height: LayoutSkeleton.topBarSearchHeight)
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

/// 顶栏左侧的「←」：只有内容区压着二级页时才出现，点它回上一层。
class _InnerBackButton extends StatefulWidget {
  const _InnerBackButton({required this.tooltip, required this.onTap});

  final String tooltip;
  final VoidCallback? onTap;

  @override
  State<_InnerBackButton> createState() => _InnerBackButtonState();
}

class _InnerBackButtonState extends State<_InnerBackButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 30,
            height: 30,
            margin: const EdgeInsets.only(
              left: LayoutSkeleton.topBarPaddingLeft,
            ),
            decoration: BoxDecoration(
              color: _hover
                  ? scheme.onSurface.withValues(alpha: .07)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.arrow_back_rounded,
              size: 19,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// 搜索框内部的返回箭头：尺寸比外面小一档，别把输入框高度顶起来。
class _InlineIconButton extends StatefulWidget {
  const _InlineIconButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_InlineIconButton> createState() => _InlineIconButtonState();
}

class _InlineIconButtonState extends State<_InlineIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            // 线稿 2026-12-29 定 24：与右侧 ✕ 同尺寸，一左一右对称。
            width: LayoutSkeleton.searchClearSize,
            height: LayoutSkeleton.searchClearSize,
            margin: const EdgeInsets.only(left: 2),
            decoration: BoxDecoration(
              color: _hover
                  ? scheme.onSurface.withValues(alpha: .07)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(widget.icon, size: 15, color: scheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}
