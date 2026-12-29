import 'dart:ui' show FontFeature;

import 'package:flutter/gestures.dart'
    show GestureBinding, PointerSignalEvent, PointerScrollEvent;
import 'package:flutter/material.dart';

import '../adaptive_layout.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';
import 'liquid_glass_ui.dart';
import 'play_tap_area.dart';
import 'song_artwork.dart';
import 'status_bar_overlay.dart';
import '../../models/music_models.dart';

/// Cielora 子页统一外壳。
///
/// 五种「列表型」页面（每日推荐 / 排行榜 / 最近播放 / 已下载 / 本地音乐）都用这一套：
/// 背景、滚动、迷你播放条只在这里处理一次，页面自己只关心内容和头部。
///
/// [embedded] = true 表示这个页面被挂在主框架里（左侧导航切换），
/// 此时背景与迷你播放条由 AppShell 提供，不再重复铺一层。
class GlassPageScaffold extends StatelessWidget {
  const GlassPageScaffold({
    super.key,
    required this.slivers,
    this.embedded = false,
    this.miniPlayer,
    this.floatingAction,
  });

  final List<Widget> slivers;
  final bool embedded;
  final Widget? miniPlayer;
  final Widget? floatingAction;

  @override
  Widget build(BuildContext context) {
    final scroll = ScrollConfiguration(
      behavior: const _NoGlow(),
      child: CustomScrollView(
        slivers: [
          ...slivers,
          // 给迷你播放条留出呼吸位，避免最后一行被压住。
          SliverToBoxAdapter(
            child: SizedBox(
              height: embedded ? 32 : AppLayout.detailBottomPadding,
            ),
          ),
        ],
      ),
    );

    if (embedded) {
      return Stack(children: [Positioned.fill(child: scroll)]);
    }

    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return StatusBarOverlay(
      brightness: Theme.of(context).brightness,
      child: LiquidGlassBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: AdaptiveContentPadding(
            child: Stack(
              children: [
                scroll,
                if (miniPlayer != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: bottomInset + AppLayout.miniPlayerGap,
                    child: miniPlayer!,
                  ),
                if (floatingAction != null)
                  Positioned(
                    right: 24,
                    bottom: bottomInset + AppLayout.detailBottomPadding - 40,
                    child: floatingAction!,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NoGlow extends ScrollBehavior {
  const _NoGlow();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

/// 页面头部：返回键 + 大标题 + 数量胶囊 + 右侧操作。
///
/// 与首页的「问候头」拉开层次：子页标题更紧凑，信息集中在一行，
/// 滚动时不占据大量首屏空间。
class GlassPageHeader extends StatelessWidget {
  const GlassPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.count,
    this.countUnit = '首',
    this.actions = const <Widget>[],
    this.showBack,
    this.showTitle = true,
    this.topPadding = 18,
  });

  final String title;
  final String? subtitle;
  final int? count;
  final String countUnit;
  final List<Widget> actions;

  /// null = 自动判断（能 pop 就显示返回键）。
  final bool? showBack;

  /// 页内是否再写一遍标题。
  ///
  /// 二级页只在内容展示区里显示、标题已经搬到外壳顶栏（「← 标题」）时置
  /// false：页内只剩一行副标题和右侧操作，避免同一个标题出现两遍、
  /// 也把那 50 来 px 还给列表（见 docs/information-architecture.md §2.5）。
  final bool showTitle;

  final double topPadding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final canPop = showBack ?? Navigator.of(context).canPop();

    // 标题已由外壳顶栏承担：只留副标题那一行，高度还给内容。
    // 左缩进取 14，和下面的 tab 行 / 筛选行对齐。
    if (!showTitle) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 2, 14, 0),
        child: Row(
          children: [
            Expanded(
              child: subtitle == null
                  ? const SizedBox.shrink()
                  : Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
            ),
            ...actions,
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(18, topPadding, 14, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (canPop) ...[
            _GlassRoundButton(
              tooltip: '返回',
              icon: Icons.arrow_back_rounded,
              onTap: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                          letterSpacing: -.6,
                        ),
                      ),
                    ),
                    if (count != null) ...[
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.onSurface.withValues(alpha: .07),
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                          border: Border.all(
                            color: scheme.onSurface.withValues(alpha: .08),
                          ),
                        ),
                        child: Text(
                          '$count $countUnit',
                          style: textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

class _GlassRoundButton extends StatelessWidget {
  const _GlassRoundButton({
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = SizedBox(
      width: 38,
      height: 38,
      child: LiquidGlassCard(
        borderRadius: AppRadius.pill,
        padding: EdgeInsets.zero,
        onTap: onTap,
        child: Icon(
          icon,
          size: 18,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// 列表行：全站统一的一行歌曲。
///
/// 与老实现相比：悬停时整行浮起一层玻璃、封面左上角序号、右侧播放键在悬停时浮现，
/// 播放中的行用主色标题 + 呼吸徽标，一眼能认出「正在播这首」。
class GlassSongRow extends StatefulWidget {
  const GlassSongRow({
    super.key,
    required this.song,
    this.index,
    this.active = false,
    this.playing = false,
    this.onTap,
    this.onMore,
    this.onMoreAt,
    this.favoriteButton,
    this.trailing,
    this.dense = false,
    this.showDuration = true,
    this.autoplayHint = false,
  });

  final Song song;
  final int? index;
  final bool active;
  final bool playing;
  final VoidCallback? onTap;
  final VoidCallback? onMore;

  /// 「⋯」与右键共用的入口：把鼠标位置给出去，菜单才会贴在指针旁。
  final void Function(Offset globalPosition)? onMoreAt;
  final Widget? favoriteButton;
  final Widget? trailing;
  final bool dense;
  final bool showDuration;
  final bool autoplayHint;

  @override
  State<GlassSongRow> createState() => _GlassSongRowState();
}

class _GlassSongRowState extends State<GlassSongRow> {
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    // 桌面双击模式下「单击」只把行标成选中，底色要跟着选中态变。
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
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final song = widget.song;
    final height = widget.dense
        ? LayoutSkeleton.songRowHeightDense
        : LayoutSkeleton.songRowHeight;
    final artSize = widget.dense ? 40.0 : 46.0;
    // 悬停/播放中才把行尾操作区显形，静止时整行是纯文字，不像一张张卡片。
    final actionsVisible = _hovered || widget.active;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: PlayTapArea(
        onPlay: widget.onTap,
        songHash: song.hash,
        // 桌面端右键 = 更多菜单，就在指针处弹出来。
        onSecondaryTapDown: widget.onMoreAt == null
            ? null
            : (details) => widget.onMoreAt!(details.globalPosition),
        // 行长收窄：歌名到行尾按钮不再隔着一千像素，且左边与页头标题同一条线。
        child: Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: LayoutSkeleton.songListMaxWidth,
            ),
            child: AnimatedContainer(
              duration: AppMotion.fast,
              curve: AppMotion.ease,
              height: height,
              margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              // 只留一层极淡的底色做「指针在这一行」的提示，不描边、不做卡片。
              decoration: BoxDecoration(
                color: widget.active
                    ? scheme.onSurface.withValues(alpha: .06)
                    : (SongSelection.instance.isSelected(song.hash)
                          ? scheme.onSurface.withValues(alpha: .05)
                          : (_hovered
                                ? scheme.onSurface.withValues(alpha: .035)
                                : Colors.transparent)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: artSize,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: SongArtwork(
                            song: song,
                            size: artSize,
                            borderRadius: widget.dense ? 8 : 10,
                          ),
                        ),
                        if (widget.index != null)
                          Positioned(
                            left: 3,
                            top: 3,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: .42),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '${widget.index}',
                                style: textTheme.labelSmall?.copyWith(
                                  color: Colors.white.withValues(alpha: .85),
                                  fontSize: 9,
                                  height: 1.2,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        if (widget.active)
                          Positioned(
                            right: -2,
                            bottom: -2,
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                color: scheme.surface,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: scheme.onSurface.withValues(
                                    alpha: .12,
                                  ),
                                ),
                              ),
                              child: Icon(
                                widget.playing
                                    ? Icons.graphic_eq_rounded
                                    : Icons.pause_rounded,
                                size: 11,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                song.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: widget.active
                                      ? scheme.onSurface
                                      : null,
                                ),
                              ),
                            ),
                            if (song.needsVip)
                              const Padding(
                                padding: EdgeInsets.only(left: 6),
                                child: _VipBadge(),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                song.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            if (song.albumName != null && !widget.dense) ...[
                              Text(
                                '  ·  ',
                                style: textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant.withValues(
                                    alpha: .55,
                                  ),
                                ),
                              ),
                              Flexible(
                                child: Text(
                                  song.albumName!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant.withValues(
                                      alpha: .8,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  // 时长只有拿到真值才显示；插件不给时长就别占一格「--:--」。
                  if (widget.showDuration &&
                      _durationText(song.duration).isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 10, right: 6),
                      child: Text(
                        _durationText(song.duration),
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  // 播放 / 收藏 / 更多：整块操作区只在指针落到这一行时显形，
                  // 静止的列表就是干净的两列文字（空间照旧留着，不定行跳）。
                  AnimatedOpacity(
                    duration: AppMotion.fast,
                    opacity: actionsVisible ? 1 : 0,
                    child: IgnorePointer(
                      ignoring: !actionsVisible,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _RowPlayButton(
                            playing: widget.playing,
                            onTap: widget.onTap,
                          ),
                          if (widget.favoriteButton != null)
                            widget.favoriteButton!,
                          if (widget.onMoreAt != null)
                            // 位置感知版「⋯」：菜单贴在按钮旁，而不是从底部升起来。
                            SizedBox(
                              width: 34,
                              height: 34,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTapUp: (details) =>
                                    widget.onMoreAt!(details.globalPosition),
                                child: Tooltip(
                                  message: '更多',
                                  child: Icon(
                                    Icons.more_horiz_rounded,
                                    size: 19,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            )
                          else if (widget.onMore != null)
                            SizedBox(
                              width: 34,
                              height: 34,
                              child: IconButton(
                                tooltip: '更多',
                                padding: EdgeInsets.zero,
                                iconSize: 19,
                                onPressed: widget.onMore,
                                icon: Icon(
                                  Icons.more_horiz_rounded,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            )
                          else if (widget.trailing != null)
                            widget.trailing!,
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 会员曲目标记：插件的 `_vip` 曲目通常取不到免费地址，列表里先标出来。
class _VipBadge extends StatelessWidget {
  const _VipBadge();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        'VIP',
        style: TextStyle(
          fontSize: 9,
          height: 1.3,
          fontWeight: FontWeight.w800,
          letterSpacing: .3,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _RowPlayButton extends StatelessWidget {
  const _RowPlayButton({required this.playing, required this.onTap});

  final bool playing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: SizedBox(
        width: 34,
        height: 34,
        child: Material(
          color: scheme.onSurface.withValues(alpha: .9),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Icon(
              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 19,
              color: scheme.surface,
            ),
          ),
        ),
      ),
    );
  }
}

/// 封面：优先网络封面，其次本地回退色块，保证列表行高度一致。

/// 空状态：一枚玻璃圆盘图标 + 一句人话 + 一个「下一步」按钮。
class GlassEmptyState extends StatelessWidget {
  const GlassEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 40, 28, 80),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.onSurface.withValues(alpha: .05),
                border: Border.all(
                  color: scheme.onSurface.withValues(alpha: .08),
                ),
              ),
              child: Icon(
                icon,
                size: 30,
                color: scheme.onSurface.withValues(alpha: .55),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.6,
                ),
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              FilledButton(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                ),
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 顶部横向胶囊条：榜单、筛选、快捷跳转共用。
class GlassChipBar extends StatefulWidget {
  const GlassChipBar({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
    this.padding = const EdgeInsets.symmetric(horizontal: 14),
    this.leadingIcon,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final EdgeInsetsGeometry padding;
  final IconData? leadingIcon;

  @override
  State<GlassChipBar> createState() => _GlassChipBarState();
}

class _GlassChipBarState extends State<GlassChipBar> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 横向条在桌面端默认不吃滚轮（滚轮只喂纵向列表），这里手动把纵向滚轮
  /// 转成横向滚动，否则条目一多右侧就被裁掉、鼠标也没有可用的翻页手段。
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta == 0) return;
    final position = _controller.position;
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target == position.pixels) return;
    _controller.jumpTo(target);
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: SizedBox(
        height: 44,
        child: ListView.separated(
          controller: _controller,
          scrollDirection: Axis.horizontal,
          padding: widget.padding,
          itemCount: widget.labels.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final selected = index == widget.selectedIndex;
            return Center(
              child: Material(
                color: selected
                    ? scheme.onSurface
                    : scheme.onSurface.withValues(alpha: .05),
                borderRadius: BorderRadius.circular(AppRadius.pill),
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  onTap: () => widget.onSelected(index),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 32),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (selected && widget.leadingIcon != null) ...[
                          Icon(
                            widget.leadingIcon,
                            size: 13,
                            color: scheme.surface.withValues(alpha: .9),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          widget.labels[index],
                          maxLines: 1,
                          style: textTheme.labelMedium?.copyWith(
                            color: selected ? scheme.surface : scheme.onSurface,
                            fontWeight: selected
                                ? FontWeight.w800
                                : FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

String _durationText(Duration? duration) {
  // 拿不到真时长就返回空串，交给调用方决定不显示这一格。
  if (duration == null || duration.inSeconds <= 0) return '';
  final total = duration.inSeconds;
  final m = total ~/ 60;
  final s = total % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// 便捷包装：把头部塞进 Sliver。
Widget sliverHeader(Widget header) => SliverToBoxAdapter(child: header);
