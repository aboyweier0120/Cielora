import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../sources/source_collection.dart';
import '../../sources/source_runtime.dart';
import '../widgets/glass_page.dart';
import '../widgets/mini_player.dart';
import '../widgets/song_actions.dart';

/// 歌手页 / 专辑页 / 歌单页共用的详情页。
///
/// 只做一件事：把这个集合的曲目向插件要回来并列出。集合对象里的 [raw]
/// 原样回传给插件，宿主不猜任何平台字段——猜错就取不到歌。
class CollectionDetailPage extends StatefulWidget {
  const CollectionDetailPage({
    super.key,
    required this.player,
    required this.auth,
    required this.collection,
    this.title,
    this.heroCover,
    this.embedded = false,
    this.titleInTopBar = false,
  });

  final PlayerController player;
  final AuthController auth;
  final SourceCollection collection;

  /// 覆盖标题（默认用集合标题）。
  final String? title;

  /// 进来之前那张卡的封面。
  ///
  /// 首页热歌榜/新歌榜大卡、日推拼贴用的是宿主自己挑的图，插件给集合对象
  /// 的 coverUrl 常常是另一张（甚至是空的）——两个地方各显示一张就会让用户
  /// 觉得「点进去换了张脸」。所以从卡片进来时把那张图一起带进来，左栏优先用它。
  final String? heroCover;

  final bool embedded;

  /// 作为内层路由打开时为 true：标题由外壳顶栏显示，页内不再重复（docs §2.5 A2）。
  final bool titleInTopBar;

  @override
  State<CollectionDetailPage> createState() => _CollectionDetailPageState();
}

class _CollectionDetailPageState extends State<CollectionDetailPage> {
  bool _loading = true;
  String? _error;
  List<Song> _songs = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CollectionDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.collection.id != widget.collection.id ||
        oldWidget.collection.sourceId != widget.collection.sourceId) {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _songs = const [];
    });
    try {
      final songs = await SourceRuntime.collectionSongs(widget.collection);
      if (!mounted) return;
      setState(() {
        _songs = songs;
        _loading = false;
        if (songs.isEmpty)
          _error = '这个${widget.collection.kind.label}下暂时没有可显示的曲目';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  Future<void> _playAt(int index) async {
    if (index < 0 || index >= _songs.length) return;
    final song = _songs[index];
    if (song.needsVip) {
      _toast('「${song.title}」是会员曲目，插件取不到免费地址；换一首试试');
      return;
    }
    await widget.player.playSong(song, queue: _songs);
  }

  Future<void> _playAll() async {
    final playable = _songs.where((s) => !s.needsVip).toList(growable: false);
    if (playable.isEmpty) {
      _toast('这里都是会员曲目，插件无法取到播放地址');
      return;
    }
    await widget.player.playSong(playable.first, queue: playable);
  }

  /// 随机播放：打乱可播曲目后从第一首起播，队列就是打乱后的那份。
  Future<void> _playShuffle() async {
    final playable = _songs.where((s) => !s.needsVip).toList()..shuffle();
    if (playable.isEmpty) {
      _toast('这里都是会员曲目，插件无法取到播放地址');
      return;
    }
    await widget.player.playSong(playable.first, queue: playable);
  }

  @override
  Widget build(BuildContext context) {
    final collection = widget.collection;
    final playableCount = _songs.where((s) => !s.needsVip).length;
    final title = widget.title ?? collection.title;
    final subtitle = [
      collection.kind.label,
      if (collection.subtitle != null && collection.subtitle!.isNotEmpty)
        collection.subtitle!,
      if (!_loading && _songs.isNotEmpty) '${_songs.length} 首',
    ].join(' · ');

    return LayoutBuilder(
      builder: (context, constraints) {
        // 集合页 B 版式：歌单 / 专辑 / 歌手 / 榜单四类共用这一处。
        final asideWidth = CollectionSplit.asideWidthFor(constraints.maxWidth);
        final split = asideWidth != null;
        // 封面优先级：带进来的卡面图 > 集合自带封面 > 曲目前 4 张拼 2×2 >
        // 首字色块（CollectionCover 内部兜底）。
        final hero = widget.heroCover?.trim();
        final covers = (hero != null && hero.isNotEmpty)
            ? <String?>[hero]
            : (collection.coverUrl != null &&
                      collection.coverUrl!.trim().isNotEmpty)
                  ? <String?>[collection.coverUrl]
                  : _songs
                        .take(4)
                        .map((song) => song.coverUrl)
                        .toList(growable: false);

        return GlassPageScaffold(
          embedded: widget.embedded,
          asideWidth: asideWidth,
          aside: split
              ? GlassPageAside(
                  title: title,
                  covers: covers,
                  coverLoading: _loading,
                  eyebrow: collection.kind.label,
                  description: collection.description,
                  meta: _loading ? null : '${_songs.length} 首',
                  onPrimary: _songs.isEmpty ? null : _playAll,
                  onSecondary: _songs.isEmpty ? null : _playShuffle,
                  onTertiary: _loading ? null : _load,
                  tertiaryLabel: '刷新',
                )
              : null,
          miniPlayer: widget.embedded
              ? null
              : MiniPlayer(player: widget.player, auth: widget.auth),
          slivers: [
            SliverToBoxAdapter(
              child: GlassPageHeader(
                title: title,
                // 分栏时标题与说明都在左栏（内层路由则归外壳顶栏）。
                showTitle: !split && !widget.titleInTopBar,
                showBack: widget.embedded || widget.titleInTopBar ? false : null,
                subtitle: subtitle,
                actions: [
                  // 分栏时「刷新」在左栏第三枚按钮上，列头不再重复。
                  if (!split)
                    IconButton(
                      tooltip: '刷新',
                      onPressed: _loading ? null : _load,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                ],
              ),
            ),
        if (_loading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_error != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: GlassEmptyState(
              icon: Icons.cloud_off_rounded,
              title: '没取到曲目',
              message: _error!,
              actionLabel: '重试',
              onAction: _load,
            ),
          )
        else ...[
          if (!split)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 14, 8),
                child: Row(
                  children: [
                    Text(
                      '曲目',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    if (_songs.isNotEmpty)
                      FilledButton.icon(
                        onPressed: _playAll,
                        icon: const Icon(Icons.play_arrow_rounded, size: 18),
                        label: Text('播放全部 $playableCount'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          SliverList.builder(
            itemCount: _songs.length,
            itemBuilder: (context, index) {
              final song = _songs[index];
              return GlassSongRow(
                song: song,
                index: index + 1,
                active: song.id == widget.player.currentSong?.id,
                playing: widget.player.isPlaying,
                onTap: () => _playAt(index),
                onMoreAt: (position) => showSongRowMenu(
                  context: context,
                  song: song,
                  player: widget.player,
                  auth: widget.auth,
                  globalPosition: position,
                ),
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
          ],
        );
      },
    );
  }
}
