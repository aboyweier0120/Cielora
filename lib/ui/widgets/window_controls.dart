import 'package:flutter/material.dart';

import '../../services/window_bridge.dart';
import '../layout/skeleton.dart';

/// 自绘的窗口三按钮：最小化 / 最大化-还原 / 关闭。
///
/// 窗口去掉系统标题栏后（见 `windows/runner/flutter_window.cpp` 的
/// `WM_NCCALCSIZE`），这三个按钮必须自己画在顶栏最右端，并且要和顶栏等高、
/// 贴着窗口边缘，视觉上才是一条线，而不是「标题栏 + 内容」两层。
class WindowControls extends StatefulWidget {
  const WindowControls({
    super.key,
    this.barHeight = LayoutSkeleton.topBarHeight,
    this.buttonWidth = 46,
  });

  /// 按钮区高度，和顶栏一致，这样悬停底色能铺满整条。
  final double barHeight;

  /// 单个按钮宽度。Windows 原生的比例大约是按 96% 缩放算 46 宽。
  final double buttonWidth;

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

    final scheme = Theme.of(context).colorScheme;
    final hover = scheme.onSurface.withValues(alpha: .07);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _WindowCapButton(
          tooltip: '最小化',
          width: widget.buttonWidth,
          height: widget.barHeight,
          hoverColor: hover,
          onTap: WindowBridge.minimize,
          icon: const _CapIcon(Icons.remove_rounded, size: 13),
        ),
        _WindowCapButton(
          tooltip: _maximized ? '向下还原' : '最大化',
          width: widget.buttonWidth,
          height: widget.barHeight,
          hoverColor: hover,
          onTap: _toggleMaximize,
          icon: _maximized
              ? const _CapIcon(Icons.filter_none_rounded, size: 11)
              : const _CapIcon(Icons.crop_square_rounded, size: 12),
        ),
        _WindowCapButton(
          tooltip: '关闭',
          width: widget.buttonWidth,
          height: widget.barHeight,
          hoverColor: const Color(0xFFE81123),
          hoverForeground: Colors.white,
          onTap: WindowBridge.close,
          icon: const _CapIcon(Icons.close_rounded, size: 14),
        ),
      ],
    );
  }
}

/// 细线图标：窗口按钮的图标要比普通按钮细、小，才像系统原生那一套。
class _CapIcon extends StatelessWidget {
  const _CapIcon(this.icon, {required this.size});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Icon(icon, size: size);
  }
}

class _WindowCapButton extends StatefulWidget {
  const _WindowCapButton({
    required this.tooltip,
    required this.width,
    required this.height,
    required this.hoverColor,
    required this.onTap,
    required this.icon,
    this.hoverForeground,
  });

  final String tooltip;
  final double width;
  final double height;
  final Color hoverColor;
  final Color? hoverForeground;
  final VoidCallback onTap;
  final Widget icon;

  @override
  State<_WindowCapButton> createState() => _WindowCapButtonState();
}

class _WindowCapButtonState extends State<_WindowCapButton> {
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
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: widget.width,
            height: widget.height,
            color: _hover ? widget.hoverColor : Colors.transparent,
            alignment: Alignment.center,
            child: widget.hoverForeground != null && _hover
                ? IconTheme.merge(
                    data: IconThemeData(color: widget.hoverForeground),
                    child: widget.icon,
                  )
                : widget.icon,
          ),
        ),
      ),
    );
  }
}
