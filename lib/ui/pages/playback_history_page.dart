import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../widgets/choice_dialog.dart';
import '../widgets/favorite_button.dart';
import '../widgets/glass_page.dart';
import '../widgets/mini_player.dart';
import '../widgets/song_actions.dart';
import '../widgets/toast.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../core/pinyin_utils.dart';
import '../../models/music_models.dart';
import '../../services/music_api.dart';
import '../../services/playback_history_service.dart';
import 'artist_detail_page.dart';
import '../navigation/content_route.dart';

/// 最近播放的排序方式（2027-01-02 定）。
///
/// 只改这一页的**显示顺序**，不动存储：底下的记录始终按播放时间倒序追加，
/// 排序是视图层的事。四种按用户点名给：时间 / 歌手 / 歌名 A–Z / 歌名 Z–A。
enum HistorySort {
  recent('按添加时间', '最近播放的排在前面'),
  artist('按歌手', '同一歌手的排在一起，再按歌名'),
  az('按歌名 A–Z', '中文按拼音，数字与英文在前'),
  za('按歌名 Z–A', '与 A–Z 相反');

  const HistorySort(this.label, this.hint);

  final String label;
  final String hint;
}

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

  /// 页面上限与存储上限同一个常量（1000），不做分页、首屏给全量。
  final _limit = PlaybackHistoryService.maxRecords;

  /// 当前排序。
  ///
  /// **刻意不记住**（2027-01-02 用户定）：这一页每次播放都会往最前面插一条，
  /// 排序是「这一次想怎么看」，不是一份持久偏好——记住反而会让人下次进来
  /// 莫名其妙地不是时间序。所以每次打开都从「按添加时间」开始。
  HistorySort _sort = HistorySort.recent;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _pickSort() async {
    final picked = await showChoiceDialog<HistorySort>(
      context: context,
      title: '排序方式',
      description: '只改变这一页的显示顺序，播放历史本身照旧按时间记录。',
      current: _sort,
      options: [
        for (final value in HistorySort.values)
          ChoiceOption(value: value, label: value.label, subtitle: value.hint),
      ],
    );
    if (!mounted || picked == null || picked == _sort) return;
    setState(() => _sort = picked);
  }

  /// 按当前排序返回一份新的列表；「按添加时间」直接原样返回（服务层已倒序）。
  List<Song> _sorted(List<Song> songs) {
    if (_sort == HistorySort.recent || songs.length < 2) return songs;
    final list = List<Song>.of(songs);
    int byTitle(Song a, Song b) => PinyinUtils.comparePinyin(a.title, b.title);
    switch (_sort) {
      case HistorySort.recent:
        return songs;
      case HistorySort.artist:
        list.sort((a, b) {
          final byArtist = PinyinUtils.comparePinyin(a.artist, b.artist);
          return byArtist != 0 ? byArtist : byTitle(a, b);
        });
      case HistorySort.az:
        list.sort(byTitle);
      case HistorySort.za:
        list.sort((a, b) => byTitle(b, a));
    }
    return list;
  }

  void _reload() {
    setState(() {
      _future = widget.player.getPlaybackHistory(limit: _limit);
    });
  }

  Future<void> _confirmClear() async {
    final confirmed = await showGlassConfirm(
      context: context,
      title: '清空播放历史',
      message: '这条记录删掉之后不可恢复，播放历史和统计都会一起归零。',
      confirmLabel: '清空',
      danger: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await widget.player.clearPlaybackHistory();
    } catch (_) {
      Toast.error('未能清空播放历史');
      return;
    }
    Toast.success('已清空播放历史');
    if (mounted) _reload();
  }

  /// 从播放历史里移除一首（右键菜单）。
  Future<void> _removeFromHistory(Song song) async {
    try {
      await widget.player.removeFromPlaybackHistory(song);
    } catch (_) {
      Toast.error('未能移除这首');
      return;
    }
    Toast.success('已从播放历史移除');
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

  void _playAll(List<Song> songs) {
    if (songs.isEmpty) return;
    widget.player.playSong(songs.first, queue: List<Song>.of(songs));
  }

  void _playShuffle(List<Song> songs) {
    if (songs.isEmpty) return;
    final shuffled = List<Song>.of(songs)..shuffle();
    widget.player.playSong(shuffled.first, queue: shuffled);
    Toast.success('随机播放：${songs.length} 首');
  }

  void _showMore(Song song, {Offset? at}) {
    showSongRowMenu(
      context: context,
      song: song,
      player: widget.player,
      auth: widget.auth,
      globalPosition: at,
      // 「查看歌手」只对真有歌手数据的歌出现（菜单里按 song.artists 判）。
      onViewArtist: () => _openArtist(song),
      // 历史页专属：一首一首删，比「清空全部」常用得多。
      onRemove: () => _removeFromHistory(song),
      removeLabel: '从播放历史移除',
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Song>>(
      future: _future,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        // 排序只影响显示：行点击、播放全部、随机播放都跟着这一份顺序走。
        final songs = _sorted(snapshot.data ?? const <Song>[]);
        final subtitle =
            '${_sort.label} · 最多 ${PlaybackHistoryService.maxRecords} 首';

        return LayoutBuilder(
          builder: (context, constraints) {
            final asideWidth = CollectionSplit.asideWidthFor(
              constraints.maxWidth,
            );
            final split = asideWidth != null;

            return GlassPageScaffold(
              embedded: widget.embedded,
              asideWidth: asideWidth,
              aside: split
                  ? GlassPageAside(
                      title: '最近播放',
                      covers: songs
                          .take(4)
                          .map((song) => song.coverUrl)
                          .toList(growable: false),
                      coverLoading: loading,
                      eyebrow: _sort.label,
                      meta: loading
                          ? null
                          : '${songs.length} 首 · 最多 ${PlaybackHistoryService.maxRecords} 首',
                      onPrimary: songs.isEmpty
                          ? null
                          : () => _playAll(songs),
                      onSecondary: songs.isEmpty
                          ? null
                          : () => _playShuffle(songs),
                      // 清空是破坏性操作：跟上面两枚同款外框，颜色走 error。
                      onTertiary: songs.isEmpty ? null : _confirmClear,
                      tertiaryLabel: '清空播放历史',
                      tertiaryIcon: Icons.delete_outline_rounded,
                      tertiaryDanger: true,
                    )
                  : null,
              miniPlayer: widget.embedded
                  ? null
                  : MiniPlayer(player: widget.player, auth: widget.auth),
              slivers: [
                SliverToBoxAdapter(
                  child: GlassPageHeader(
                    title: '最近播放',
                    // 分栏时标题归左栏（内层路由则归外壳顶栏）。
                    showTitle: !split && !widget.titleInTopBar,
                    showBack: widget.titleInTopBar ? false : null,
                    subtitle: subtitle,
                    count: loading ? null : songs.length,
                    actions: [
                      // 清空已经挪到左栏、跟随机播放同款；这里是排序——
                      // 垃圾桶换成了「排序」图标，两处重复的问题就此消掉。
                      IconButton(
                        tooltip: '排序方式',
                        onPressed: songs.isEmpty ? null : _pickSort,
                        icon: const Icon(Icons.sort_rounded, size: 20),
                      ),
                      // 不分栏（窄窗口）没有左栏，清空得留个入口。
                      if (!split)
                        IconButton(
                          tooltip: '清空播放历史',
                          onPressed: songs.isEmpty ? null : _confirmClear,
                          icon: const Icon(
                            Icons.delete_sweep_outlined,
                            size: 20,
                          ),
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
