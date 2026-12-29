import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../services/local_library_service.dart';
import '../widgets/favorite_button.dart';
import '../widgets/glass_page.dart';
import '../widgets/song_actions.dart';
import '../widgets/toast.dart';

/// 本地歌单详情：曲目来自本机存储，播放直接进播放器队列。
class LocalPlaylistPage extends StatefulWidget {
  const LocalPlaylistPage({
    super.key,
    required this.playlistId,
    required this.player,
    this.auth,
    this.embedded = false,
    this.titleInTopBar = false,
  });

  final String playlistId;
  final PlayerController player;
  final AuthController? auth;

  /// 挂在主框架里（外壳提供背景与播放条）时为 true。
  final bool embedded;

  /// 标题已经由外壳顶栏显示（「← 歌单名」），页内不再重复大标题。
  final bool titleInTopBar;

  @override
  State<LocalPlaylistPage> createState() => _LocalPlaylistPageState();
}

class _LocalPlaylistPageState extends State<LocalPlaylistPage> {
  /// 删歌单用「点两次」确认，不走对话框（带输入的弹层在这台 Windows 上
  /// 按钮收不到点击，实测复现；纯确认弹层虽然能用，但这里也统一成两段式）。
  bool _deleteArmed = false;

  void _playAt(List<Song> songs, int index) {
    if (songs.isEmpty) return;
    widget.player.playSong(songs[index], queue: List<Song>.of(songs));
  }

  void _shuffle(List<Song> songs) {
    if (songs.isEmpty) return;
    final queue = [...songs]..shuffle();
    widget.player.playSong(queue.first, queue: queue);
  }

  Future<void> _handleDelete(String name) async {
    if (!_deleteArmed) {
      setState(() => _deleteArmed = true);
      Toast.info('再点一次就删掉「$name」，3 秒后自动取消');
      await Future<void>.delayed(const Duration(seconds: 3));
      if (mounted) setState(() => _deleteArmed = false);
      return;
    }
    await LocalLibraryService.instance.deletePlaylist(widget.playlistId);
    if (!mounted) return;
    Toast.info('已删除歌单「$name」');
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: LocalLibraryService.instance,
      builder: (context, _) {
        final playlist = LocalLibraryService.instance.playlistById(widget.playlistId);
        final songs = playlist?.songs ?? const <Song>[];
        return GlassPageScaffold(
          embedded: widget.embedded,
          slivers: [
            SliverToBoxAdapter(
              child: GlassPageHeader(
                title: playlist?.name ?? '歌单',
                showTitle: !widget.titleInTopBar,
                showBack: widget.titleInTopBar ? false : null,
                subtitle: '本地歌单 · 只存在本机',
                count: songs.length,
                actions: [
                  if (playlist != null)
                    TextButton.icon(
                      onPressed: () => _handleDelete(playlist.name),
                      icon: Icon(
                        _deleteArmed
                            ? Icons.warning_amber_rounded
                            : Icons.delete_outline_rounded,
                        size: 18,
                      ),
                      label: Text(_deleteArmed ? '确认删除' : '删除歌单'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        foregroundColor: _deleteArmed
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                        textStyle: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (songs.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 2, 16, 6),
                  child: Row(
                    children: [
                      FilledButton.icon(
                        onPressed: () => _playAt(songs, 0),
                        icon: const Icon(Icons.play_arrow_rounded, size: 18),
                        label: Text('播放全部 ${songs.length}'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: () => _shuffle(songs),
                        icon: const Icon(Icons.shuffle_rounded, size: 16),
                        label: const Text('随机'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (songs.isEmpty)
              const SliverToBoxAdapter(
                child: GlassEmptyState(
                  icon: Icons.music_note_rounded,
                  title: '这个歌单还是空的',
                  message: '在榜单页点「收藏」可以把整张榜单存进来。',
                ),
              )
            else
              SliverList.builder(
                itemCount: songs.length,
                itemBuilder: (context, index) {
                  final song = songs[index];
                  return ListenableBuilder(
                    listenable: widget.player.playbackTrackNotifier,
                    builder: (context, _) {
                      final active = widget.player.currentSong?.hash == song.hash;
                      return GlassSongRow(
                        song: song,
                        index: index + 1,
                        active: active,
                        playing: active && widget.player.isPlaying,
                        onTap: () => _playAt(songs, index),
                        onMoreAt: (position) => showSongRowMenu(
                          context: context,
                          song: song,
                          player: widget.player,
                          auth: widget.auth,
                          globalPosition: position,
                          onRemove: () => LocalLibraryService.instance
                              .removeSongFromPlaylist(widget.playlistId, song),
                          removeLabel: '从歌单移除',
                        ),
                        favoriteButton: widget.auth == null
                            ? null
                            : FavoriteIconButton(
                                song: song,
                                auth: widget.auth!,
                                size: 34,
                                iconSize: 18,
                              ),
                      );
                    },
                  );
                },
              ),
          ],
        );
      },
    );
  }
}
