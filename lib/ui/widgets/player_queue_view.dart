import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import 'card_menu.dart';
import 'choice_dialog.dart';
import 'favorite_button.dart';
import 'glass_sheet.dart';
import 'glass_surface.dart';
import 'marquee_text.dart';
import 'play_tap_area.dart';
import 'scroll_to_list_row.dart';
import 'song_artwork.dart';
import 'state_selector.dart';
import 'toast.dart';

void showPlayerQueue(
  BuildContext context, {
  required PlayerController player,
  required AuthController auth,
}) {
  showGlassSheet<void>(
    context: context,
    // 横屏默认半屏高度扣去标题后，往往看不到一首完整的歌曲。
    maxHeightRatio: .88,
    builder: (sheetContext) => SafeArea(
      child: PlayerQueueView(
        player: player,
        auth: auth,
        onSongSelected: () => Navigator.of(sheetContext).pop(),
      ),
    ),
  );
}

class PlaybackModeButton extends StatelessWidget {
  const PlaybackModeButton({
    super.key,
    required this.player,
    required this.color,
    required this.iconSize,
    this.constraints,
  });

  final PlayerController player;
  final Color color;
  final double iconSize;
  final BoxConstraints? constraints;

  @override
  Widget build(BuildContext context) {
    final fm = player.isPersonalFmActive;
    return IconButton(
      tooltip: player.playbackModeLabel,
      color: color,
      disabledColor: color.withValues(alpha: .65),
      padding: EdgeInsets.zero,
      constraints: constraints,
      iconSize: iconSize,
      icon: Icon(
        fm
            ? Icons.radio_rounded
            : switch (player.playbackMode) {
                PlaybackMode.playlistLoop => Icons.repeat_rounded,
                PlaybackMode.shuffle => Icons.shuffle_rounded,
                PlaybackMode.singleLoop => Icons.repeat_one_rounded,
              },
      ),
      onPressed: fm
          ? null
          : () {
              player.cyclePlaybackMode();
              Toast.show(
                '已切换到${player.playbackModeLabel}',
                duration: const Duration(milliseconds: 1100),
              );
            },
    );
  }
}

/// 播放队列面板（2027-01-02 定稿 A+D 版式）。
///
/// 结构自下而上四块：
/// 1. 标题行：只留「播放队列 + 计数」和右上一个「⋯」，清空/定位都收进菜单里，
///    不再和定位图标挤成一排；
/// 2. 当前歌曲卡：把「正在听的那首」从长列表里拎出来单独一张卡（带进度细线），
///    上百首队列里不用再靠找高亮行；
/// 3. 队列内搜索框：183 首时滚比搜慢太多；
/// 4. 分组列表：「待播」（可拖动）+「播放列表」，行内不再有序号、红心和 ×，
///    统一收进行尾的「⋯」。
class PlayerQueueView extends StatefulWidget {
  const PlayerQueueView({
    super.key,
    required this.player,
    required this.auth,
    this.onSongSelected,
    this.onClear,
  });

  final PlayerController player;
  final AuthController auth;
  final VoidCallback? onSongSelected;

  /// 保留旧入口的自定义清空操作。应用内各布局均使用控制器默认行为。
  final VoidCallback? onClear;

  @override
  State<PlayerQueueView> createState() => _PlayerQueueViewState();
}

class _PlayerQueueViewState extends State<PlayerQueueView> {
  final _scrollController = ScrollController();
  final _listKey = GlobalKey();
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(Song song, String q) {
    if (q.isEmpty) return true;
    final needle = q.toLowerCase();
    return song.title.toLowerCase().contains(needle) ||
        song.artist.toLowerCase().contains(needle);
  }

  Future<void> _clear() async {
    final player = widget.player;
    final queue = player.queue;
    final pending = player.pendingSongs;
    final current = player.currentSong;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => GlassAlertDialog(
        title: const Text('清空播放队列？'),
        content: const Text('仅保留当前歌曲，不影响原歌单。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (player != widget.player ||
        !identical(current, player.currentSong) ||
        !identical(queue, player.queue) ||
        !identical(pending, player.pendingSongs)) {
      Toast.info('队列已更新，请重新确认');
      return;
    }
    await player.clearUpcoming();
  }

  Future<void> _openHeaderMenu(Offset position) async {
    final player = widget.player;
    final canClear =
        player.queue.length > 1 ||
        player.pendingSongs.isNotEmpty ||
        player.isPersonalFmActive;
    final picked = await showCardContextMenu(
      context,
      globalPosition: position,
      items: [
        CardMenuItem(
          id: 'locate',
          label: '定位当前歌曲',
          enabled: player.currentIndex >= 0,
        ),
        null,
        CardMenuItem(
          id: 'clear',
          label: '清空播放队列',
          enabled: canClear,
          tone: CardMenuTone.danger,
        ),
      ],
    );
    if (!mounted || picked == null) return;
    if (picked == 'locate') {
      if (_query.isNotEmpty) {
        setState(() {
          _query = '';
          _searchController.clear();
        });
      }
      if (player.currentIndex >= 0) {
        scrollToListRow(
          controller: _scrollController,
          listKey: _listKey,
          index: player.currentIndex,
        );
      }
      return;
    }
    if (picked == 'clear') {
      if (widget.onClear != null) {
        widget.onClear!();
      } else {
        await _clear();
      }
    }
  }

  Future<void> _openRowMenu(
    Offset position,
    Song song, {
    required bool inPending,
    required int index,
  }) async {
    final player = widget.player;
    final liked = FavoriteAction.isLiked(widget.auth, song);
    final pendingSnapshot = player.pendingSongs;
    final queueSnapshot = player.queue;
    final picked = await showCardContextMenu(
      context,
      globalPosition: position,
      items: [
        CardMenuItem(
          id: 'favorite',
          label: liked ? '取消收藏' : '收藏到我的喜欢',
          enabled: FavoriteAction.canToggle(song),
        ),
        if (!inPending) const CardMenuItem(id: 'pending', label: '加入待播'),
        null,
        CardMenuItem(
          id: 'remove',
          label: inPending ? '从待播移出' : '从队列移除',
          tone: CardMenuTone.danger,
        ),
      ],
    );
    if (!mounted || picked == null) return;
    if (picked == 'favorite') {
      await FavoriteAction.toggle(context, widget.auth, song);
      return;
    }
    if (picked == 'pending') {
      final added = await player.addToQueue(song);
      if (!mounted) return;
      Toast.info(added ? '已加入待播' : '这首歌已经在待播里了');
      return;
    }
    if (picked == 'remove') {
      if (inPending) {
        // 菜单打开期间列表可能已被切歌消费掉，按列表身份再核一次。
        if (identical(pendingSnapshot, player.pendingSongs)) {
          unawaited(player.removePendingAt(index));
        }
      } else if (identical(queueSnapshot, player.queue)) {
        unawaited(player.removeQueueAt(index));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableSelector<
      ({
        int queueId,
        int queueLen,
        int pendingId,
        int pendingLen,
        int currentIndex,
        String? currentSongKey,
        bool isPlaying,
        bool isFm,
      })
    >(
      listenable: widget.player,
      selector: () {
        final player = widget.player;
        final queue = player.queue;
        final pending = player.pendingSongs;
        final song = player.currentSong;
        return (
          queueId: identityHashCode(queue),
          queueLen: queue.length,
          pendingId: identityHashCode(pending),
          pendingLen: pending.length,
          currentIndex: player.currentIndex,
          currentSongKey: song == null
              ? null
              : '${song.source.name}|${song.id}|${song.hash}|${song.coverUrl}',
          isPlaying: player.isPlaying,
          isFm: player.isPersonalFmActive,
        );
      },
      builder: (context, _, _) {
        final player = widget.player;
        final queue = player.queue;
        final pending = player.pendingSongs;
        final currentIndex = player.currentIndex;
        final colors = Theme.of(context).colorScheme;
        final currentSong = player.currentSong;
        final compact = MediaQuery.sizeOf(context).width < 300;

        // 过滤时保留原索引：菜单里的移除要按「队列里的第几首」算，
        // 用过滤后的序号会删错歌。
        final shownPending = <(int, Song)>[
          for (var i = 0; i < pending.length; i++)
            if (_matches(pending[i], _query)) (i, pending[i]),
        ];
        final shownQueue = <(int, Song)>[
          for (var i = 0; i < queue.length; i++)
            if (_matches(queue[i], _query)) (i, queue[i]),
        ];
        final filtering = _query.isNotEmpty;
        final empty = queue.isEmpty && pending.isEmpty;

        return Column(
          children: [
            _buildHeader(context, colors, queue.length, currentIndex, compact),
            if (currentSong != null)
              _NowPlayingCard(
                song: currentSong,
                player: player,
                compact: compact,
              ),
            _buildSearch(colors),
            Expanded(
              child: empty
                  ? Center(
                      child: Text(
                        '播放队列为空',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    )
                  : filtering && shownQueue.isEmpty && shownPending.isEmpty
                  ? Center(
                      child: Text(
                        '队列里没有匹配「$_query」的歌',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    )
                  : CustomScrollView(
                      controller: _scrollController,
                      slivers: [
                        if (shownPending.isNotEmpty) ...[
                          _SectionTitle('待播 · ${shownPending.length} 首'),
                          SliverReorderableList(
                            // 切歌消费待播曲时取消旧拖动，避免索引指向另一首。
                            key: ObjectKey(pending),
                            itemExtent: 56,
                            itemCount: shownPending.length,
                            onReorderItem: (from, to) {
                              // 过滤状态下的拖动会把顺序映射到错的歌，直接禁用。
                              if (filtering) return;
                              if (identical(pending, player.pendingSongs)) {
                                unawaited(player.movePending(from, to));
                              }
                            },
                            itemBuilder: (context, i) {
                              final (index, song) = shownPending[i];
                              return _QueueRow(
                                key: ObjectKey(song),
                                song: song,
                                active: false,
                                isPlaying: false,
                                draggable: !filtering && pending.length > 1,
                                dragIndex: i,
                                onTap: () {
                                  if (!identical(
                                    pending,
                                    player.pendingSongs,
                                  )) {
                                    return;
                                  }
                                  widget.onSongSelected?.call();
                                  unawaited(player.playPendingAt(index));
                                },
                                onMore: (position) => _openRowMenu(
                                  position,
                                  song,
                                  inPending: true,
                                  index: index,
                                ),
                              );
                            },
                          ),
                          _SectionTitle(
                            player.isPersonalFmActive ? '私人 FM' : '播放列表',
                          ),
                        ],
                        SliverPrototypeExtentList.builder(
                          key: _listKey,
                          itemCount: shownQueue.length,
                          prototypeItem: const SizedBox(height: 56),
                          itemBuilder: (context, i) {
                            final (index, song) = shownQueue[i];
                            final active = index == currentIndex;
                            return _QueueRow(
                              song: song,
                              active: active,
                              isPlaying: player.isPlaying,
                              onTap: () {
                                if (!identical(queue, player.queue)) return;
                                widget.onSongSelected?.call();
                                unawaited(player.playQueueAt(index));
                              },
                              onMore: (position) => _openRowMenu(
                                position,
                                song,
                                inPending: false,
                                index: index,
                              ),
                            );
                          },
                        ),
                        const SliverToBoxAdapter(child: SizedBox(height: 8)),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    ColorScheme colors,
    int queueLen,
    int currentIndex,
    bool compact,
  ) {
    return Padding(
      padding: compact
          ? const EdgeInsets.only(left: 12, right: 4)
          : const EdgeInsets.fromLTRB(20, 4, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  compact ? '队列' : '播放队列',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  currentIndex >= 0 && !compact
                      ? '$queueLen 首 · 正在播放第 ${currentIndex + 1} 首'
                      : '$queueLen 首',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
          Builder(
            builder: (buttonContext) => IconButton(
              tooltip: '队列操作',
              onPressed: () {
                final box = buttonContext.findRenderObject() as RenderBox?;
                final position =
                    (box?.localToGlobal(Offset(box.size.width, box.size.height)) ??
                    Offset.zero);
                unawaited(_openHeaderMenu(position));
              },
              icon: const Icon(Icons.more_horiz_rounded, size: 20),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearch(ColorScheme colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: SizedBox(
        height: 34,
        child: TextField(
          controller: _searchController,
          onChanged: (value) => setState(() => _query = value.trim()),
          textAlignVertical: TextAlignVertical.center,
          style: const TextStyle(fontSize: 12.5),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: colors.onSurface.withValues(alpha: .05),
            hintText: '在这个队列里找歌',
            hintStyle: TextStyle(
              fontSize: 12.5,
              color: colors.onSurfaceVariant.withValues(alpha: .85),
            ),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 16,
              color: colors.onSurfaceVariant,
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 34,
              minHeight: 34,
            ),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: '清除',
                    iconSize: 15,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                    icon: const Icon(Icons.close_rounded),
                  ),
            contentPadding: const EdgeInsets.symmetric(vertical: 8),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide.none,
            ),
          ),
          // 输入框里按 Esc 直接退出搜索，别把 Esc 让给外层关闭面板。
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
        ),
      ),
    );
  }
}

/// 顶部「正在播放」卡：把当前曲从长列表里拎出来。
class _NowPlayingCard extends StatelessWidget {
  const _NowPlayingCard({
    required this.song,
    required this.player,
    required this.compact,
  });

  final Song song;
  final PlayerController player;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => unawaited(player.togglePlay()),
          child: DecoratedBox(
            decoration: glassCardDecoration(context, radius: 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                children: [
                  Padding(
                    padding: EdgeInsets.all(compact ? 6 : 8),
                    child: Row(
                      children: [
                        SongArtwork(
                          song: song,
                          size: compact ? 34 : 40,
                          borderRadius: 9,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              MarqueeText(
                                text: song.title,
                                style: TextStyle(
                                  fontSize: 13,
                                  height: 1.2,
                                  fontWeight: FontWeight.w700,
                                  color: colors.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                song.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.2,
                                  color: colors.onSurface.withValues(
                                    alpha: .62,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox.square(
                          dimension: 34,
                          child: IconButton(
                            tooltip: player.isPlaying ? '暂停' : '播放',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 34,
                              height: 34,
                            ),
                            iconSize: 19,
                            onPressed: () => unawaited(player.togglePlay()),
                            icon: Icon(
                              player.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 卡底细进度：贴在卡下沿，2px，读得出现在放到哪。
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ValueListenableBuilder<Duration>(
                      valueListenable: player.positionNotifier,
                      builder: (context, position, _) {
                        final total = player.duration.inMilliseconds;
                        final ratio = total <= 0
                            ? 0.0
                            : (position.inMilliseconds / total).clamp(0.0, 1.0);
                        return SizedBox(
                          height: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: ratio,
                              child: Container(
                                height: 2,
                                color: colors.primary.withValues(alpha: .85),
                              ),
                            ),
                          ),
                        );
                      },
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

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
        child: Text(title, style: Theme.of(context).textTheme.labelLarge),
      ),
    );
  }
}

/// 队列行（无序号、无红心、无 ×）：行尾「⋯」在悬停时浮出。
class _QueueRow extends StatefulWidget {
  const _QueueRow({
    super.key,
    required this.song,
    required this.active,
    required this.isPlaying,
    required this.onTap,
    required this.onMore,
    this.draggable = false,
    this.dragIndex = 0,
  });

  final Song song;
  final bool active;
  final bool isPlaying;
  final VoidCallback onTap;
  final ValueChanged<Offset> onMore;
  final bool draggable;
  final int dragIndex;

  @override
  State<_QueueRow> createState() => _QueueRowState();
}

class _QueueRowState extends State<_QueueRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 300;
    final titleStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: widget.active
          ? colors.onSurface
          : colors.onSurface.withValues(alpha: .88),
      fontWeight: widget.active ? FontWeight.w700 : FontWeight.w500,
      height: 1.15,
      fontSize: 13,
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: PlayTapTile(
        onPlay: widget.onTap,
        songHash: widget.song.hash,
        builder: (context, hovered, selected) {
          final highlight = widget.active || _hovered || hovered || selected;
          return Container(
            height: 56,
            decoration: BoxDecoration(
              color: widget.active
                  ? colors.onSurface.withValues(alpha: .09)
                  : (highlight
                        ? colors.onSurface.withValues(alpha: .05)
                        : Colors.transparent),
              borderRadius: BorderRadius.circular(10),
            ),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Row(
                children: [
                  const SizedBox(width: 6),
                  SizedBox(
                    width: widget.draggable ? 24 : 4,
                    child: widget.draggable
                        ? ReorderableDragStartListener(
                            index: widget.dragIndex,
                            child: const Icon(
                              Icons.drag_handle_rounded,
                              size: 16,
                              semanticLabel: '拖动排序',
                            ),
                          )
                        : null,
                  ),
                  if (widget.active)
                    Padding(
                      padding: const EdgeInsets.only(right: 2),
                      child: Icon(
                        widget.isPlaying
                            ? Icons.graphic_eq_rounded
                            : Icons.pause_rounded,
                        size: 16,
                        semanticLabel: '当前歌曲',
                        color: colors.primary,
                      ),
                    ),
                  if (!compact) ...[
                    SongArtwork(
                      song: widget.song,
                      size: 40,
                      borderRadius: 8,
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        widget.active
                            ? MarqueeText(
                                text: widget.song.title,
                                style: titleStyle,
                              )
                            : Text(
                                widget.song.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: titleStyle,
                              ),
                        const SizedBox(height: 2),
                        Text(
                          widget.song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.15,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 「⋯」只在悬停/选中时出现：行右侧平时是空的。
                  AnimatedOpacity(
                    opacity: highlight ? 1 : 0,
                    duration: const Duration(milliseconds: 120),
                    child: Builder(
                      builder: (buttonContext) => IconButton(
                        tooltip: '更多',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 30,
                        ),
                        iconSize: 18,
                        color: colors.onSurfaceVariant,
                        onPressed: () {
                          final box =
                              buttonContext.findRenderObject() as RenderBox?;
                          if (box == null) return;
                          widget.onMore(
                            box.localToGlobal(
                              Offset(box.size.width, box.size.height),
                            ),
                          );
                        },
                        icon: const Icon(Icons.more_horiz_rounded),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
