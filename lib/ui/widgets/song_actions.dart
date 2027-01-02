import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../pages/song_detail_page.dart';
import 'song_action_sheets.dart';
import 'toast.dart';

/// 桌面端门槛：窗口宽度到这里就用「跟着鼠标走」的浮动菜单，
/// 更窄（手机 / 窄窗）才退回底部弹层。底层的分派只在这一个地方。
const double songMenuDesktopWidth = 760;

bool songMenuPrefersDesktop(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= songMenuDesktopWidth;

/// 全站统一的歌曲操作清单。
///
/// 右键与行尾「⋯」拿到的是同一份东西——不再各页各写一套，
/// 以后加一项只改这里，所有列表一起生效。
List<SongSheetAction> buildSongActions({
  required BuildContext context,
  required Song song,
  required PlayerController player,
  AuthController? auth,
  VoidCallback? onPlay,
  VoidCallback? onAddToPlaylist,
  VoidCallback? onViewArtist,
  VoidCallback? onViewAlbum,
  VoidCallback? onRemove,
  String removeLabel = '从当前列表移除',
  List<SongSheetAction> extraActions = const [],
}) {
  final downloader = player.downloadController;
  // 红心只写本地（PRD §4.7）：不登录、任何音源都能收藏。
  final canCollect = auth != null && song.hash.trim().isNotEmpty;
  final liked = canCollect && auth.isLiked(song);

  return [
    SongSheetAction(
      icon: Icons.play_arrow_rounded,
      title: '立即播放',
      onTap: onPlay ?? () => player.playSong(song),
    ),
    SongSheetAction(
      icon: Icons.queue_music_rounded,
      title: '下一首播放',
      onTap: () => addSongToQueueWithFeedback(
        context: context,
        player: player,
        song: song,
      ),
    ),
    if (canCollect)
      SongSheetAction(
        icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        title: liked ? '取消收藏' : '收藏到我的喜欢',
        onTap: () async {
          await auth.toggleLike(song);
          if (context.mounted) {
            Toast.info(liked ? '已取消收藏' : '已收藏到我的喜欢');
          }
        },
      ),
    if (canCollect && song.source == SongSource.kugou)
      SongSheetAction(
        icon: Icons.playlist_add_rounded,
        title: '添加到歌单',
        onTap:
            onAddToPlaylist ??
            () => showAddToPlaylistSheet(
              context: context,
              auth: auth,
              song: song,
            ),
      ),
    // 下载总开关（设置 → 下载）默认关闭：关闭时不出现下载项，避免点了没反应。
    if (downloader != null && downloader.downloadEnabled)
      SongSheetAction(
        icon: downloader.isDownloaded(song)
            ? Icons.download_done_rounded
            : Icons.download_rounded,
        title: downloader.isDownloaded(song) ? '已下载' : '下载',
        onTap: () => downloader.download(song, player.downloadQuality),
      ),
    // 「查看歌手」只在真有歌手数据时出现。
    //
    // 插件源的曲目只有 artist 字符串、没有 artists 结构（点进去必然没东西可看，
    // 以前还会静默 return，用户看到的就是「点了没反应」）。所以这里按数据判，
    // 不按调用方传没传判。
    if (onViewArtist != null &&
        song.artists.any((a) => a.name.trim().isNotEmpty))
      SongSheetAction(
        icon: Icons.person_outline_rounded,
        title: '查看歌手',
        onTap: onViewArtist,
      ),
    if (onViewAlbum != null)
      SongSheetAction(
        icon: Icons.album_outlined,
        title: '查看专辑',
        onTap: onViewAlbum,
      ),
    // 「查看评论」已移除（2027-01-02）：评论只接酷狗 / 网易云两家自有接口，
    // MusicFree 协议没有评论方法，插件源的曲目点了只会弹「只支持酷狗/网易云」。
    // 与其留一个永远打不开的入口，不如不出现。
    SongSheetAction(
      icon: Icons.info_outline_rounded,
      title: '歌曲信息',
      onTap: () => openSongDetailPage(context, song, api: player.api),
    ),
    SongSheetAction(
      icon: Icons.copy_rounded,
      title: '复制歌曲信息',
      onTap: () async {
        await Clipboard.setData(
          ClipboardData(text: '${song.title} - ${song.artist}'),
        );
        Toast.info('已复制歌名与歌手');
      },
    ),
    // 各页自己的补充项（如在资源管理器中显示），排在通用项之后。
    ...extraActions,
    if (onRemove != null)
      SongSheetAction(
        icon: Icons.playlist_remove_rounded,
        title: removeLabel,
        danger: true,
        onTap: onRemove,
      ),
  ];
}

/// 歌曲行的统一菜单入口。
///
/// [globalPosition] 有值（右键、或从「⋯」按钮点出来）且窗口够宽时，
/// 菜单浮在鼠标位置；否则走底部弹层，手机端还是原样的手感。
Future<void> showSongRowMenu({
  required BuildContext context,
  required Song song,
  required PlayerController player,
  AuthController? auth,
  Offset? globalPosition,
  VoidCallback? onPlay,
  VoidCallback? onAddToPlaylist,
  VoidCallback? onViewArtist,
  VoidCallback? onViewAlbum,
  VoidCallback? onRemove,
  String removeLabel = '从当前列表移除',
  List<SongSheetAction> extraActions = const [],
}) async {
  final actions = buildSongActions(
    context: context,
    song: song,
    player: player,
    auth: auth,
    onPlay: onPlay,
    onAddToPlaylist: onAddToPlaylist,
    onViewArtist: onViewArtist,
    onViewAlbum: onViewAlbum,
    onRemove: onRemove,
    removeLabel: removeLabel,
    extraActions: extraActions,
  );
  if (actions.isEmpty) return;

  if (globalPosition != null && songMenuPrefersDesktop(context)) {
    await showDesktopSongContextMenu(
      context: context,
      globalPosition: globalPosition,
      song: song,
      actions: actions,
    );
    return;
  }
  await showSongActionSheet(context: context, song: song, actions: actions);
}
