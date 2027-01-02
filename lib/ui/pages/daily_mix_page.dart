import 'package:flutter/material.dart';

import '../widgets/favorite_button.dart';
import '../widgets/glass_page.dart';
import '../widgets/mini_player.dart';
import '../widgets/song_actions.dart';
import '../widgets/toast.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../services/daily_mix_service.dart';
import '../../services/card_cover_store.dart';
import '../../services/music_api.dart';
import 'artist_detail_page.dart';
import '../navigation/content_route.dart';

/// 今日推荐：每天 30 首，当天不变。
///
/// 与「推荐歌单目录」是两件事：这里是一条可以直接开播的歌单，
/// 不是让用户再点一次的歌单墙（首页「每日推荐」卡就落到这里）。
class DailyMixPage extends StatefulWidget {
  const DailyMixPage({
    super.key,
    required this.api,
    required this.auth,
    required this.player,
    this.embedded = false,
    this.titleInTopBar = false,
    this.autoplay = false,
  });

  final MusicApi api;
  final AuthController auth;
  final PlayerController player;

  /// 挂在主框架里时为 true，背景与迷你播放条由外壳提供。
  final bool embedded;

  /// 作为内层路由打开时为 true：标题由外壳顶栏承担（「← 今日推荐」）。
  final bool titleInTopBar;

  /// 首页卡片点进来时直接开播第一首（卡片上写着「点一下直接开播」）。
  final bool autoplay;

  @override
  State<DailyMixPage> createState() => _DailyMixPageState();
}

class _DailyMixPageState extends State<DailyMixPage> {
  Future<List<Song>>? _future;
  bool _autoplayed = false;

  /// 首屏大封面：与首页「每日推荐」卡**同一张图**（首页当天已锁定在 prefs 里）。
  ///
  /// 不自己再算一遍的理由见 [CardCoverStore]：首面的牌堆来自每次启动现拉的
  /// 推荐歌单池，顺序会变，重算必然和首页对不上。
  String? _heroCover;

  @override
  void initState() {
    super.initState();
    _reload();
    _loadHeroCover();
  }

  Future<void> _loadHeroCover() async {
    final url = await CardCoverStore.read(CardCoverStore.slotDaily);
    if (!mounted || url == null || url == _heroCover) return;
    setState(() => _heroCover = url);
  }

  void _reload({bool force = false}) {
    setState(() {
      _future = DailyMixService.load(force: force).then((songs) {
        if (widget.autoplay && !_autoplayed && songs.isNotEmpty) {
          _autoplayed = true;
          // 整批 30 首一次性压进队列（source），随机播只在这 30 首里转，
          // 不会串到「最近播放」的历史里去。
          widget.player.playSong(songs.first, queue: songs);
        }
        return songs;
      });
    });
  }

  void _playAt(List<Song> songs, int index) {
    widget.player.playSong(songs[index], queue: songs);
  }

  void _playAll(List<Song> songs) {
    if (songs.isEmpty) return;
    widget.player.playSong(songs.first, queue: songs);
    Toast.success('今日推荐：${songs.length} 首');
  }

  /// 随机播放：只在这一批 30 首里打乱，不串到最近播放的历史队列。
  void _playShuffle(List<Song> songs) {
    if (songs.isEmpty) return;
    final shuffled = List<Song>.of(songs)..shuffle();
    widget.player.playSong(shuffled.first, queue: shuffled);
    Toast.success('随机播放：${songs.length} 首');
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
      contentRoute<void>(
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

  void _showMore(Song song, {Offset? at}) {
    showSongRowMenu(
      context: context,
      song: song,
      player: widget.player,
      auth: widget.auth,
      globalPosition: at,
      onViewArtist: () => _openArtist(song),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Song>>(
      future: _future,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final songs = snapshot.data ?? const <Song>[];
        final today = DateTime.now();
        final subtitle =
            '${today.month} 月 ${today.day} 日这一批 · 明天 6:00 换新 · 近 '
            '${DailyMixService.recentDays} 天不重复';

        return LayoutBuilder(
          builder: (context, constraints) {
            // 集合页 B 版式：够宽就左栏固定 + 右栏独立滚动，不够宽退回单列。
            final asideWidth = CollectionSplit.asideWidthFor(
              constraints.maxWidth,
            );
            final split = asideWidth != null;

            return GlassPageScaffold(
              embedded: widget.embedded,
              asideWidth: asideWidth,
              aside: split
                  ? GlassPageAside(
                      title: '今日推荐',
                      // 首选与首页大卡同一张图；首页还没锁图时退化成前 4 首拼贴，
                      // 连 4 张都没有才落到标题首字色块。
                      covers: _heroCover != null
                          ? <String?>[_heroCover]
                          : songs
                                .take(4)
                                .map((song) => song.coverUrl)
                                .toList(growable: false),
                      coverLoading: loading,
                      eyebrow: '每天一批 · 按日期换新',
                      meta: loading
                          ? null
                          : '${songs.length} 首 · 近 ${DailyMixService.recentDays} 天不重复',
                      onPrimary: songs.isEmpty ? null : () => _playAll(songs),
                      onSecondary: songs.isEmpty
                          ? null
                          : () => _playShuffle(songs),
                      onTertiary: loading ? null : () => _reload(force: true),
                      tertiaryLabel: '换一批',
                    )
                  : null,
              miniPlayer: widget.embedded
                  ? null
                  : MiniPlayer(player: widget.player, auth: widget.auth),
              slivers: [
                SliverToBoxAdapter(
                  child: GlassPageHeader(
                    title: '今日推荐',
                    // 分栏时标题与说明都在左栏，右栏只留一行副标题 + 操作。
                    showTitle: !split && !widget.titleInTopBar,
                    showBack: widget.titleInTopBar ? false : null,
                    subtitle: subtitle,
                    count: loading ? null : songs.length,
                    actions: [
                      // 分栏时这两个动作都在左栏了，右栏列头只留副标题与数量。
                      if (!split) ...[
                        IconButton(
                          tooltip: '换一批',
                          iconSize: 20,
                          onPressed: loading ? null : () => _reload(force: true),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                        const SizedBox(width: 4),
                        FilledButton.icon(
                          onPressed: songs.isEmpty
                              ? null
                              : () => _playAll(songs),
                          icon: const Icon(Icons.play_arrow_rounded, size: 18),
                          label: const Text('播放全部'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 34),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                          ),
                        ),
                      ],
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
                  title: '今日推荐没生成出来',
                  message: '${snapshot.error}',
                  actionLabel: '重试',
                  onAction: () => _reload(force: true),
                ),
              )
            else if (songs.isEmpty)
              SliverToBoxAdapter(
                child: GlassEmptyState(
                  icon: Icons.auto_awesome_rounded,
                  title: '今天的推荐还没凑够',
                  message:
                      '今日推荐是从你导入的音源榜单里抽的。先去音源管理确认插件可用，'
                      '或者多导入几家，能抽的歌就多了。',
                  actionLabel: '换一批',
                  onAction: () => _reload(force: true),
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
                        onTap: () => _playAt(songs, index),
                        onMoreAt: (position) => _showMore(song, at: position),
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
      },
    );
  }
}
