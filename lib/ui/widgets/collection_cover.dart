import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design_tokens.dart';
import 'retryable_network_image.dart';

/// 封面六态（发现页 C-1 线稿 §5.6）。
///
/// 规则只有一句：**任何卡面都不能出现「框里什么都没有、只有下面一行字」**。
/// 于是所有封面位都从这个组件出图，按手上有什么素材落成六种状态之一：
///
/// | 态 | 条件 | 渲染 |
/// |---|---|---|
/// | ① 单图铺满 | 1 张 | 图 cover |
/// | ② 2×2 拼贴 | ≥4 张 | 4 格等分 |
/// | ③ 一大 + 半幅 | 2–3 张 | 左大 + 右侧格 |
/// | ④ 首字色块 | 0 张 | 深底 + 标题首字 |
/// | ⑤ 骨架 | 加载中 | 灰底 + 大块 + 两条短条，超 800ms 才出现 |
/// | ⑥ 源未提供 | 明确知道这份内容没封面 | 虚线框 + 一句说明 |
///
/// 组件**不发起任何网络请求、不读数据**：素材由调用方传进来。
/// 没有“源有没有封面能力”这种标记，所以 ⑥ 的语义是「这个源在这一榜上
/// 没给封面」——由调用方在拿到条目但 `coverUrl` 为空时置 [sourceMissing]。
enum CoverState { single, collage, duo, mono, skeleton, missing }

CoverState coverStateOf({
  required int coverCount,
  required bool loading,
  required bool sourceMissing,
}) {
  if (loading) return CoverState.skeleton;
  if (sourceMissing) return CoverState.missing;
  if (coverCount >= 4) return CoverState.collage;
  if (coverCount >= 2) return CoverState.duo;
  if (coverCount == 1) return CoverState.single;
  return CoverState.mono;
}

class CollectionCover extends StatelessWidget {
  const CollectionCover({
    super.key,
    required this.title,
    this.covers = const <String?>[],
    this.size,
    this.radius = 9,
    this.loading = false,
    this.sourceMissing = false,
    this.cacheWidth,
  });

  /// 标题：④ 态取首字，哈希取色也用它。
  final String title;

  /// 可用的封面地址（调用方负责过滤，组件再兜一层空串）。
  final List<String?> covers;

  /// 边长；null 时按父给的宽度撑成 1:1。
  final double? size;

  final double radius;

  /// ⑤ 骨架态。
  final bool loading;

  /// ⑥ 源未提供封面（拿到条目但确实没图）。
  final bool sourceMissing;

  /// 解码缓存宽度，按现有约定一律带。
  final int? cacheWidth;

  List<String> get _urls => covers
      .whereType<String>()
      .map((url) => url.trim())
      .where((url) => url.isNotEmpty)
      .toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final urls = _urls;
    final state = coverStateOf(
      coverCount: urls.length,
      loading: loading,
      sourceMissing: sourceMissing,
    );
    final child = switch (state) {
      CoverState.single => _single(urls.first),
      CoverState.collage => _collage(urls.take(4).toList(growable: false), 2),
      CoverState.duo => _duo(urls.take(3).toList(growable: false)),
      CoverState.mono => _mono(),
      CoverState.skeleton => _CoverSkeleton(radius: radius),
      CoverState.missing => _MissingCover(radius: radius),
    };

    final box = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: child,
    );
    if (size == null) return AspectRatio(aspectRatio: 1, child: box);
    return SizedBox(width: size, height: size, child: box);
  }

  Widget _image(String url, {double? width, double? height}) {
    // 底下一层永远是首字色块：图没到就露着它（不会先空一块），图到了再盖上去。
    // 走 RetryableNetworkImage 而不是 Image.network：网易云的封面在
    // HttpClient 头里带 User-Agent 才给图，裸 Image.network 一律 403，
    // 于是「源明明给了封面、这里却全是灰块」。
    return Stack(
      fit: StackFit.expand,
      children: [
        _mono(),
        RetryableNetworkImage(
          url: url,
          width: width,
          height: height,
          cacheWidth: cacheWidth,
          placeholderBuilder: (_) => const SizedBox.shrink(),
        ),
      ],
    );
  }

  /// 撑满父给的格子。
  Widget _filled(String url) => SizedBox.expand(child: _image(url));

  Widget _single(String url) => _filled(url);

  /// 2×2 等分拼贴（榜单/歌单/分类都用这个）。
  Widget _collage(List<String> urls, double gap) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.maxWidth;
        final cell = (side - gap) / 2;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final url in urls)
              SizedBox(width: cell, height: cell, child: _filled(url)),
            // 不足 4 张时（理论上不会走到）用首字块补齐，不留白。
            for (var i = urls.length; i < 4; i++)
              SizedBox(width: cell, height: cell, child: _mono()),
          ],
        );
      },
    );
  }

  /// 一大 + 右侧半幅：3 张时右侧两格，2 张时右侧一格撑满。
  Widget _duo(List<String> urls) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.maxWidth;
        const gap = 2.0;
        final bigWidth = (side - gap) / 2;
        final smallWidth = side - bigWidth - gap;
        final smallHeight = urls.length >= 3
            ? (side - gap) / 2
            : side;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: bigWidth,
              height: side,
              child: _filled(urls.first),
            ),
            const SizedBox(width: gap),
            SizedBox(
              width: smallWidth,
              child: Column(
                children: [
                  SizedBox(
                    height: smallHeight,
                    width: smallWidth,
                    child: _filled(urls[1]),
                  ),
                  if (urls.length >= 3) ...[
                    const SizedBox(height: gap),
                    SizedBox(
                      height: smallHeight,
                      width: smallWidth,
                      child: _filled(urls[2]),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// ④ 首字色块：深底 + 白色首字（约 0.36 边长）。
  Widget _mono() {
    final text = title.trim().isEmpty ? '音' : title.trim();
    final head = text.characters.first;
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = size ?? constraints.maxWidth;
        final fontSize = math.max(14.0, side * 0.36).clamp(14.0, 120.0);
        return ColoredBox(
          color: AppPalette.coverOf(text),
          child: Center(
            child: Text(
              head,
              style: TextStyle(
                fontSize: fontSize,
                height: 1,
                fontWeight: FontWeight.w800,
                color: const Color(0xFFEEF1F5),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// ⑤ 骨架：先静止 800ms 再开始扫光，避免「闪一下」。
class _CoverSkeleton extends StatefulWidget {
  const _CoverSkeleton({required this.radius});

  final double radius;

  @override
  State<_CoverSkeleton> createState() => _CoverSkeletonState();
}

class _CoverSkeletonState extends State<_CoverSkeleton>
    with SingleTickerProviderStateMixin {
  static const Duration _delay = Duration(milliseconds: 800);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );
  Timer? _timer;
  bool _active = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_delay, () {
      if (!mounted) return;
      setState(() => _active = true);
      _controller.repeat();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = scheme.surfaceContainerHighest.withValues(alpha: .55);
    final bar = scheme.onSurface.withValues(alpha: .07);
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.maxWidth;
        final pad = side * .085;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: base,
            borderRadius: BorderRadius.circular(widget.radius),
          ),
          child: Stack(
            children: [
              Positioned(
                left: pad,
                top: pad,
                width: side - pad * 2,
                height: side * .54,
                child: _bar(bar, side * .04),
              ),
              Positioned(
                left: pad,
                bottom: pad + side * .12,
                width: (side - pad * 2) * .68,
                height: side * .06,
                child: _bar(bar, side * .03),
              ),
              Positioned(
                left: pad,
                bottom: pad,
                width: (side - pad * 2) * .45,
                height: side * .06,
                child: _bar(bar, side * .03),
              ),
              if (_active)
                Positioned.fill(
                  child: AnimatedBuilder(
                    key: const ValueKey('cover-shimmer'),
                    animation: _controller,
                    builder: (context, _) {
                      return FractionalTranslation(
                        translation: Offset(_controller.value * 2 - 1, 0),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.white.withValues(alpha: 0),
                                Colors.white.withValues(alpha: .55),
                                Colors.white.withValues(alpha: 0),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _bar(Color color, double radius) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

/// ⑥ 源未提供封面：虚线框 + 一句说明，不假装有、也不留纯白。
class _MissingCover extends StatelessWidget {
  const _MissingCover({required this.radius});

  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = scheme.onSurfaceVariant.withValues(alpha: .45);
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.maxWidth;
        final compact = side < 90;
        return CustomPaint(
          painter: _DashedBoxPainter(
            color: color,
            radius: radius,
            fill: scheme.surfaceContainerHighest.withValues(alpha: .35),
          ),
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(side * .1),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.hide_image_outlined,
                    size: compact ? 14 : math.max(16.0, side * .18),
                    color: color,
                  ),
                  if (!compact) ...[
                    SizedBox(height: side * .04),
                    Text(
                      '源未提供封面',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: math.max(10.0, side * .068),
                        height: 1.3,
                        color: color,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DashedBoxPainter extends CustomPainter {
  const _DashedBoxPainter({
    required this.color,
    required this.radius,
    required this.fill,
  });

  final Color color;
  final double radius;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(radius),
    );
    canvas.drawRRect(rrect, Paint()..color = fill);

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()..addRRect(rrect);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + 5, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + 4;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBoxPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.fill != fill;
}
