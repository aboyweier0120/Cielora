import 'package:flutter/material.dart';

import '../widgets/favorite_button.dart';
import '../widgets/glass_page.dart';
import '../widgets/mini_player.dart';
import '../widgets/song_action_sheets.dart';
import '../widgets/toast.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../services/music_api.dart';
import 'artist_detail_page.dart';
import '../navigation/content_route.dart';

/// 最近播放：按时间倒序列出播放过的歌，可整队列续播。
class PlaybackHistoryPage extends StatefulWidget {
  const PlaybackHistoryPage({
    super.key,
    required this.api,
    required this.auth,
    required this.player,
    this.embedded = false,
    this.titleInTopBar = false,
  });

  final MusicApi api;
  final AuthController auth;
  final PlayerController player;

  /// 挂在主框架里（左侧导航）时为 true，背景与迷你播放条由外壳提供。
  final bool embedded;

  /// 作为内层路由打开时为 true：标题已经由外壳顶栏显示（「← 最近播放」），
  /// 页内不再重复大标题与返回箭头（docs §2.5 A2）。
  final bool titleInTopBar;

  @override
  State<PlaybackHistoryPage> createState() => _PlaybackHistoryPageState();
}

class _PlaybackHistoryPageState extends State<PlaybackHistoryPage> {
  Future<List<Song>>? _future;
  final _limit = 200;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    setState(() {
      _future = widget.player.getPlaybackHistory(limit: _limit);
    });
  }

  Future<void> _confirmClear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('清空播放历史'),
          content: const Text('确定要清空全部播放历史吗？此操作不可恢复。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('清空'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.player.clearPlaybackHistory();
    } catch (_) {
      Toast.error('未能清空播放历史');
      return;
    }
    Toast.success('已清空播放历史');
    if (mounted) _reload();
  }

  void _openArtist(Song song) {
    if (song.source != SongSource.kugou) {
      Toast.info(
        song.source == SongSource.local ? '本地歌曲暂不支持查看歌手' : '其他平台歌曲暂不支持查看歌手',
      );
      return;
    }
    final artist = song.artists.firstWhere(
      (a) => a.name.isNotEmpty,
      orElse: () => const ArtistRef(id: '', name: ''),
    );
    if (artist.name.isEmpty) return;
    Navigator.of(context).push(
      contentRoute(
        title: artist.name,
        builder: (_) => ArtistDetailPage(
          api: widget.api,
          auth: widget.auth,
          artist: artist,
          player: widget.player,
        ),
      ),
    );
  }

  void _play(Song song, List<Song> all) {
    widget.player.playSong(song, queue: List<Song>.of(all));
  }

  void _showMore(Song song) {
    showSongActionSheet(
      context: context,
      song: song,
      actions: [
        SongSheetAction(
          icon: Icons.play_arrow_rounded,
          title: '立即播放',
          onTap: () => widget.player.playSong(song),
        ),
        SongSheetAction(
          icon: Icons.queue_music_rounded,
          title: '下一首播放',
          onTap: () => addSongToQueueWithFeedback(
            context: context,
            player: widget.player,
            song: song,
          ),
        ),
        SongSheetAction(
          icon: Icons.playlist_add_rounded,
          title: '添加到歌单',
          onTap: () => showAddToPlaylistSheet(
            context: context,
            auth: widget.auth,
            song: song,
          ),
        ),
        SongSheetAction(
          icon: Icons.person_rounded,
          title: '查看歌手',
          onTap: () => _openArtist(song),
        ),
        if (widget.player.downloadController != null)
          SongSheetAction(
            icon: widget.player.downloadController!.isDownloaded(song)
                ? Icons.download_done_rounded
                : Icons.download_rounded,
            title: widget.player.downloadController!.isDownloaded(song)
                ? '已下载'
                : '下载',
            onTap: () => widget.player.downloadController!.download(
              song,
              widget.player.downloadQuality,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Song>>(
      future: _future,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final songs = snapshot.data ?? const <Song>[];

        return GlassPageScaffold(
          embedded: widget.embedded,
          miniPlayer: widget.embedded
              ? null
              : MiniPlayer(player: widget.player, auth: widget.auth),
          slivers: [
            SliverToBoxAdapter(
              child: GlassPageHeader(
                title: '最近播放',
                // 内层路由的标题归外壳顶栏（「← 最近播放」），页内只留副标题 + 操作。
                showTitle: !widget.titleInTopBar,
                showBack: widget.titleInTopBar ? false : null,
                subtitle: '按时间倒序排，最多 200 首',
                count: loading ? null : songs.length,
                actions: [
                  IconButton(
                    tooltip: '清空历史',
                    onPressed: songs.isEmpty ? null : _confirmClear,
                    icon: const Icon(Icons.delete_sweep_outlined, size: 20),
                  ),
                ],
              ),
            ),
            if (loading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(top: 80),
                  child: Center(child: CircularProgressIndicator()),
                ),
              )
            else if (snapshot.hasError)
              SliverToBoxAdapter(
                child: GlassEmptyState(
                  icon: Icons.error_outline_rounded,
                  title: '读取播放历史失败',
                  message: '${snapshot.error}',
                  actionLabel: '重试',
                  onAction: _reload,
                ),
              )
            else if (songs.isEmpty)
              SliverToBoxAdapter(
                child: GlassEmptyState(
                  icon: Icons.history_rounded,
                  title: '还没有播放记录',
                  message: '播放过的歌曲会自动记在这里，方便你随时接着听。',
                  actionLabel: '去搜一首',
                  onAction: () => Navigator.of(context).maybePop(),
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
                      final active =
                          widget.player.currentSong?.hash == song.hash;
                      return GlassSongRow(
                        song: song,
                        index: index + 1,
                        active: active,
                        playing: active && widget.player.isPlaying,
                        onTap: () => _play(song, songs),
                        onMore: () => _showMore(song),
                        favoriteButton: FavoriteIconButton(
                          song: song,
                          auth: widget.auth,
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
