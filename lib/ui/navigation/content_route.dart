import 'package:flutter/material.dart';

import '../../dev/frame_probe.dart';

/// 内层路由的标题。
///
/// [optionalOnWide] 为真表示：这一页在**宽屏下自带标题**（集合页的左栏），
/// 外壳顶栏就别再写一遍。窄屏没有左栏，标题仍由顶栏承担。
class InnerPageTitle {
  const InnerPageTitle(this.text, {this.optionalOnWide = false});

  final String text;
  final bool optionalOnWide;

  @override
  bool operator ==(Object other) =>
      other is InnerPageTitle &&
      other.text == text &&
      other.optionalOnWide == optionalOnWide;

  @override
  int get hashCode => Object.hash(text, optionalOnWide);
}

/// 内容区二级页路由：标题交给外壳顶栏（「← 标题」）。
///
/// 外壳在内容区挂了自己的内层 Navigator（见 docs/information-architecture.md §2.5），
/// 二级页只占展示区，导航栏 / 顶栏 / 播放条常驻。顶栏的标题不是页面自己画的，
/// 而是内层路由的 [RouteSettings.name]——所以凡是进内层的 push 都必须带上真实标题，
/// 否则顶栏只能兜底显示「返回」。
///
/// 用法：
/// ```dart
/// Navigator.of(context).push(
///   contentRoute(title: '每日推荐', builder: (_) => SourceCatalogPage(...)),
/// );
/// ```
///
/// [titleOptionalOnWide]：给「宽屏下左栏自带标题」的集合页用（每日推荐 / 歌单详情 /
/// 最近播放）。宽屏时顶栏中段留空，只当拖动把手；窄屏仍显示标题。
///
/// 转场刻意**不用** [MaterialPageRoute]：Windows 上 Material 的默认转场是
/// `ZoomPageTransitionsBuilder`（`page_transitions_theme.dart:767`），它把整页
/// 从 0.85 缩放并淡入 300ms，每帧都要对整窗重绘合成；而外壳里常驻 7 处
/// `BackdropFilter`，缩放期间整窗模糊要反复重算，点击后就会出现「停一拍再进去」。
/// 这里换成 160ms 淡入 + 8px 上移，不缩放、不整页缩放重绘。
Route<T> contentRoute<T>({
  required String title,
  required WidgetBuilder builder,
  bool titleOptionalOnWide = false,
}) {
  final probe = frameProbeEnabled ? (Stopwatch()..start()) : null;
  return _ContentRoute<T>(
    settings: RouteSettings(
      name: title,
      arguments: titleOptionalOnWide ? const {'titleOptionalOnWide': true} : null,
    ),
    builder: (context) {
      final page = builder(context);
      if (probe == null) return page;
      return _FirstFrameProbe(
        stopwatch: probe,
        title: title,
        child: page,
      );
    },
  );
}

class _ContentRoute<T> extends PageRouteBuilder<T> {
  _ContentRoute({
    required RouteSettings settings,
    required WidgetBuilder builder,
  }) : super(
          settings: settings,
          transitionDuration: const Duration(milliseconds: 160),
          reverseTransitionDuration: const Duration(milliseconds: 140),
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.010),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              ),
            );
          },
        );
}

/// 诊断构建专用：记录「push 调用 → 二级页首帧挂载」的毫秒数。
class _FirstFrameProbe extends StatefulWidget {
  const _FirstFrameProbe({
    required this.stopwatch,
    required this.title,
    required this.child,
  });

  final Stopwatch stopwatch;
  final String title;
  final Widget child;

  @override
  State<_FirstFrameProbe> createState() => _FirstFrameProbeState();
}

class _FirstFrameProbeState extends State<_FirstFrameProbe> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      probeLog(
        'firstFrame title=${widget.title} '
        'ms=${widget.stopwatch.elapsedMilliseconds}',
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
