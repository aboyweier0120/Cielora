import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';
import 'audio_quality_sheet.dart';
import 'favorite_button.dart';
import 'player_queue_view.dart';
import 'shell_glass_panel.dart';
import 'song_artwork.dart';
import 'state_selector.dart';
import 'toast.dart';

/// Material Slider 的指示器通过 OverlayPortal 挂在最近的 Overlay 上。
/// macOS 切换播放页时要同步移除滑块和浮层，否则 AXTree 会拒绝整次更新。
Widget playbackSlider({
  required double value,
  double max = 1,
  ValueChanged<double>? onChangeStart,
  required ValueChanged<double>? onChanged,
  ValueChanged<double>? onChangeEnd,
}) {
  final slider = Slider(
    value: value,
    max: max,
    onChangeStart: onChangeStart,
    onChanged: onChanged,
    onChangeEnd: onChangeEnd,
  );
  return defaultTargetPlatform == TargetPlatform.macOS
      ? Overlay.wrap(alwaysSizeToContent: true, child: slider)
      : slider;
}

/// 桌面端固定三段式底部播放栏（macOS / Windows / Linux 宽屏使用）。
///
/// 相比移动端悬浮胶囊 [MiniPlayer]，提供固定不遮挡列表的桌面交互：
/// - 左区：封面展开入口、歌名/歌手、收藏红心
/// - 中区：播放模式、上一首、播放/暂停、下一首、可拖拽进度条与时间戳
/// - 右区：音质切换、状态栏歌词开关、应用内独立音量与静音（支持滚轮微调）、队列抽屉
class DesktopPlayerBar extends StatefulWidget {
  const DesktopPlayerBar({
    super.key,
    required this.player,
    required this.auth,
    required this.onOpenPlayer,
    required this.onToggleQueue,
    this.queueOpen = false,
  });

  final PlayerController player;
  final AuthController auth;
  final VoidCallback onOpenPlayer;
  final VoidCallback onToggleQueue;
  final bool queueOpen;

  @override
  State<DesktopPlayerBar> createState() => _DesktopPlayerBarState();
}

class _DesktopPlayerBarState extends State<DesktopPlayerBar> {
  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final inverseFill = isDark ? Colors.white : const Color(0xFF111216);
    final inverseInk = isDark ? const Color(0xFF111216) : Colors.white;

    // 拍板「进度 P1 呼吸式」：总高 84 = 玻璃 76 + 底缝 8。
    // 玻璃顶上让出一条独立呼吸带给进度线（线 3px 起于 12、左右内缩 20），
    // 控件行从 20 开始 —— 线、滑块、控件三样各占一层，不再挤在 20px 里。
    final content = RepaintBoundary(
      child: TickerAwareListenableBuilder(
        listenable: widget.player,
        builder: (context, _) {
          final song = widget.player.currentSong;
          return LayoutBuilder(
            builder: (context, constraints) {
              final compactWidth = constraints.maxWidth < 1100;
              final duration = widget.player.duration;
              final position = widget.player.positionNotifier.value;
              return Padding(
                padding: const EdgeInsets.fromLTRB(
                  LayoutSkeleton.shellGlassInset,
                  0,
                  LayoutSkeleton.shellGlassInset,
                  LayoutSkeleton.shellGlassInset,
                ),
                child: SizedBox(
                  height: LayoutSkeleton.playerBarGlassHeight,
                  child: ShellGlassPanel(
                    radius: LayoutSkeleton.playerGlassRadius,
                    strong: true,
                    child: Stack(
                    children: [
                      // 进度线：整条横跨，左右内缩让开 20 的玻璃圆角；
                      // 盒子 20 高是为了拖拽热区，线本身 3px 落在 top 12 那条。
                      Positioned(
                        left: LayoutSkeleton.playerProgressInset,
                        right: LayoutSkeleton.playerProgressInset,
                        top: 4,
                        height: 20,
                        child: _DesktopProgressBar(
                          player: widget.player,
                          hasSong: song != null,
                          slim: true,
                        ),
                      ),
                      Positioned.fill(
                        top: LayoutSkeleton.playerContentTop,
                        bottom: 2,
                        child: Row(
                          children: [
                            // 左区：封面 + 歌名/歌手 + 喜欢（可被挤压，先保中间控件）
                            Expanded(
                              flex: 3,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 16),
                                child: _buildTrackInfo(context, song, colorScheme),
                              ),
                            ),
                            // 中区定宽：左右两个 Expanded 等分，播放键就落在窗口正中。
                            // 定宽里再套 FittedBox：控件总宽 152，窗口窄到 1024 也不会挤爆。
                            SizedBox(
                              width: 176,
                              child: Center(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: _buildCenterControls(
                                    context,
                                    song,
                                    colorScheme,
                                    inverseFill,
                                    inverseInk,
                                  ),
                                ),
                              ),
                            ),
                            // 右区：时间 + 音质 + 歌词 + 音量 + 队列
                            Expanded(
                              flex: 3,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 12),
                                child: _buildRightUtilities(
                                  context,
                                  colorScheme,
                                  compactWidth: compactWidth,
                                  position: position,
                                  duration: duration,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );

    // 播放条压在内容区下沿，背后没有内容在动，不再挂 BackdropFilter；
    // 玻璃的厚度交给 ShellGlassPanel 的渐变+亮边+内高光。
    return SizedBox(height: LayoutSkeleton.playerBarHeight, child: content);
  }

  Widget _buildTrackInfo(
    BuildContext context,
    Song? song,
    ColorScheme colorScheme,
  ) {
    if (song == null) {
      return Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.music_note_rounded,
              color: colorScheme.onSurfaceVariant,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Cielora',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      );
    }

    return Row(
      children: [
        _DesktopCoverTrigger(song: song, onTap: widget.onOpenPlayer),
        const SizedBox(width: 12),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: widget.onOpenPlayer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        FavoriteIconButton(
          song: song,
          auth: widget.auth,
          size: 34,
          iconSize: 18,
        ),
      ],
    );
  }

  Widget _buildCenterControls(
    BuildContext context,
    Song? song,
    ColorScheme colorScheme,
    Color inverseFill,
    Color inverseInk,
  ) {
    final hasSong = song != null;
    // 单行布局：这一区只剩播控键，进度条已经上收到玻璃上沿。
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        PlaybackModeButton(
          player: widget.player,
          color: colorScheme.onSurfaceVariant,
          iconSize: 18,
          constraints: const BoxConstraints.tightFor(width: 30, height: 30),
        ),
        const SizedBox(width: 6),
        IconButton(
          tooltip: '上一首',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
          iconSize: 22,
          onPressed: hasSong ? () => unawaited(widget.player.previous()) : null,
          icon: const Icon(Icons.skip_previous_rounded),
        ),
        const SizedBox(width: 6),
        SizedBox.square(
          dimension: 36,
          child: IconButton(
            tooltip: widget.player.isPlaying ? '暂停 (空格)' : '播放 (空格)',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            style: IconButton.styleFrom(
              backgroundColor: inverseFill,
              foregroundColor: inverseInk,
              disabledBackgroundColor: colorScheme.surfaceContainerHighest,
            ),
            onPressed: (!hasSong ||
                    (widget.player.isPreparing && !widget.player.isPlaying))
                ? null
                : () => unawaited(widget.player.togglePlay()),
            icon: widget.player.isBuffering
                ? SizedBox.square(
                    dimension: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: inverseInk,
                    ),
                  )
                : Icon(
                    widget.player.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 22,
                  ),
          ),
        ),
        const SizedBox(width: 6),
        IconButton(
          tooltip: '下一首',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
          onPressed: hasSong ? () => unawaited(widget.player.next()) : null,
          icon: const Icon(Icons.skip_next_rounded),
        ),
      ],
    );
  }

  String _fmt(Duration d) {
    final total = d.inSeconds.clamp(0, 359999);
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget _buildRightUtilities(
    BuildContext context,
    ColorScheme colorScheme, {
    required bool compactWidth,
    required Duration position,
    required Duration duration,
  }) {
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        // 时间戳：单行后没地方挂第二行，压成「已播 / 总长」贴在右侧。
        if (!compactWidth)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              '${_fmt(position)} / ${_fmt(duration)}',
              maxLines: 1,
              softWrap: false,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        // 音质徽标
        Tooltip(
          message: widget.player.isLocalPlaybackFile
              ? '本地文件无法切换音质'
              : '切换音质（当前：${widget.player.playbackQualityLabel}）',
          child: InkWell(
            onTap: () => showPlaybackQualityPicker(context, widget.player),
            borderRadius: BorderRadius.circular(AppRadius.xs),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                border: Border.all(color: colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
              child: Text(
                widget.player.playbackQualityBadge,
                maxLines: 1,
                softWrap: false,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: 10.5,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
        if (widget.player.isDesktopLyricsSupported) ...[
          SizedBox(width: compactWidth ? 2 : 4),
          IconButton(
            tooltip: isMac ? '状态栏歌词' : '桌面歌词',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            iconSize: 19,
            color: widget.player.desktopLyricsEnabled
                ? colorScheme.primary
                : colorScheme.onSurfaceVariant,
            onPressed: () async {
              final next = !widget.player.desktopLyricsEnabled;
              await widget.player.setDesktopLyricsEnabled(next);
              if (next && widget.player.desktopLyricsEnabled) {
                Toast.show(isMac ? '已开启状态栏歌词' : '已开启桌面歌词');
              }
            },
            icon: const Icon(Icons.lyrics_outlined),
          ),
        ],
        SizedBox(width: compactWidth ? 2 : 4),
        // 应用内独立音量控制：窄窗口折叠为点击弹出滑块按钮，宽窗口直接内联展示滑块（均支持滚轮微调）
        if (compactWidth)
          DesktopVolumeButton(
            player: widget.player,
            size: 32,
            iconSize: 20,
            iconColor: colorScheme.onSurfaceVariant,
            backgroundColor: Colors.transparent,
          )
        else
          ValueListenableBuilder<double>(
            valueListenable: widget.player.volumeNotifier,
            builder: (context, volume, _) {
              return Listener(
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    final delta = event.scrollDelta.dy < 0 ? 0.05 : -0.05;
                    unawaited(widget.player.adjustVolume(delta));
                  }
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: widget.player.isMuted
                          ? '取消静音'
                          : '静音（当前 ${(volume * 100).round()}%）',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 32,
                        height: 32,
                      ),
                      iconSize: 20,
                      color: colorScheme.onSurfaceVariant,
                      onPressed: () => unawaited(widget.player.toggleMute()),
                      icon: Icon(_volumeIcon(volume)),
                    ),
                    SizedBox(
                      width: 82,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 5,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 11,
                          ),
                        ),
                        child: playbackSlider(
                          value: volume.clamp(0.0, 1.0),
                          onChanged: (value) => unawaited(
                            widget.player.setVolume(value, persist: false),
                          ),
                          onChangeEnd: (value) => unawaited(
                            widget.player.setVolume(value, persist: true),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        const SizedBox(width: 2),
        IconButton(
          tooltip: '播放队列',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
          iconSize: 21,
          color: widget.queueOpen
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
          onPressed: widget.onToggleQueue,
          icon: const Icon(Icons.queue_music_rounded),
        ),
        // 全屏播放页入口只剩封面那一颗（悬停才浮出，见 _DesktopCoverTrigger）：
        // 右组不再放第二个 ↗，一个入口、位置固定、不跟歌名跑。
      ],
    );
  }
}

/// 封面即入口（2027-01-01 拍板，取代右组里那颗固定 ↗）。
///
/// 定义：**整条播放条上唯一的「展开播放页」入口**。
/// - 静止时封面就是一张封面，不叠任何箭头，条内最干净；
/// - 鼠标移上去才浮出「↑ + 一层渐变压暗」，箭头朝上 = 页面从底部升上来；
/// - 命中区就是整张 50×50 封面，点它即升起播放页（320ms）。
class _DesktopCoverTrigger extends StatefulWidget {
  const _DesktopCoverTrigger({required this.song, required this.onTap});

  final Song song;
  final VoidCallback onTap;

  @override
  State<_DesktopCoverTrigger> createState() => _DesktopCoverTriggerState();
}

class _DesktopCoverTriggerState extends State<_DesktopCoverTrigger> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Tooltip(
          message: '展开播放页',
          // 稍等一下再弹：悬停是「亮出箭头」，不是「立刻弹提示」。
          waitDuration: const Duration(milliseconds: 480),
          child: SizedBox.square(
            dimension: LayoutSkeleton.playerArtSize,
            child: Stack(
              fit: StackFit.expand,
              children: [
                SongArtwork(
                  song: widget.song,
                  size: LayoutSkeleton.playerArtSize,
                  borderRadius: 8,
                ),
                // 悬停层：底部稍重、顶部透明的压暗，让 ↑ 在任何封面上都看得清。
                AnimatedOpacity(
                  opacity: _hovered ? 1.0 : 0.0,
                  duration: AppMotion.fast,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: .20),
                          Colors.black.withValues(alpha: .52),
                        ],
                      ),
                    ),
                    child: const Center(
                      child: Icon(
                        Icons.expand_less_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopProgressBar extends StatefulWidget {
  const _DesktopProgressBar({
    required this.player,
    required this.hasSong,
    this.slim = false,
  });

  final PlayerController player;
  final bool hasSong;

  /// 批 5：贴在播放条玻璃上沿的细线形态——不出时间文字、轨道 2px。
  final bool slim;

  @override
  State<_DesktopProgressBar> createState() => _DesktopProgressBarState();
}

class _DesktopProgressBarState extends State<_DesktopProgressBar> {
  late Listenable _listenable;
  double? _draggingProgress;
  Song? _draggingSong;
  int? _draggingRequestSerial;

  @override
  void initState() {
    super.initState();
    _listenable = Listenable.merge([
      widget.player,
      widget.player.positionNotifier,
    ]);
  }

  @override
  void didUpdateWidget(covariant _DesktopProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player) {
      _listenable = Listenable.merge([
        widget.player,
        widget.player.positionNotifier,
      ]);
    }
  }

  bool _sameTrack(Song? a, Song? b) {
    if (a == null || b == null) return false;
    return a.source == b.source && a.id == b.id && a.hash == b.hash;
  }

  bool _isDragValidForCurrentSong() {
    return _draggingSong != null &&
        _sameTrack(_draggingSong, widget.player.currentSong) &&
        _draggingRequestSerial == widget.player.playRequestSerial;
  }

  void _clearDragState() {
    _draggingProgress = null;
    _draggingSong = null;
    _draggingRequestSerial = null;
  }

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds.clamp(0, 359999);
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: TickerAwareListenableBuilder(
        listenable: _listenable,
        builder: (context, _) {
          final duration = widget.player.duration;
          final durationMs = duration.inMilliseconds;
          final position = widget.player.positionNotifier.value;
          final liveProgress = durationMs > 0
              ? (position.inMilliseconds / durationMs).clamp(0.0, 1.0)
              : 0.0;
          final dragActive =
              _draggingProgress != null && _isDragValidForCurrentSong();
          final sliderValue = dragActive ? _draggingProgress! : liveProgress;
          final displayPosition = dragActive && durationMs > 0
              ? Duration(
                  milliseconds: (_draggingProgress! * durationMs).round(),
                )
              : position;

          return Row(
            children: [
              if (!widget.slim)
                SizedBox(
                  width: 42,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      _formatDuration(displayPosition),
                      maxLines: 1,
                      softWrap: false,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: SizedBox(
                  height: widget.slim ? 20 : 24,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      // P1：线 3px、滑块直径 12、hover 光圈 13 —— 比"2px + 8"松一档，
                      // 线自己占一条，不用再跟控件行抢 20px。
                      trackHeight: widget.slim
                          ? LayoutSkeleton.playerProgressThickness
                          : 3,
                      activeTrackColor: widget.slim
                          ? colorScheme.onSurface.withValues(alpha: .62)
                          : null,
                      inactiveTrackColor: widget.slim
                          ? colorScheme.onSurface.withValues(alpha: .14)
                          : null,
                      thumbShape: RoundSliderThumbShape(
                        enabledThumbRadius: widget.slim ? 6 : 5,
                      ),
                      overlayShape: RoundSliderOverlayShape(
                        overlayRadius: widget.slim ? 13 : 11,
                      ),
                    ),
                    child: playbackSlider(
                      value: sliderValue,
                      onChangeStart: (!widget.hasSong || durationMs <= 0)
                          ? null
                          : (value) {
                              setState(() {
                                _draggingSong = widget.player.currentSong;
                                _draggingRequestSerial =
                                    widget.player.playRequestSerial;
                                _draggingProgress = value;
                              });
                            },
                      onChanged: (!widget.hasSong || durationMs <= 0)
                          ? null
                          : (value) {
                              setState(() {
                                if (_draggingSong == null) {
                                  _draggingSong = widget.player.currentSong;
                                  _draggingRequestSerial =
                                      widget.player.playRequestSerial;
                                }
                                if (_isDragValidForCurrentSong()) {
                                  _draggingProgress = value;
                                }
                                // 只在手势结束后清空绑定，防止后续移动绑定新曲。
                              });
                            },
                      onChangeEnd: (!widget.hasSong || durationMs <= 0)
                          ? null
                          : (value) {
                              final dragSong = _draggingSong;
                              final dragSerial = _draggingRequestSerial;
                              final valid = _isDragValidForCurrentSong();
                              setState(_clearDragState);
                              if (!valid) return;
                              unawaited(
                                widget.player.seek(
                                  Duration(
                                    milliseconds: (value * durationMs).round(),
                                  ),
                                  expectedSong: dragSong,
                                  expectedPlayRequest: dragSerial,
                                ),
                              );
                            },
                    ),
                  ),
                ),
              ),
              if (!widget.slim)
                SizedBox(
                  width: 42,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _formatDuration(duration),
                      maxLines: 1,
                      softWrap: false,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

IconData _volumeIcon(double volume) {
  if (volume <= 0.0001) return Icons.volume_off_rounded;
  if (volume < 0.45) return Icons.volume_down_rounded;
  return Icons.volume_up_rounded;
}

/// 紧凑音量按钮（供全屏横屏播放页顶栏使用，点击弹出轻量调节浮层，支持滚轮调节）。
class DesktopVolumeButton extends StatelessWidget {
  const DesktopVolumeButton({
    super.key,
    required this.player,
    this.size = 40,
    this.iconSize = 20,
    this.iconColor = Colors.white,
    this.backgroundColor,
  });

  final PlayerController player;
  final double size;
  final double iconSize;
  final Color iconColor;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: player.volumeNotifier,
      builder: (context, volume, _) {
        return Listener(
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              final delta = event.scrollDelta.dy < 0 ? 0.05 : -0.05;
              unawaited(player.adjustVolume(delta));
            }
          },
          child: SizedBox.square(
            dimension: size,
            child: Material(
              color: backgroundColor ?? Colors.white.withValues(alpha: .10),
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: IconButton(
                tooltip: '音量 ${(volume * 100).round()}%',
                padding: EdgeInsets.zero,
                iconSize: iconSize,
                color: iconColor,
                icon: Icon(_volumeIcon(volume)),
                onPressed: () => _showVolumePopover(context),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showVolumePopover(BuildContext context) {
    final renderBox = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (renderBox == null || overlay == null) return;
    final offset = renderBox.localToGlobal(Offset.zero, ancestor: overlay);

    showDialog<void>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (dialogContext) {
        final top = (offset.dy + size + 8).clamp(
          16.0,
          overlay.size.height - 96.0,
        );
        final right = (overlay.size.width - offset.dx - size).clamp(
          16.0,
          overlay.size.width - 236.0,
        );
        return Stack(
          children: [
            Positioned(
              top: top,
              right: right,
              child: Material(
                elevation: 10,
                borderRadius: BorderRadius.circular(AppRadius.lg),
                color: Theme.of(dialogContext).colorScheme.surface,
                child: ValueListenableBuilder<double>(
                  valueListenable: player.volumeNotifier,
                  builder: (context, volume, _) {
                    return Container(
                      width: 220,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: player.isMuted ? '取消静音' : '静音',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(_volumeIcon(volume), size: 20),
                            onPressed: () => unawaited(player.toggleMute()),
                          ),
                          Expanded(
                            child: playbackSlider(
                              value: volume.clamp(0.0, 1.0),
                              onChanged: (v) => unawaited(
                                player.setVolume(v, persist: false),
                              ),
                              onChangeEnd: (v) =>
                                  unawaited(player.setVolume(v, persist: true)),
                            ),
                          ),
                          SizedBox(
                            width: 34,
                            child: Text(
                              '${(volume * 100).round()}%',
                              textAlign: TextAlign.right,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
