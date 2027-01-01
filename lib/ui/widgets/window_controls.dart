import 'package:flutter/material.dart';

import '../../controllers/theme_controller.dart';
import '../../services/window_bridge.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';

/// 自绘的窗口三按钮：最小化 / 最大化-还原 / 关闭。
///
/// 窗口去掉系统标题栏后（见 `windows/runner/flutter_window.cpp` 的
/// `WM_NCCALCSIZE`），这三个按钮必须自己画在顶栏最右端，并且要和顶栏等高、
/// 贴着窗口边缘，视觉上才是一条线，而不是「标题栏 + 内容」两层。
///
/// 2027-01-01 拍板「方案 B 等格」：两套风格共用同一套格位——
/// 3 个 26×26 的格子、格距 2、整组占位 82/82，切「标题栏风格」时
/// 右块宽度一格都不动，只是格子里换画法：
/// - [TitleBarStyle.apple]：格子里画 Ø13 圆点，悬停整组才浮出符号；
/// - [TitleBarStyle.windows]：格子里画 22×22 圆角 6 方块（图标 13），
///   单选一层 hover 底（关闭仍是 Windows 红）。
class WindowControls extends StatefulWidget {
  const WindowControls({
    super.key,
    this.barHeight = LayoutSkeleton.topBarHeight,
  });

  /// 按钮区高度，和顶栏玻璃件一致，这样悬停底色能居中在玻璃里。
  final double barHeight;

  @override
  State<WindowControls> createState() => _WindowControlsState();
}

class _WindowControlsState extends State<WindowControls> {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    if (!WindowBridge.isSupported) return;
    // 用户用系统快捷键（Win+↑）或拖到屏幕边缘最大化时，图标也要跟着换。
    WindowBridge.onMaximizedChanged = _onMaximizedChanged;
    WindowBridge.isMaximized().then((value) {
      if (mounted && value != _maximized) setState(() => _maximized = value);
    });
  }

  void _onMaximizedChanged(bool value) {
    if (!mounted || value == _maximized) return;
    setState(() => _maximized = value);
  }

  @override
  void dispose() {
    if (WindowBridge.isSupported) WindowBridge.onMaximizedChanged = null;
    super.dispose();
  }

  Future<void> _toggleMaximize() async {
    final next = await WindowBridge.toggleMaximize();
    if (mounted && next != _maximized) setState(() => _maximized = next);
  }

  @override
  Widget build(BuildContext context) {
    // 只有 Windows 是无边框自绘；其他平台保留系统标题栏，这里不出按钮。
    if (!WindowBridge.isSupported) return const SizedBox.shrink();

    // 自己订阅一次主题控制器：设置页改完风格立刻换形态，
    // 不依赖上层（外壳/路由）碰巧重建。
    final controller = ThemeController.maybeInstance;
    if (controller == null) return _apple(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => controller.titleBarStyle == TitleBarStyle.apple
          ? _apple(context)
          : _windows(context),
    );
  }

  // ------------------------------------------------------------ 苹果三圆点
  Widget _apple(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(
        left: AppWindowChrome.gapToIcons,
        right: AppWindowChrome.rightInset,
      ),
      child: _TrafficLights(
        height: widget.barHeight,
        maximized: _maximized,
        onMinimize: WindowBridge.minimize,
        onToggleMaximize: _toggleMaximize,
        onClose: WindowBridge.close,
      ),
    );
  }

  // ------------------------------------------------------------ Windows 方块
  Widget _windows(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = scheme.onSurface.withValues(alpha: .72);
    final inkHover = scheme.onSurface.withValues(alpha: .94);

    // 和苹果那套**同一对内外边距**（左 8 / 右 12），否则两套格位一样宽、
    // 整体却会左右差 12px，切样式时整组视觉位置还是跳。
    return Padding(
      padding: const EdgeInsets.only(
        left: AppWindowChrome.gapToIcons,
        right: AppWindowChrome.rightInset,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _WindowCell(
            tooltip: '最小化',
            hoverColor: scheme.onSurface.withValues(alpha: .16),
            ink: ink,
            inkHover: inkHover,
            onTap: WindowBridge.minimize,
            icon: Icons.remove_rounded,
          ),
          const SizedBox(width: AppWindowChrome.cellGap),
          _WindowCell(
            tooltip: _maximized ? '向下还原' : '最大化',
            hoverColor: scheme.onSurface.withValues(alpha: .16),
            ink: ink,
            inkHover: inkHover,
            onTap: _toggleMaximize,
            icon: _maximized
                ? Icons.filter_none_rounded
                : Icons.crop_square_rounded,
            iconSize: _maximized
                ? AppWindowChrome.squareIconSize - 2
                : AppWindowChrome.squareIconSize - 1,
          ),
          const SizedBox(width: AppWindowChrome.cellGap),
          _WindowCell(
            tooltip: '关闭',
            hoverColor: const Color(0xFFE81123),
            ink: ink,
            inkHover: Colors.white,
            onTap: WindowBridge.close,
            icon: Icons.close_rounded,
            iconSize: AppWindowChrome.squareIconSize + 1,
          ),
        ],
      ),
    );
  }
}

/// 三圆点整组。悬停判定放在整组上：鼠标进到任意一颗，三颗一起浮出符号。
class _TrafficLights extends StatefulWidget {
  const _TrafficLights({
    required this.height,
    required this.maximized,
    required this.onMinimize,
    required this.onToggleMaximize,
    required this.onClose,
  });

  final double height;
  final bool maximized;
  final VoidCallback onMinimize;
  final Future<void> Function() onToggleMaximize;
  final VoidCallback onClose;

  @override
  State<_TrafficLights> createState() => _TrafficLightsState();
}

class _TrafficLightsState extends State<_TrafficLights> {
  bool _groupHover = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 深色底上原色太抢眼，压一档；浅色用原色。
    final colors =
        isDark ? AppWindowChrome.trafficSoft : AppWindowChrome.trafficLoud;

    // 顺序按 Windows 的操作逻辑：最小 / 最大 / 关（2026-12-31 拍板）。
    // 颜色仍用红黄绿，只是跟着动作走：最小=黄、最大=绿、关=红。
    final items = <_TrafficSpec>[
      _TrafficSpec(
        color: colors[1],
        symbol: Icons.remove_rounded,
        tooltip: '最小化',
        onTap: widget.onMinimize,
      ),
      _TrafficSpec(
        color: colors[2],
        // 顺序既然按 Windows 走，符号也按 Windows 认：方形=最大化、双框=还原。
        symbol: widget.maximized
            ? Icons.filter_none_rounded
            : Icons.crop_square_rounded,
        symbolSize: 7,
        tooltip: widget.maximized ? '向下还原' : '最大化',
        onTap: () => widget.onToggleMaximize(),
      ),
      _TrafficSpec(
        color: colors[0],
        symbol: Icons.close_rounded,
        symbolSize: 7,
        tooltip: '关闭',
        onTap: widget.onClose,
      ),
    ];

    return SizedBox(
      height: widget.height,
      child: MouseRegion(
        cursor: SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _groupHover = true),
        onExit: (_) => setState(() => _groupHover = false),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(width: AppWindowChrome.cellGap),
              _TrafficDot(item: items[i], showSymbol: _groupHover),
            ],
          ],
        ),
      ),
    );
  }
}

class _TrafficSpec {
  const _TrafficSpec({
    required this.color,
    required this.symbol,
    required this.tooltip,
    required this.onTap,
    this.symbolSize = 8,
  });

  final Color color;
  final IconData symbol;
  final String tooltip;
  final VoidCallback onTap;

  /// 符号在 13 圆点里的字号；方形/叉形要比横线小一点才不撑满。
  final double symbolSize;
}

/// 单颗圆点。命中区就是一个 26×26 的格子（方案 B 的格位），圆点 13 居中。
class _TrafficDot extends StatefulWidget {
  const _TrafficDot({required this.item, required this.showSymbol});

  final _TrafficSpec item;
  final bool showSymbol;

  @override
  State<_TrafficDot> createState() => _TrafficDotState();
}

class _TrafficDotState extends State<_TrafficDot> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final visible = widget.showSymbol;
    return Tooltip(
      message: widget.item.tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.item.onTap,
          child: SizedBox(
            width: AppWindowChrome.hitWidth,
            height: AppWindowChrome.hitHeight,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: AppWindowChrome.dotDiameter,
                height: AppWindowChrome.dotDiameter,
                decoration: BoxDecoration(
                  color: widget.item.color.withValues(alpha: _hover ? 1 : .92),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.black.withValues(alpha: .08),
                  ),
                ),
                alignment: Alignment.center,
                child: visible
                    ? Icon(
                        widget.item.symbol,
                        size: widget.item.symbolSize,
                        color: Colors.black.withValues(alpha: .55),
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 一个 Windows 格子：26×26 命中，里面画 22×22 圆角 6 的方块，
/// 悬停只亮这一颗（关闭是 Windows 红）；和苹果圆点共用同一格位。
class _WindowCell extends StatefulWidget {
  const _WindowCell({
    required this.tooltip,
    required this.hoverColor,
    required this.ink,
    required this.inkHover,
    required this.onTap,
    required this.icon,
    this.iconSize = AppWindowChrome.squareIconSize,
  });

  final String tooltip;
  final Color hoverColor;
  final Color ink;
  final Color inkHover;
  final VoidCallback onTap;
  final IconData icon;
  final double iconSize;

  @override
  State<_WindowCell> createState() => _WindowCellState();
}

class _WindowCellState extends State<_WindowCell> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: SizedBox.square(
            dimension: AppWindowChrome.cell,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: AppWindowChrome.squareSize,
                height: AppWindowChrome.squareSize,
                decoration: BoxDecoration(
                  color: _hover ? widget.hoverColor : Colors.transparent,
                  borderRadius: BorderRadius.circular(
                    AppWindowChrome.squareRadius,
                  ),
                ),
                child: Icon(
                  widget.icon,
                  size: widget.iconSize,
                  color: _hover ? widget.inkHover : widget.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
