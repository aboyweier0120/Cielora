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
  /// 当前应显示的歌词行；没有歌词或还没定位到行时返回 null。
  String? _currentLyricText() {
    final lines = widget.player.lyrics;
    if (lines.isEmpty) return null;
    final index = widget.player.activeLyricIndex;
    if (index < 0 || index >= lines.length) return null;
    // LRC 里前奏/间奏常留一行只有时间戳、没有字的空行，此时当前行是空的。
    // 直接取当前行会让副行在播放中突然退回歌手名，所以往前找最近一行有字的。
    for (var i = index; i >= 0; i--) {
      final text = lines[i].text.trim();
      if (text.isNotEmpty) return text;
    }
    return null;
  }

  void _toggleLyricLine() {
    widget.player.toggleBarLyricLine();
  }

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
                                    // 定宽里再套 FittedBox：控件总宽 228（收藏 32 + 模式 32 +
                                    // 上一首/播放/下一首 40·44·40 + 四个 10 间距），
                                    // 窗口窄到 1024 也不会挤爆。
                                    SizedBox(
                                      width: 230,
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

    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 副行：默认歌手名，点一下换成本首的当前歌词行（不记忆，换歌复位）。
    final showLyricLine = widget.player.barLyricLineVisible;
    // 副行用 onSurface 系实色：浅色 .78 / 深色 .92。
    // 原来走 onSurfaceVariant 的 .82，11px 细字压在灰玻璃上实测只有 1.3 倍对比，
    // 基本糊在一起；提亮 + 抬到 12/w500 之后才达到小字该有的可读性。
    final subColor = colorScheme.onSurface.withValues(
      alpha: isDark ? .92 : .78,
    );

    return Row(
      children: [
        _DesktopCoverTrigger(song: song, onTap: widget.onOpenPlayer),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 歌名单独可点：进播放页。副行另有自己的点击（切歌词），
                // 所以两者不再共用一个大 InkWell，免得点副行也跳页。
                InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  onTap: widget.onOpenPlayer,
                  child: Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.25,
                      letterSpacing: .1,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                // 歌词行必须跟着播放位置重算：播放条的 notifyListeners 挂在
                // playerStateStream 上，只有播放/暂停/缓冲这类状态变化才重建；
                // 歌词推进走的是 positionNotifier 的连续时间轴。之前副行只在
                // 点开那一刻算一次，那句歌词就钉死在条上不动了。
                showLyricLine
                    ? ValueListenableBuilder<Duration>(
                        valueListenable: widget.player.positionNotifier,
                        builder: (context, _, _) => _LyricToggleLine(
                          text: _currentLyricText() ?? song.artist,
                          color: subColor,
                          onTap: _toggleLyricLine,
                        ),
                      )
                    : _LyricToggleLine(
                        text: song.artist,
                        color: subColor,
                        onTap: _toggleLyricLine,
                      ),
              ],
            ),
          ),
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
    // P6 定稿：中区五键，收藏在左端、播放模式在右端，两端同宽 32，
    // 中间的上一首/播放/下一首 40·44·40 夹在中间，整组 228 关于播放键居中。
    // 收藏原来挂在左区末尾，跟播放模式一左一右不对称，才被挪进来。
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        hasSong
            ? FavoriteIconButton(
                song: song,
                auth: widget.auth,
                size: 32,
                iconSize: 18,
                density: VisualDensity.standard,
              )
            // 没歌时占同宽空位，保证播放键仍停在窗口中线。
            : const SizedBox.square(dimension: 32),
        const SizedBox(width: 10),
        IconButton(
          tooltip: '上一首',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 40, height: 40),
          iconSize: 21,
          onPressed: hasSong ? () => unawaited(widget.player.previous()) : null,
          icon: const Icon(Icons.skip_previous_rounded),
        ),
        const SizedBox(width: 10),
        SizedBox.square(
          dimension: 44,
          child: IconButton(
            tooltip: widget.player.isPlaying ? '暂停 (空格)' : '播放 (空格)',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 44, height: 44),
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
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: inverseInk,
                    ),
                  )
                : Icon(
                    widget.player.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 24,
                  ),
          ),
        ),
        const SizedBox(width: 10),
        IconButton(
          tooltip: '下一首',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 40, height: 40),
          iconSize: 21,
          onPressed: hasSong ? () => unawaited(widget.player.next()) : null,
          icon: const Icon(Icons.skip_next_rounded),
        ),
        const SizedBox(width: 10),
        PlaybackModeButton(
          player: widget.player,
          color: colorScheme.onSurfaceVariant,
          iconSize: 17,
          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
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
    // 右区这套小字/图标的墨色：不再用 onSurfaceVariant。
    // 浅色主题下 onSurfaceVariant 是 #6E6F76，再叠 .92 在灰紫玻璃上只有 1.6 倍对比，
    // 时间和音质徽标基本读不出来（深色主题没事，所以只坏一半）。
    // 统一换成 onSurface 系实色：浅色主题 onSurface 是纯黑，压到 .74 刚好；
    // 深色主题 onSurface 是纯白，抬到 .86。
    final ink = colorScheme.onSurface.withValues(alpha: isDark ? .86 : .74);
    final inkFaint = colorScheme.onSurface.withValues(
      alpha: isDark ? .52 : .46,
    );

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
                      style: TextStyle(color: inkFaint),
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
                  color: ink,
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
                // 浅色主题原来只给 .055，徽标等于贴在玻璃上没有依托，
                // 提到 .085 才有一块「底」，字色同步换 onSurface 实色。
                color: colorScheme.onSurface.withValues(
                  alpha: isDark ? .10 : .085,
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
                  color: colorScheme.onSurface.withValues(
                    alpha: isDark ? .9 : .78,
                  ),
                ),
              ),
            ),
          ),
        ),
        // P6 定稿：右区保留现状四项（时间 / 音质 / 音量 / 队列）。
        // 桌面歌词开关从这里撤掉——播放页、设置页和系统菜单里都有入口，
        // 播放条上多一个「三横线」只会让右区拥挤。
        SizedBox(width: compactWidth ? 2 : 4),
        // 应用内独立音量控制：窄窗口折叠为点击弹出滑块按钮，宽窗口直接内联展示滑块（均支持滚轮微调）
        if (compactWidth)
          DesktopVolumeButton(
            player: widget.player,
            size: 32,
            iconSize: 20,
            iconColor: ink,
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
                      color: ink,
                      onPressed: () => unawaited(widget.player.toggleMute()),
                      icon: Icon(_volumeIcon(volume)),
                    ),
                    SizedBox(
                      width: 78,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          // 滑杆原来吃主题默认色：浅色主题的未走部分是
                          // surfaceVariant，躺在这条灰紫玻璃上几乎消失。
                          // 这里显式给色，两个主题都用 onSurface 系。
                          activeTrackColor: colorScheme.onSurface.withValues(
                            alpha: isDark ? .78 : .66,
                          ),
                          inactiveTrackColor: colorScheme.onSurface.withValues(
                            alpha: isDark ? .20 : .16,
                          ),
                          thumbColor: colorScheme.onSurface.withValues(
                            alpha: isDark ? .95 : .82,
                          ),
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
              : ink,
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

/// 播放条左区副行：平时是歌手名，点一下换成当前歌词行，再点切回。
///
/// 只做点击时的下划线提示，不改字号字重，避免这一行在播放中反复抖动；
/// 是否显示歌词不写进设置，换歌也自动回到歌手。
class _LyricToggleLine extends StatefulWidget {
  const _LyricToggleLine({
    required this.text,
    required this.color,
    required this.onTap,
  });

  final String text;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_LyricToggleLine> createState() => _LyricToggleLineState();
}

class _LyricToggleLineState extends State<_LyricToggleLine> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          // Align 把点击区撑满整列宽度：文字只有三五个字宽，
          // 只按文字宽度收点击的话，鼠标十次有八次落在字旁边的空白上。
          // 悬停只提亮一个档位、不画下划线——播放条上一条横线太像「链接」，
          // 压在这行小字下面反而显得脏。
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              widget.text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                letterSpacing: .1,
                fontWeight: FontWeight.w500,
                color: _hovering
                    ? widget.color.withValues(
                        alpha: (widget.color.a + .16).clamp(0.0, 1.0),
                      )
                    : widget.color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
