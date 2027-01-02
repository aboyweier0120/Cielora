import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../design_tokens.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import 'artwork.dart';
import 'glass_surface.dart';
import 'song_artwork.dart';
import 'toast.dart';
import 'glass_sheet.dart';

class SongSheetAction {
  const SongSheetAction({
    required this.icon,
    required this.title,
    this.subtitle,
    this.danger = false,
    this.isGrid = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool danger;
  final bool isGrid;
  final FutureOr<void> Function() onTap;
}

Future<void> showDesktopSongContextMenu({
  required BuildContext context,
  required Offset globalPosition,
  required Song song,
  required List<SongSheetAction> actions,
}) {
  return showDesktopActionsMenu(
    context: context,
    globalPosition: globalPosition,
    title: song.title,
    subtitle: song.artist,
    actions: actions,
  );
}

/// 「跟着鼠标走」的浮动操作菜单（歌曲行、歌单卡共用一套样式）。
///
/// 坐标必须和菜单真正落地的那个 Overlay 对齐。
///
/// 外壳把页面放进内层 Navigator，`Overlay.of(context)` 拿到的是**内容区**的
/// Overlay（原点在导航栏右侧、顶栏下沿），而右键/⋯ 传来的是窗口全局坐标：
/// 直接塞进去会整体偏 (导航宽, 顶栏高)，表现为菜单从指针右下方 240/60 处冒出。
/// 所以统一推到根 Overlay（整窗）并按它的 RenderBox 换算，菜单才会贴着指针。
Future<void> showDesktopActionsMenu({
  required BuildContext context,
  required Offset globalPosition,
  required String title,
  String? subtitle,
  required List<SongSheetAction> actions,
}) async {
  final overlay =
      Overlay.of(context, rootOverlay: true).context.findRenderObject()
          as RenderBox?;
  if (overlay == null || actions.isEmpty) return;
  final localPosition = overlay.globalToLocal(globalPosition);
  final dark = Theme.of(context).brightness == Brightness.dark;
  final scheme = Theme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final viewport = overlay.size;

  // 尺寸全部显式给定：自绘浮层没有 Material 的默认内边距可依赖，
  // 位置也要在弹之前算好，否则会出现「先落错位置再跳一下」。
  const menuWidth = 266.0;
  const headerHeight = 46.0;
  const itemHeight = 40.0;
  const padV = 8.0;
  final menuHeight = headerHeight + 1 + actions.length * itemHeight + padV;
  const gap = 2.0;
  final left = (localPosition.dx + gap + menuWidth <= viewport.width - 8)
      ? localPosition.dx + gap
      : math.max(8.0, localPosition.dx - gap - menuWidth);
  final top = (localPosition.dy + gap + menuHeight <= viewport.height - 8)
      ? localPosition.dy + gap
      : math.max(8.0, localPosition.dy - gap - menuHeight);

  // 2027-01-02 用户定稿：「看着别扭的，全部换成玻璃弹层」。
  // 原来这里走 Material 的 showMenu——浅色主题是一块不透明的白卡，
  // 压在磨砂外壳上像贴了张纸。改成自绘浮层后与设置页弹层同材料：
  // 14 圆角、panel 档、78% 实底、18 sigma 磨砂、无遮罩色。
  final selected = await showGeneralDialog<SongSheetAction>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: '关闭菜单',
    barrierColor: Colors.transparent,
    transitionDuration: Duration.zero,
    pageBuilder: (dialogContext, _, __) {
      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            width: menuWidth,
            child: GlassSurface(
              radius: 14,
              weight: GlassWeight.panel,
              solidFill: dark
                  ? const Color(0xFF12151C).withValues(alpha: .78)
                  : Colors.white.withValues(alpha: .78),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurface,
                              ),
                            ),
                            if (subtitle != null)
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Container(
                        height: 1,
                        color: scheme.onSurface.withValues(alpha: .10),
                      ),
                      for (final action in actions)
                        InkWell(
                          onTap: () =>
                              Navigator.of(dialogContext).pop(action),
                          child: SizedBox(
                            height: itemHeight,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    action.icon,
                                    size: 18,
                                    color: action.danger
                                        ? scheme.error
                                        : scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 10),
                                  Flexible(
                                    child: Text(
                                      action.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: action.danger
                                            ? scheme.error
                                            : null,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: padV),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
  if (selected != null && context.mounted) {
    await selected.onTap();
  }
}

Future<void> showSongActionSheet({
  required BuildContext context,
  required Song song,
  required List<SongSheetAction> actions,
}) async {
  final SongSheetAction? selected;
  final gridActions = actions.where((a) => a.isGrid).toList();
  final listActions = actions.where((a) => !a.isGrid).toList();

  selected = await showGlassSheet<SongSheetAction>(
    context: context,
    builder: (sheetContext) {
      final colorScheme = Theme.of(sheetContext).colorScheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Song info
                Row(
                  children: [
                    SongArtwork(song: song, size: 52, borderRadius: 10),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(sheetContext).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(sheetContext).textTheme.bodyMedium
                                ?.copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '分享歌曲',
                      icon: const Icon(Icons.share_outlined),
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                        final shareText =
                            '🎵 推荐歌曲：《${song.title}》 - ${song.artist}'
                            '${song.albumName != null && song.albumName!.isNotEmpty ? '（专辑：${song.albumName}）' : ''}\n'
                            '来自 Cielora';
                        Clipboard.setData(ClipboardData(text: shareText));
                        Toast.success('已复制歌曲分享信息到剪贴板');
                      },
                    ),
                  ],
                ),
                // Actions card (grid + list in one unified card)
                if (gridActions.isNotEmpty || listActions.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Material(
                    color: colorScheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Grid actions (icon + text, 3-column grid)
                        if (gridActions.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 12,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (
                                  var row = 0;
                                  row * 3 < gridActions.length;
                                  row++
                                )
                                  Row(
                                    children: [
                                      for (var col = 0; col < 3; col++)
                                        Expanded(
                                          child:
                                              row * 3 + col < gridActions.length
                                              ? _GridItem(
                                                  action:
                                                      gridActions[row * 3 +
                                                          col],
                                                )
                                              : const SizedBox.shrink(),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        // Divider between grid and list
                        if (gridActions.isNotEmpty && listActions.isNotEmpty)
                          const Divider(height: 1, indent: 16, endIndent: 16),
                        // List actions
                        for (
                          var index = 0;
                          index < listActions.length;
                          index++
                        ) ...[
                          _SongActionTile(action: listActions[index]),
                          if (index != listActions.length - 1)
                            const Divider(height: 1, indent: 58),
                        ],
                      ],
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

  if (selected != null && context.mounted) {
    await selected.onTap();
  }
}

class _GridItem extends StatelessWidget {
  const _GridItem({required this.action});

  final SongSheetAction action;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final color = action.danger ? colorScheme.error : colorScheme.onSurface;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).pop(action),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: .6),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Icon(action.icon, color: color, size: 21),
          ),
          const SizedBox(height: 5),
          Text(
            action.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
              fontSize: 12,
            ),
          ),
          if (action.subtitle != null)
            Text(
              action.subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontSize: 10,
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> showAddToPlaylistSheet({
  required BuildContext context,
  required AuthController auth,
  required Song song,
}) async {
  if (song.source != SongSource.kugou) {
    Toast.info(
      song.source == SongSource.local ? '本地歌曲暂不支持添加到歌单' : '其他平台歌曲暂不支持添加到歌单',
    );
    return;
  }
  final playlists = auth.createdPlaylists
      .where((playlist) => playlist.listId?.isNotEmpty == true)
      .toList();
  final picked = await showGlassSheet<PlaylistSummary>(
    context: context,
    builder: (sheetContext) {
      final colorScheme = Theme.of(sheetContext).colorScheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '添加到歌单',
                style: Theme.of(
                  sheetContext,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 12),
              if (playlists.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    '还没有可添加的歌单',
                    style: Theme.of(sheetContext).textTheme.bodyMedium
                        ?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                )
              else
                Flexible(
                  child: Material(
                    color: Colors.transparent,
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: playlists.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 4),
                      itemBuilder: (context, index) {
                        final playlist = playlists[index];
                        return ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                          ),
                          leading: Artwork(
                            url: playlist.coverUrl,
                            size: 46,
                            borderRadius: 9,
                          ),
                          title: Text(
                            playlist.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text('${playlist.songCount ?? 0} 首歌'),
                          onTap: () => Navigator.of(context).pop(playlist),
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  if (picked == null || !context.mounted) return;

  try {
    await auth.addSongToPlaylist(picked, song);
    if (auth.errorMessage != null) {
      Toast.error(auth.errorMessage!);
      return;
    }
    Toast.success('已添加到 ${picked.title}');
  } catch (error) {
    Toast.error('添加失败：$error');
  }
}

Future<void> addSongToQueueWithFeedback({
  required BuildContext context,
  required PlayerController player,
  required Song song,
}) async {
  try {
    final wasEmpty = player.currentSong == null;
    final alreadyQueued = player.isQueuedNext(song);
    final added = await player.addToQueue(song);
    if (!added) {
      Toast.info(alreadyQueued ? '已在待播列表中' : '已是当前歌曲');
    } else {
      Toast.success(wasEmpty ? '已加入播放队列，点击播放即可收听' : '已加入待播列表');
    }
  } catch (error) {
    Toast.error('添加失败：$error');
  }
}

class _SongActionTile extends StatelessWidget {
  const _SongActionTile({required this.action});

  final SongSheetAction action;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final color = action.danger ? colorScheme.error : colorScheme.onSurface;
    return ListTile(
      leading: Icon(action.icon, color: color),
      title: Text(action.title, style: TextStyle(color: color)),
      subtitle: action.subtitle == null ? null : Text(action.subtitle!),
      onTap: () => Navigator.of(context).pop(action),
    );
  }
}
