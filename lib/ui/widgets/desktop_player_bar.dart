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
import 'player_progress_frame.dart';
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
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: ShellGlassPanel(
                          radius: LayoutSkeleton.playerGlassRadius,
                          strong: true,
                          child: Stack(
                            children: [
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
                                        child: _buildTrackInfo(
                                          context,
                                          song,
                                          colorScheme,
                                        ),
                                      ),
                                    ),
                                    // 中区定宽：左右两个 Expanded 等分，播放键就落在窗口正中。
                                    // 定宽里再套 FittedBox：控件总宽 176，窗口窄到 1024 也不会挤爆。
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
                                          isDark: isDark,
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
                      // 外框进度：压在最上层，只在它自己的上沿 13px 带子里收鼠标。
                      // 高度必须与玻璃严格等高（76）：多给 1px，下沿就会掉到
                      // 条体外面那道 8px 悬浮缝里，和玻璃棱边错开成双线。
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        height: LayoutSkeleton.playerBarGlassHeight,
                        child: PlayerProgressFrame(player: widget.player),
                      ),
                    ],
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
                  // 歌名/歌手按观感规范的字号档（13 / 11）压住层级：
                  // 原来歌名走 titleSmall、歌手走 bodySmall，两者都随主题排版走，
                  // 在 84 高的条里一大一小差得太开，看着像两行不相干的字。
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.25,
                      letterSpacing: .1,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface.withValues(alpha: .95),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.3,
                      fontWeight: FontWeight.w400,
                      color: colorScheme.onSurfaceVariant.withValues(
                        alpha: .82,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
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
          iconSize: 17,
          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
        ),
        const SizedBox(width: 7),
        IconButton(
          tooltip: '上一首',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
          iconSize: 20,
          onPressed: hasSong ? () => unawaited(widget.player.previous()) : null,
          icon: const Icon(Icons.skip_previous_rounded),
        ),
        const SizedBox(width: 7),
        SizedBox.square(
          dimension: 34,
          child: IconButton(
            tooltip: widget.player.isPlaying ? '暂停 (空格)' : '播放 (空格)',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 34, height: 34),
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
                    dimension: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: inverseInk,
                    ),
                  )
                : Icon(
                    widget.player.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 20,
                  ),
          ),
        ),
        const SizedBox(width: 7),
        IconButton(
          tooltip: '下一首',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
          iconSize: 20,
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
    required bool isDark,
    required Duration position,
    required Duration duration,
  }) {
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        // 时间戳：单行后没地方挂第二行，压成「已播 / 总长」贴在右侧。
        // 必须直接听 positionNotifier：只听 player 时，时钟要等到下一次状态变化
        // 才跳一次（实测会停在 00:57 不动，而外框已经走到 01:34）。
        if (!compactWidth)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ValueListenableBuilder<Duration>(
              valueListenable: widget.player.positionNotifier,
              builder: (context, livePosition, _) => Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: _fmt(livePosition)),
                    TextSpan(
                      text: ' / ${_fmt(duration)}',
                      style: TextStyle(
                        color: colorScheme.onSurfaceVariant.withValues(
                          alpha: .45,
                        ),
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 11,
                  height: 1,
                  fontWeight: FontWeight.w500,
                  letterSpacing: .2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: colorScheme.onSurfaceVariant.withValues(alpha: .92),
                ),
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
              height: 18,
              padding: const EdgeInsets.symmetric(horizontal: 7),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                // 原来是一圈 outlineVariant 描边：浅底上那圈线几乎看不见、
                // 深底上又浮成一条灰边。改成一层淡淡的实底，两个主题都柔。
                color: colorScheme.onSurface.withValues(
                  alpha: isDark ? .10 : .055,
                ),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                widget.player.playbackQualityBadge,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 11,
                  height: 1,
                  fontWeight: FontWeight.w600,
                  letterSpacing: .5,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: .95),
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
                      width: 78,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 5.5,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 12,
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
