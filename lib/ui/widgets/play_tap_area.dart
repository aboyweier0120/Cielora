import 'package:flutter/material.dart';

import '../../services/playback_tap_settings.dart';

/// 全站「这一行被点中」的选中态（单选，跨页面互斥）。
///
/// 桌面端双击播放模式下，单击只把行标成选中：需要有个地方记住「选了哪首」，
/// 否则单击就完全没有反馈，用户会以为软件没反应。这里用单例 + [ChangeNotifier]，
/// 和项目里 `PlaybackHistoryService.revision` 的做法一致，页面不用再传状态。
class SongSelection extends ChangeNotifier {
  SongSelection();

  static final SongSelection instance = SongSelection();

  String? _hash;

  /// 当前选中的行标识（一般是歌曲 hash）；null = 没有任何行被选中。
  String? get hash => _hash;

  void select(String? value) {
    if (_hash == value) return;
    _hash = value;
    notifyListeners();
  }

  bool isSelected(String? value) => value != null && _hash == value;
}

/// 包住「点这一行就播这首」的区域，统一按下语义。
///
/// - 移动端 / 打开「单击播放」：单击直接 [onPlay]；
/// - 桌面双击模式：按下立即选中该行（[SongSelection]），**双击**才 [onPlay]。
///
/// 为什么选中放在 `onTapDown` 而不是 `onTap`：`onTap` 与 `onDoubleTap` 同时注册时，
/// 单击的 `onTap` 要等约 300ms 双击窗口过去才回来，那样点一下会有明显迟滞；
/// `onTapDown` 在按下瞬间就触发，反馈是即时的，而双击只在第二次抬起时发生。
class PlayTapArea extends StatelessWidget {
  const PlayTapArea({
    super.key,
    required this.child,
    this.onPlay,
    this.songHash,
    this.onSecondaryTapDown,
    this.behavior = HitTestBehavior.opaque,
  });

  final Widget child;

  /// 起播动作；null 表示这一行只展示、不可播（此时退化成普通容器）。
  final VoidCallback? onPlay;

  /// 选中态标识，一般传 `song.hash`。
  final String? songHash;

  /// 桌面端右键（更多菜单），位置要跟指针。
  final void Function(TapDownDetails details)? onSecondaryTapDown;

  final HitTestBehavior behavior;

  @override
  Widget build(BuildContext context) {
    final play = onPlay;
    if (play == null) return child;

    if (!PlaybackTapSettings.instance.desktopDoubleTap) {
      return GestureDetector(
        behavior: behavior,
        onTap: play,
        onSecondaryTapDown: onSecondaryTapDown,
        child: child,
      );
    }

    return GestureDetector(
      behavior: behavior,
      onTapDown: (_) => SongSelection.instance.select(songHash),
      onDoubleTap: () {
        // 真的开始播了就把选中态收掉，别让某一行一直亮着。
        SongSelection.instance.select(null);
        play();
      },
      onSecondaryTapDown: onSecondaryTapDown,
      child: child,
    );
  }
}

/// [ListTile] 版的行：自己管悬停/选中底色，点击语义交给 [PlayTapArea]。
///
/// 为什么不让 [ListTile] 自己接 `onTap`：它只认单击，会把第一次点掉的 tap
/// 在手势竞技场里先赢走，外层的双击就永远等不到第二次点击，等于双击语义失效。
/// 所以底部用 `tileColor` 表达状态、点击一律上交给 [PlayTapArea]。
class PlayTapTile extends StatefulWidget {
  const PlayTapTile({
    super.key,
    required this.songHash,
    required this.builder,
    this.onPlay,
    this.onSecondaryTapDown,
  });

  final String songHash;
  final VoidCallback? onPlay;
  final void Function(TapDownDetails details)? onSecondaryTapDown;

  /// 收到「是否悬停 / 是否选中」再建行，颜色由壳决定。
  final Widget Function(BuildContext context, bool hovered, bool selected)
  builder;

  @override
  State<PlayTapTile> createState() => _PlayTapTileState();
}

class _PlayTapTileState extends State<PlayTapTile> {
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    SongSelection.instance.addListener(_onSelectionChanged);
  }

  @override
  void dispose() {
    SongSelection.instance.removeListener(_onSelectionChanged);
    super.dispose();
  }

  void _onSelectionChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: PlayTapArea(
        onPlay: widget.onPlay,
        songHash: widget.songHash,
        onSecondaryTapDown: widget.onSecondaryTapDown,
        child: widget.builder(
          context,
          _hovered,
          SongSelection.instance.isSelected(widget.songHash),
        ),
      ),
    );
  }
}
