import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';
import 'state_selector.dart';

/// 播放条外框进度（2027-01-01 定稿：M3 液滴 × M6 外框）。
///
/// 形态定义：
/// - 进度不画在玻璃条里的横线上，而是压在**玻璃条自己的一圈棱边**上：
///   一整圈圆角边，播放时点亮其中一段，没走到的部分只余极淡的轮廓。
/// - 四条边**不一样重**，主次靠“把跟随边压细压暗”做出来，不靠加粗主边：
///   上 2px / 左 2px / 右 1.5px / 下 1px；亮度 .82 / .82 / .55 / .42。
/// - 上沿单向向右推进，下沿同长跟随；右竖边留到最后，上下两头各长一段
///   往中间合拢，收口即整圈闭合。
/// - 头部不是一刀竖切：最后 30px 线性化开，圆角处才不会被切出硬口子。
/// - 前沿骑一滴流动光斑（液滴），停手时才落下。
/// - **只有上沿 13px 高的一条带子接收鼠标**：hover 上沿 2→5px 向下长、
///   浮出滑块与时间胶囊；移开后 320ms 反向，恢复往前的流动。
///
/// 所有笔触都被玻璃自己的圆角轮廓裁剪：外框越出条体（左上角那片其实
/// 没有玻璃面）就会看成“进度条冒出播放卡”。
class PlayerProgressFrame extends StatefulWidget {
  const PlayerProgressFrame({super.key, required this.player});

  final PlayerController player;

  @override
  State<PlayerProgressFrame> createState() => _PlayerProgressFrameState();
}

class _PlayerProgressFrameState extends State<PlayerProgressFrame>
    with TickerProviderStateMixin {
  late final AnimationController _hover = AnimationController(
    vsync: this,
    duration: AppMotion.normal,
  );
  late final AnimationController _retract = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );
  late Listenable _listenable;

  bool _hovered = false;
  bool _dragging = false;
  double? _dragValue;
  Song? _dragSong;
  int? _dragSerial;
  double _lastLive = 0;
  double _retractFrom = 0;
  double _retractTo = 0;

  @override
  void initState() {
    super.initState();
    _rebuildListenable();
    widget.player.positionNotifier.addListener(_onPositionChanged);
  }

  @override
  void didUpdateWidget(covariant PlayerProgressFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player) {
      oldWidget.player.positionNotifier.removeListener(_onPositionChanged);
      widget.player.positionNotifier.addListener(_onPositionChanged);
      _rebuildListenable();
    }
  }

  @override
  void dispose() {
    widget.player.positionNotifier.removeListener(_onPositionChanged);
    _hover.dispose();
    _retract.dispose();
    super.dispose();
  }

  void _rebuildListenable() {
    _listenable = Listenable.merge([
      widget.player,
      widget.player.positionNotifier,
      _hover,
      _retract,
    ]);
  }

  double _liveProgress() {
    final total = widget.player.duration.inMilliseconds;
    if (total <= 0) return 0;
    final ms = widget.player.positionNotifier.value.inMilliseconds;
    return (ms / total).clamp(0.0, 1.0);
  }

  /// 切歌 / 重播时进度会突然从右边跳回左边：捕获这次“倒退”，
  /// 用 160ms 把已亮的那段回抽到起点，而不是硬闪一下。
  void _onPositionChanged() {
    final live = _liveProgress();
    if (live < _lastLive - 0.12) {
      _retractFrom = _lastLive;
      _retractTo = live;
      _retract.forward(from: 0);
    }
    _lastLive = live;
  }

  bool _sameTrack(Song? a, Song? b) {
    if (a == null || b == null) return false;
    return a.source == b.source && a.id == b.id && a.hash == b.hash;
  }

  bool get _dragValid =>
      _dragSong != null &&
      _sameTrack(_dragSong, widget.player.currentSong) &&
      _dragSerial == widget.player.playRequestSerial;

  void _startDrag() {
    _dragSong = widget.player.currentSong;
    _dragSerial = widget.player.playRequestSerial;
    _dragValue = _displayProgress();
  }

  void _seekTo(double value) {
    final total = widget.player.duration.inMilliseconds;
    if (total <= 0 || _dragSong == null) return;
    unawaited(
      widget.player.seek(
        Duration(milliseconds: (value * total).round()),
        expectedSong: _dragSong,
        expectedPlayRequest: _dragSerial,
      ),
    );
  }

  double _displayProgress() {
    if (_retract.isAnimating) {
      return _retractFrom + (_retractTo - _retractFrom) * _retract.value;
    }
    if (_dragging) return _dragValue ?? _liveProgress();
    return _liveProgress();
  }

  String _fmt(Duration d) {
    final total = d.inSeconds.clamp(0, 359999);
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _setHover(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
    if (value) {
      _hover.forward();
    } else {
      _hover.reverse();
    }
  }

  double _valueAt(double dx, double width) {
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    // 浅色主题的播放条已经压成淡紫灰玻璃（ShellGlassPanel strong），底子够深，
    // 两套主题统一用白 ink：进度就是「光沿着棱边往前推进」。
    final ink = dark ? theme.colorScheme.onSurface : Colors.white;
    final surface = dark ? theme.colorScheme.surface : const Color(0xFF8E8AA8);
    return RepaintBoundary(
      child: TickerAwareListenableBuilder(
        listenable: _listenable,
        builder: (context, _) {
          final player = widget.player;
          final duration = player.duration;
          final progress = _displayProgress();
          final shown = _dragging && duration.inMilliseconds > 0
              ? Duration(
                  milliseconds: (progress * duration.inMilliseconds).round(),
                )
              : player.positionNotifier.value;
          return LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: PlayerProgressFramePainter(
                          progress: progress,
                          hoverT: _hover.value,
                          ink: ink,
                          dimInk: dark ? ink : const Color(0xFF3A3557),
                          surface: surface,
                          dark: dark,
                          playing: player.isPlaying,
                          dragging: _dragging,
                          hasSong: player.currentSong != null,
                          timeLabel: '${_fmt(shown)} / ${_fmt(duration)}',
                        ),
                      ),
                    ),
                  ),
                  // 唯一交互区：上沿 13px 高的一条带子，压在控件行上方。
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: LayoutSkeleton.playerFrameHitHeight,
                    child: MouseRegion(
                      cursor: _dragging
                          ? SystemMouseCursors.grabbing
                          : SystemMouseCursors.click,
                      onEnter: (_) => _setHover(true),
                      onExit: (_) => _setHover(false),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (details) {
                          if (player.currentSong == null) return;
                          _startDrag();
                          setState(() {
                            _dragging = true;
                            _dragValue = _valueAt(details.localPosition.dx, width);
                          });
                          _seekTo(_dragValue!);
                          setState(() {
                            _dragging = false;
                            _dragSong = null;
                            _dragSerial = null;
                            _dragValue = null;
                          });
                        },
                        onHorizontalDragStart: (details) {
                          if (player.currentSong == null) return;
                          _startDrag();
                          setState(() {
                            _dragging = true;
                            _dragValue = _valueAt(details.localPosition.dx, width);
                          });
                        },
                        onHorizontalDragUpdate: (details) {
                          if (!_dragging) return;
                          final next = _valueAt(details.localPosition.dx, width);
                          if (!_dragValid) return;
                          setState(() => _dragValue = next);
                        },
                        onHorizontalDragEnd: (details) {
                          if (!_dragging) return;
                          final value = _dragValue ?? 0;
                          final valid = _dragValid;
                          setState(() {
                            _dragging = false;
                            _dragSong = null;
                            _dragSerial = null;
                            _dragValue = null;
                          });
                          if (valid) _seekTo(value);
                        },
                        onHorizontalDragCancel: () {
                          if (!_dragging) return;
                          setState(() {
                            _dragging = false;
                            _dragSong = null;
                            _dragSerial = null;
                            _dragValue = null;
                          });
                        },
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// 外框画笔。公开只为让预览/测试能单独把这一圈画出来对像素，
/// 组件本身仍只通过 [PlayerProgressFrame] 使用它。
class PlayerProgressFramePainter extends CustomPainter {
  PlayerProgressFramePainter({
    required this.progress,
    required this.hoverT,
    required this.ink,
    required this.dimInk,
    required this.surface,
    required this.dark,
    required this.playing,
    required this.dragging,
    required this.hasSong,
    required this.timeLabel,
  });

  final double progress;
  final double hoverT;
  final Color ink;

  /// 未亮那圈的墨色。深色主题里它是「一点点白光」，浅色主题里播放条已压成
  /// 淡紫灰玻璃，未亮要读成「凹进去的空槽」，所以用深紫而不是白。
  final Color dimInk;
  final Color surface;

  /// 深/浅主题两套亮度：深色底靠白线才看得见；同一条黑线压在浅玻璃上
  /// 会变成「印刷描边」，必须整体降一档，并靠内侧白高光撑出厚度。
  final bool dark;
  final bool playing;
  final bool dragging;
  final bool hasSong;
  final String timeLabel;

  /// 外框四条边的粗细：上 2 / 右 1.5 / 下 1 / 左 2。
  static const double _topThickness = LayoutSkeleton.playerFrameTopThickness;
  static const double _leftThickness = LayoutSkeleton.playerFrameLeftThickness;
  static const double _rightThickness =
      LayoutSkeleton.playerFrameRightThickness;
  static const double _bottomThickness =
      LayoutSkeleton.playerFrameBottomThickness;

  /// 已播段亮度：上/左 .82、右 .55、下 .42。
  /// 深浅两套主题现在都用白 ink（浅色播放条已压暗成淡紫灰玻璃），
  /// 所以数值一致；差异只留在投影与高光的强度上。
  double get _lit => .82;
  double get _litRight => .55;
  double get _litBottom => .42;

  /// 未亮整圈：玻璃自己已有一道 1px 棱边，这里只补一点重量，
  /// 两套圆角同心才不会叠出「透镜」双线。
  double get _dimTop => dark ? .26 : .30;
  double get _dimLeft => dark ? .24 : .26;
  double get _dimRight => dark ? .17 : .20;
  double get _dimBottom => dark ? .11 : .16;

  /// 头部化开的长度：圆角处不再被一刀竖切。
  static const double _feather = 24;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    // 框线中心线必须压在玻璃自己的棱边上：矩形向内收 0.5、半径取 20。
    // 之前收 1px、半径 19，两套曲线错开半像素，在圆角处看成一条双线。
    final rect = Rect.fromLTRB(.5, .5, w - .5, h - .5);
    final r = LayoutSkeleton.playerFrameRadius;

    final topPath = _topPath(rect, r);
    final leftPath = _leftPath(rect, r);
    final rightPath = _rightPath(rect, r);
    final bottomPath = _bottomPath(rect, r);

    // 所有笔触裁在玻璃轮廓里：上沿悬停加粗的圆头、液滴的光晕都往外冒过
    // （左上角那片根本没有玻璃面），裁进来才不会看出「冒出播放卡」。
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, w, h),
        Radius.circular(r - .5),
      ),
    );

    // 1) 整圈未亮部分。
    _line(canvas, topPath, _topThickness, dimInk.withValues(alpha: _dimTop));
    _line(canvas, leftPath, _leftThickness, dimInk.withValues(alpha: _dimLeft));
    _line(canvas, rightPath, _rightThickness, dimInk.withValues(alpha: _dimRight));
    _line(
      canvas,
      bottomPath,
      _bottomThickness,
      ink.withValues(alpha: _dimBottom),
    );

    final headX = (w * progress).clamp(0.0, w);
    final dim = (!playing && !dragging) ? .55 : 1.0;

    // 2) 右竖边收口：上下两头各长一段，向中间合拢。
    if (hasSong && progress > 0 && progress < .995) {
      final straight = h - 1 - r * 2;
      final tick = straight * progress.clamp(0.0, 1.0);
      final tickPaint = Paint()
        ..strokeCap = StrokeCap.butt
        ..style = PaintingStyle.stroke;
      tickPaint
        ..strokeWidth = _topThickness
        ..color = ink.withValues(alpha: _lit * dim);
      canvas.drawLine(
        Offset(w - .5, .5 + r),
        Offset(w - .5, .5 + r + tick),
        tickPaint,
      );
      tickPaint
        ..strokeWidth = _bottomThickness
        ..color = ink.withValues(alpha: _litBottom * dim);
      canvas.drawLine(
        Offset(w - .5, h - .5 - r),
        Offset(w - .5, h - .5 - r - tick),
        tickPaint,
      );
    }

    // 3) 已播段：头部化开，其余满亮；不硬切、不超出框。
    if (hasSong && headX > 1) {
      // 化开长度随「离右端还有多远」收窄：走到最后一段时化开长度自然归零，
      // 整圈才能真的闭合（否则 100% 时右竖边被渐变吃掉，圆环缺一块）。
      final feather = math.min(
        _feather,
        math.min(headX, math.max(0.0, w - headX)),
      );
      final stop = headX <= 0 ? 1.0 : ((headX - feather) / headX).clamp(0.0, 1.0);
      // 多段缓出：线性两段会在斜率突变处看出「一道坎」，四段才真的化开。
      Shader shader(double alpha) => LinearGradient(
        colors: [
          ink.withValues(alpha: alpha),
          ink.withValues(alpha: alpha * .74),
          ink.withValues(alpha: alpha * .34),
          ink.withValues(alpha: 0),
        ],
        stops: [0, stop + (1 - stop) * .45, stop + (1 - stop) * .78, 1],
      ).createShader(Rect.fromLTWH(0, 0, headX, h));

      // 3.1) 接触投影：线压在玻璃上会往下掉一点影子，浅底尤其需要，
      //      否则 2px 灰线只是「画上去的」而不是「玻璃里的一道边」。
      //      必须先于亮线绘制，否则会被亮线整条盖住。
      final shadowA = (dark ? .16 : .20) * dim;
      final shadowTop = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.butt
        ..strokeWidth = _topThickness + 2.2
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.6)
        ..shader = shader(shadowA);
      final shadowLeft = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.butt
        ..strokeWidth = _leftThickness + 2.2
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.6)
        ..shader = shader(shadowA * .8);
      canvas.save();
      canvas.translate(0, 1.1);
      canvas.drawPath(topPath, shadowTop);
      canvas.restore();
      canvas.save();
      canvas.translate(1.1, 1.1);
      canvas.drawPath(leftPath, shadowLeft);
      canvas.restore();

      _lineShader(canvas, topPath, _topThickness, shader(_lit * dim));
      _lineShader(canvas, leftPath, _leftThickness, shader(_lit * dim));
      _lineShader(canvas, bottomPath, _bottomThickness, shader(_litBottom * dim));
      _lineShader(canvas, rightPath, _rightThickness, shader(_litRight * dim));

      // 4) 玻璃厚度：亮线内侧压一道 1px 高光，浅底靠它才不像描边。
      final glow = dark ? .12 : .34;
      _lineShader(
        canvas,
        topPath,
        1,
        shader(glow),
        offset: const Offset(0, 1.4),
      );
      _lineShader(
        canvas,
        leftPath,
        1,
        shader(glow),
        offset: const Offset(1.4, 0),
      );
      _lineShader(
        canvas,
        bottomPath,
        1,
        shader(glow * .7),
        offset: const Offset(0, -1.2),
      );

      // 5) hover：上沿原地向下长 2 → 5px（只长上沿，其余三边不动）。
      //    浅色底不长到 5px 也不给到 .92——那样在亮面上是一条黑杠。
      if (hoverT > .01) {
        final tw =
            _topThickness +
            (LayoutSkeleton.playerFrameTopThicknessHover -
                    _topThickness) *
                hoverT;
        const hoverInk = .92;
        final paint = Paint()
          ..shader = LinearGradient(
            colors: [
              ink.withValues(alpha: .55 * dim),
              ink.withValues(alpha: hoverInk * dim),
              ink.withValues(alpha: hoverInk * dim),
              ink.withValues(alpha: hoverInk * .74 * dim),
              ink.withValues(alpha: hoverInk * .34 * dim),
              ink.withValues(alpha: 0),
            ],
            stops: [
              0,
              .18,
              stop,
              stop + (1 - stop) * .45,
              stop + (1 - stop) * .78,
              1,
            ],
          ).createShader(Rect.fromLTWH(0, 0, headX, tw));
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(0, 0, headX, tw),
            Radius.circular(tw / 2),
          ),
          paint,
        );
      }
    }

    if (!hasSong) {
      canvas.restore();
      return;
    }

    // 6) 液滴：压在框线前沿的一小团光，停手时才落下。
    //    旧版 34×15 的椭圆骑在 y=1.2 上，有一半在框外，起播时从左侧探出去。
    if (playing &&
        !dragging &&
        hoverT < .2 &&
        progress > .004 &&
        progress < .996) {
      final beadRect = Rect.fromCenter(
        center: Offset(headX, 2.6),
        width: 26,
        height: 10,
      );
      final halo = Paint()
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0)
        ..shader = RadialGradient(
          colors: [
            ink.withValues(alpha: .95),
            ink.withValues(alpha: dark ? .42 : .26),
            ink.withValues(alpha: 0),
          ],
          stops: const [0, .42, 1],
        ).createShader(beadRect);
      canvas.drawOval(beadRect, halo);
      if (!dark) {
        // 浅底上再点一颗白心，才是「水珠」而不是「黑点」。
        final core = Rect.fromCenter(
          center: Offset(headX, 2.4),
          width: 9,
          height: 4.6,
        );
        canvas.drawOval(
          core,
          Paint()
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2)
            ..color = Colors.white.withValues(alpha: .75),
        );
      }
    }

    // 7) 滑块 + 时间胶囊：只在 hover / 拖动时出现。
    if (hoverT > .01 || dragging) {
      final t = dragging ? 1.0 : hoverT;
      final cx = headX;
      final knobY = 4.6;
      canvas.drawCircle(
        Offset(cx, knobY),
        5.5 * t,
        Paint()..color = ink.withValues(alpha: .96 * t),
      );
      canvas.drawCircle(
        Offset(cx, knobY),
        5.5 * t,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = ink.withValues(alpha: .28 * t),
      );

      final textPainter = TextPainter(
        text: TextSpan(
          text: timeLabel,
          style: TextStyle(
            color: ink.withValues(alpha: .92 * t),
            fontSize: 10.5,
            fontFeatures: const [FontFeature.tabularFigures()],
            height: 1.2,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final pillW = textPainter.width + 12;
      final pillH = 15.0;
      final pillLeft = (cx - pillW / 2)
          .clamp(2.0, math.max(2.0, w - pillW - 2))
          .toDouble();
      final pillRect = Rect.fromLTWH(pillLeft, 12, pillW, pillH);
      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, const Radius.circular(5)),
        Paint()..color = surface.withValues(alpha: .92 * t),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, const Radius.circular(5)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = ink.withValues(alpha: .16 * t),
      );
      textPainter.paint(
        canvas,
        Offset(
          pillRect.left + 6,
          pillRect.top + (pillH - textPainter.height) / 2,
        ),
      );
    }

    canvas.restore();
  }

  void _line(Canvas canvas, Path path, double width, Color color) {
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.butt
        ..color = color,
    );
  }

  void _lineShader(
    Canvas canvas,
    Path path,
    double width,
    Shader shader, {
    Offset offset = Offset.zero,
  }) {
    canvas.save();
    if (offset != Offset.zero) canvas.translate(offset.dx, offset.dy);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.butt
        ..shader = shader,
    );
    canvas.restore();
  }

  /// 上沿：左上圆角 + 顶直线 + 右上圆角。
  Path _topPath(Rect rect, double r) {
    return Path()
      ..moveTo(rect.left + r, rect.top)
      ..lineTo(rect.right - r, rect.top)
      ..arcToPoint(
        Offset(rect.right, rect.top + r),
        radius: Radius.circular(r),
      );
  }

  Path _leftPath(Rect rect, double r) {
    return Path()
      ..moveTo(rect.left + r, rect.top)
      ..arcToPoint(
        Offset(rect.left, rect.top + r),
        radius: Radius.circular(r),
        clockwise: false,
      )
      ..lineTo(rect.left, rect.bottom - r);
  }

  Path _rightPath(Rect rect, double r) {
    return Path()
      ..moveTo(rect.right, rect.top + r)
      ..lineTo(rect.right, rect.bottom - r);
  }

  /// 下沿：左下圆角 + 底直线 + 右下圆角。
  Path _bottomPath(Rect rect, double r) {
    return Path()
      ..moveTo(rect.left, rect.bottom - r)
      ..arcToPoint(
        Offset(rect.left + r, rect.bottom),
        radius: Radius.circular(r),
        clockwise: false,
      )
      ..lineTo(rect.right - r, rect.bottom)
      ..arcToPoint(
        Offset(rect.right, rect.bottom - r),
        radius: Radius.circular(r),
        // 必须逆时针：顺时针会从内侧绕一大圈，在右下角兜出一个「透镜」。
        clockwise: false,
      );
  }

  @override
  bool shouldRepaint(covariant PlayerProgressFramePainter old) {
    return old.progress != progress ||
        old.hoverT != hoverT ||
        old.ink != ink ||
        old.dimInk != dimInk ||
        old.surface != surface ||
        old.dark != dark ||
        old.playing != playing ||
        old.dragging != dragging ||
        old.hasSong != hasSong ||
        old.timeLabel != timeLabel;
  }
}
