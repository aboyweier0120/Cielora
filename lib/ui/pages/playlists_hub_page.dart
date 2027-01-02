import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../services/local_library_service.dart';
import '../../services/music_api.dart';
import '../design_tokens.dart';
import '../widgets/liquid_glass_ui.dart';
import '../navigation/content_route.dart';
import '../widgets/artwork.dart';
import '../widgets/favorite_button.dart';
import '../widgets/glass_page.dart';
import '../widgets/retryable_network_image.dart';
import '../widgets/song_action_sheets.dart';
import '../widgets/song_actions.dart';
import '../widgets/sync_actions.dart';
import '../widgets/toast.dart';
import 'local_playlist_page.dart';
import 'login_page.dart';
import '../widgets/glass_sheet.dart';

/// 「我的」页：账号卡 + 「收藏 / 歌单 / 本地音乐」三段。
///
/// 收藏与歌单都只读本地存储（[LocalLibraryService]），云端「我喜欢」只做
/// 只读合并；「已下载」并进本地音乐这一段做二级切换，不再单独占一个入口。
class PlaylistsHubPage extends StatefulWidget {
  const PlaylistsHubPage({
    super.key,
    required this.api,
    required this.auth,
    required this.player,
    required this.downloads,
    required this.local,
    required this.cache,
    this.initialTab = 0,
  });

  final MusicApi api;
  final AuthController auth;
  final PlayerController player;
  final Widget downloads;
  final Widget local;

  /// 播放缓存那一段（[DownloadedSongsPage] 固定在缓存段的实例）。
  final Widget cache;
  final int initialTab;

  @override
  State<PlaylistsHubPage> createState() => _PlaylistsHubPageState();
}

class _PlaylistsHubPageState extends State<PlaylistsHubPage> {
  static const _labels = ['收藏', '歌单', '本地'];

  late int _tab = widget.initialTab.clamp(0, _labels.length - 1);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
          child: _AccountCard(
            auth: widget.auth,
            onLogin: () =>
                LoginPage.open(context, auth: widget.auth, api: widget.api),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 18, 8),
          child: GlassChipBar(
            labels: _labels,
            selectedIndex: _tab,
            leadingIcon: Icons.folder_special_rounded,
            onSelected: (index) => setState(() => _tab = index),
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _tab,
            children: [
              _LikedSongsTab(auth: widget.auth, player: widget.player),
              _PlaylistsTab(player: widget.player, auth: widget.auth),
              _LocalMusicTab(
                downloads: widget.downloads,
                local: widget.local,
                cache: widget.cache,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- 收藏

class _LikedSongsTab extends StatelessWidget {
  const _LikedSongsTab({required this.auth, required this.player});

  final AuthController auth;
  final PlayerController player;

  void _playAt(List<Song> songs, int index) {
    if (songs.isEmpty) return;
    player.playSong(songs[index], queue: List<Song>.of(songs));
  }

  void _shuffleAll(List<Song> songs) {
    if (songs.isEmpty) return;
    final queue = [...songs]..shuffle();
    player.playSong(queue.first, queue: queue);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: LocalLibraryService.instance,
      builder: (context, _) {
        final songs = LocalLibraryService.instance.likedSongs;
        if (songs.isEmpty) {
          return const Center(
            child: GlassEmptyState(
              icon: Icons.favorite_border_rounded,
              title: '还没有收藏',
              message: '列表或播放页点一下红心，就收到这里；不登录也能收藏。',
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 16, 6),
              child: Row(
                children: [
                  Text(
                    '${songs.length} 首',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: () => _playAt(songs, 0),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('播放全部'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => _shuffleAll(songs),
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
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.only(bottom: 24),
                itemCount: songs.length,
                itemBuilder: (context, index) {
                  final song = songs[index];
                  return ListenableBuilder(
                    listenable: player.playbackTrackNotifier,
                    builder: (context, _) {
                      final active = player.currentSong?.hash == song.hash;
                      return GlassSongRow(
                        song: song,
                        index: index + 1,
                        active: active,
                        playing: active && player.isPlaying,
                        onTap: () => _playAt(songs, index),
                        onMoreAt: (position) => showSongRowMenu(
                          context: context,
                          song: song,
                          player: player,
                          auth: auth,
                          globalPosition: position,
                        ),
                        favoriteButton: FavoriteIconButton(
                          song: song,
                          auth: auth,
                          size: 34,
                          iconSize: 18,
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------- 歌单

class _PlaylistsTab extends StatefulWidget {
  const _PlaylistsTab({required this.player, required this.auth});

  final PlayerController player;
  final AuthController auth;

  @override
  State<_PlaylistsTab> createState() => _PlaylistsTabState();
}

class _PlaylistsTabState extends State<_PlaylistsTab> {
  /// 新建歌单走页内联输入行：不弹带输入框的对话框（那类对话框在这台
  /// Windows 上按钮收不到点击，实测复现过）。重命名同理。
  bool _creating = false;
  final TextEditingController _nameController = TextEditingController();

  String? _renamingId;
  final TextEditingController _renameController = TextEditingController();

  /// 删除确认也走页内联确认行，不用 AlertDialog：这类弹窗的按钮在这台
  /// Windows 上实测点不动（遮罩能关，框内按钮没反应），换成页面里的大
  /// 按钮就没这个问题，而且和新建/重命名是同一套形态。
  String? _deletingId;

  @override
  void dispose() {
    _nameController.dispose();
    _renameController.dispose();
    super.dispose();
  }

  void _startCreate() {
    setState(() {
      _creating = true;
      _deletingId = null;
      _nameController.clear();
    });
  }

  void _cancelCreate() {
    setState(() => _creating = false);
  }

  Future<void> _submitCreate() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      Toast.info('先给歌单起个名字');
      return;
    }
    await LocalLibraryService.instance.createPlaylist(name);
    if (!mounted) return;
    setState(() => _creating = false);
    Toast.info('已新建歌单「$name」');
  }

  // -------------------------------------------------------------- 歌单卡操作

  /// 歌单卡的四件事：播放全部、加入播放队列（追加）、重命名、删除。
  ///
  /// 桌面右键贴着鼠标弹（和歌曲行同一套浮动菜单），窄屏没有右键就走长按 +
  /// 底部弹层，两条路进的是同一份清单。
  Future<void> _showPlaylistMenu(
    LocalPlaylist playlist, {
    Offset? globalPosition,
  }) async {
    final actions = <SongSheetAction>[
      SongSheetAction(
        icon: Icons.play_arrow_rounded,
        title: '播放全部',
        onTap: () => _playPlaylist(playlist),
      ),
      SongSheetAction(
        icon: Icons.playlist_add_rounded,
        title: '加入播放队列',
        onTap: () => _appendPlaylistToQueue(playlist),
      ),
      SongSheetAction(
        icon: Icons.drive_file_rename_outline_rounded,
        title: '重命名',
        onTap: () => _startRename(playlist),
      ),
      SongSheetAction(
        icon: Icons.delete_outline_rounded,
        title: '删除歌单',
        danger: true,
        onTap: () => _startDelete(playlist),
      ),
    ];

    if (globalPosition != null && songMenuPrefersDesktop(context)) {
      await showDesktopActionsMenu(
        context: context,
        globalPosition: globalPosition,
        title: playlist.name,
        subtitle: '${playlist.songCount} 首 · 本地歌单',
        actions: actions,
      );
      return;
    }
    await _showPlaylistSheet(playlist, actions);
  }

  Future<void> _showPlaylistSheet(
    LocalPlaylist playlist,
    List<SongSheetAction> actions,
  ) async {
    final picked = await showGlassSheet<SongSheetAction>(
      context: context,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      playlist.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(sheetContext).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      '${playlist.songCount} 首 · 本地歌单',
                      style: Theme.of(sheetContext).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              for (final action in actions)
                ListTile(
                  leading: Icon(
                    action.icon,
                    color: action.danger ? scheme.error : null,
                  ),
                  title: Text(
                    action.title,
                    style: TextStyle(
                      color: action.danger ? scheme.error : null,
                    ),
                  ),
                  onTap: () => Navigator.of(sheetContext).pop(action),
                ),
              const SizedBox(height: 12),
            ],
          ),
        );
      },
    );
    if (picked != null && mounted) {
      await picked.onTap();
    }
  }

  void _playPlaylist(LocalPlaylist playlist) {
    final songs = playlist.songs;
    if (songs.isEmpty) {
      Toast.info('「${playlist.name}」里还没有歌');
      return;
    }
    widget.player.playSong(songs.first, queue: songs);
  }

  /// 「加入播放队列」= 追加到现有队列尾部，不替换正在放的东西。
  Future<void> _appendPlaylistToQueue(LocalPlaylist playlist) async {
    final songs = playlist.songs;
    if (songs.isEmpty) {
      Toast.info('「${playlist.name}」里还没有歌');
      return;
    }
    var added = 0;
    for (final song in songs) {
      if (await widget.player.addToQueue(song)) added++;
    }
    if (!mounted) return;
    if (added == 0) {
      Toast.info('这些歌都已经在播放队列里了');
    } else {
      Toast.success('已追加 $added 首到播放队列');
    }
  }

  void _startRename(LocalPlaylist playlist) {
    setState(() {
      _creating = false;
      _deletingId = null;
      _renamingId = playlist.id;
      _renameController
        ..text = playlist.name
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: playlist.name.length,
        );
    });
  }

  void _cancelRename() {
    setState(() => _renamingId = null);
  }

  Future<void> _submitRename() async {
    final id = _renamingId;
    if (id == null) return;
    final name = _renameController.text.trim();
    if (name.isEmpty) {
      Toast.info('名字不能为空');
      return;
    }
    await LocalLibraryService.instance.renamePlaylist(id, name);
    if (!mounted) return;
    setState(() => _renamingId = null);
    Toast.success('已重命名为「$name」');
  }

  /// 删除只影响这个歌单，本地音频文件不动——所以是一个页内联的确认行。
  void _startDelete(LocalPlaylist playlist) {
    setState(() {
      _creating = false;
      _renamingId = null;
      _deletingId = playlist.id;
    });
  }

  void _cancelDelete() {
    setState(() => _deletingId = null);
  }

  Future<void> _performDelete(LocalPlaylist playlist) async {
    await LocalLibraryService.instance.deletePlaylist(playlist.id);
    if (!mounted) return;
    setState(() => _deletingId = null);
    Toast.success('已删除「${playlist.name}」');
  }

  LocalPlaylist? _playlistById(List<LocalPlaylist> list, String id) {
    for (final playlist in list) {
      if (playlist.id == id) return playlist;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: LocalLibraryService.instance,
      builder: (context, _) {
        final playlists = LocalLibraryService.instance.playlists;
        final deleting = _deletingId == null
            ? null
            : _playlistById(playlists, _deletingId!);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 16, 6),
              child: Row(
                children: [
                  Text(
                    '${playlists.length} 个本地歌单',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _creating ? _cancelCreate : _startCreate,
                    icon: Icon(
                      _creating ? Icons.close_rounded : Icons.add_rounded,
                      size: 18,
                    ),
                    label: Text(_creating ? '取消' : '新建歌单'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                  ),
                ],
              ),
            ),
            if (_creating)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _nameController,
                        autofocus: true,
                        decoration: const InputDecoration(
                          hintText: '给歌单起个名字',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _submitCreate(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _submitCreate,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 38),
                      ),
                      child: const Text('创建'),
                    ),
                  ],
                ),
              ),
            if (_renamingId != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _renameController,
                        autofocus: true,
                        decoration: const InputDecoration(
                          hintText: '新的歌单名',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _submitRename(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _submitRename,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 38),
                      ),
                      child: const Text('保存'),
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      onPressed: _cancelRename,
                      child: const Text('取消'),
                    ),
                  ],
                ),
              ),
            if (deleting != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: scheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '删除「${deleting.name}」？里面 ${deleting.songCount} 首只是移出歌单，本地文件不会删除。',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () => _performDelete(deleting),
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.error,
                        foregroundColor: scheme.onError,
                        minimumSize: const Size(0, 38),
                      ),
                      child: const Text('删除'),
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      onPressed: _cancelDelete,
                      child: const Text('取消'),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: playlists.isEmpty
                  ? const Center(
                      child: GlassEmptyState(
                        icon: Icons.queue_music_rounded,
                        title: '还没有本地歌单',
                        message: '新建一个，或在榜单页的「收藏」里整张存进来。',
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 200,
                            mainAxisExtent: 272,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                          ),
                      itemCount: playlists.length,
                      itemBuilder: (context, index) {
                        final playlist = playlists[index];
                        return _PlaylistTile(
                          playlist: playlist,
                          onTap: () => Navigator.of(context).push(
                            contentRoute(
                              title: playlist.name,
                              builder: (_) => LocalPlaylistPage(
                                playlistId: playlist.id,
                                player: widget.player,
                                auth: widget.auth,
                                embedded: true,
                                titleInTopBar: true,
                              ),
                            ),
                          ),
                          onSecondaryTapDown: (details) => _showPlaylistMenu(
                            playlist,
                            globalPosition: details.globalPosition,
                          ),
                          onLongPress: () => _showPlaylistMenu(playlist),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _PlaylistTile extends StatelessWidget {
  const _PlaylistTile({
    required this.playlist,
    required this.onTap,
    this.onSecondaryTapDown,
    this.onLongPress,
  });

  final LocalPlaylist playlist;
  final VoidCallback onTap;

  /// 右键（桌面）：弹同一份歌单菜单，位置跟指针。
  final void Function(TapDownDetails details)? onSecondaryTapDown;

  /// 长按（没有右键的触屏）：弹底部弹层。
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return HoverLift(
      child: Material(
        color: scheme.onSurface.withValues(alpha: .045),
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          onSecondaryTapDown: onSecondaryTapDown,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: _PlaylistCover(playlist: playlist),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  playlist.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  '${playlist.songCount} 首 · 本地',
                  maxLines: 1,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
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

/// 歌单卡封面：从歌单里的曲目抽封面拼成图案，卡外框尺寸不变。
///
/// 以前只取第一首的 [LocalPlaylist.coverUrl]，本地歌单（本地音频常无内嵌封面）
/// 一多半直接是个空白灰块。现在按顺序收集去重后的前 4 张：
/// 4 张拼 2×2、2~3 张上下/田字、1 张贴满；一张都取不到时用歌单名首字压一层
/// 中性玻璃渐变兜底，至少能认出是哪个歌单。
class _PlaylistCover extends StatelessWidget {
  const _PlaylistCover({required this.playlist});

  final LocalPlaylist playlist;

  static const int _maxCovers = 4;

  /// 拼贴格之间的细缝（1 逻辑像素）：太小看不出分界，太大会像散开的图。
  static const double _gap = 1;

  /// 往歌单里最多看多少首去找封面：混源歌单常出现「前几首没图、后面有图」，
  /// 只看前四首会白白退回文字兜底。
  static const int _scanLimit = 40;

  List<String> get _covers {
    final urls = <String>[];
    for (final song in playlist.songs.take(_scanLimit)) {
      final url = song.coverUrl?.trim() ?? '';
      if (url.isEmpty || urls.contains(url)) continue;
      urls.add(url);
      if (urls.length == _maxCovers) break;
    }
    return urls;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final covers = _covers;
    if (covers.isEmpty) return _PlaylistInitialCover(name: playlist.name);

    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.maxWidth;
        if (covers.length == 1) {
          return Artwork(url: covers.first, size: side, borderRadius: 0);
        }
        Widget cell(String url, double width, double height) => SizedBox(
          width: width,
          height: height,
          child: Artwork(url: url, size: width, borderRadius: 0),
        );

        if (covers.length == 2) {
          final half = (side - _gap) / 2;
          return ColoredBox(
            color: scheme.surface,
            child: Column(
              children: [
                cell(covers[0], side, half),
                const SizedBox(height: _gap),
                cell(covers[1], side, half),
              ],
            ),
          );
        }
        // 3 张时第 4 格重复第一张，凑满田字；比留一格空更好看。
        final tiles = [
          covers[0],
          covers[1],
          covers[2],
          covers.length > 3 ? covers[3] : covers[0],
        ];
        final cellSide = (side - _gap) / 2;
        return ColoredBox(
          color: scheme.surface,
          child: Column(
            children: [
              Row(
                children: [
                  cell(tiles[0], cellSide, cellSide),
                  const SizedBox(width: _gap),
                  cell(tiles[1], cellSide, cellSide),
                ],
              ),
              const SizedBox(height: _gap),
              Row(
                children: [
                  cell(tiles[2], cellSide, cellSide),
                  const SizedBox(width: _gap),
                  cell(tiles[3], cellSide, cellSide),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 一张封面都没有时的兜底：歌单名首字 + 中性玻璃渐变。
class _PlaylistInitialCover extends StatelessWidget {
  const _PlaylistInitialCover({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final trimmed = name.trim();
    final initial = trimmed.isEmpty ? '歌' : trimmed.characters.first;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.onSurface.withValues(alpha: isDark ? .16 : .09),
            scheme.surfaceContainerHigh,
            scheme.onSurface.withValues(alpha: isDark ? .05 : .03),
          ],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final side = constraints.maxWidth;
          return Stack(
            children: [
              // 一条斜向高光带，让纯色底不至于像没加载出来的占位块。
              Positioned(
                left: -side * .35,
                top: -side * .1,
                width: side * .8,
                height: side * 1.2,
                child: Transform.rotate(
                  angle: -.55,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.white.withValues(alpha: isDark ? .05 : .38),
                          Colors.white.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: side * .1,
                bottom: side * .08,
                child: Icon(
                  Icons.queue_music_rounded,
                  size: side * .17,
                  color: scheme.onSurface.withValues(alpha: isDark ? .22 : .16),
                ),
              ),
              Center(
                child: Text(
                  initial,
                  style: TextStyle(
                    fontSize: side * .44,
                    fontWeight: FontWeight.w700,
                    height: 1,
                    color: scheme.onSurface.withValues(
                      alpha: isDark ? .48 : .34,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------- 本地音乐

class _LocalMusicTab extends StatefulWidget {
  const _LocalMusicTab({
    required this.downloads,
    required this.local,
    required this.cache,
  });

  final Widget downloads;
  final Widget local;
  final Widget cache;

  @override
  State<_LocalMusicTab> createState() => _LocalMusicTabState();
}

class _LocalMusicTabState extends State<_LocalMusicTab> {
  // 下载不再占左栏一级位：本地音乐 / 已下载 / 播放缓存 都在这一段里平铺一段切换，
  // 不再往下叠第二层页签。
  static const _labels = ['本地音乐', '已下载', '播放缓存'];
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
          child: GlassChipBar(
            labels: _labels,
            selectedIndex: _index,
            onSelected: (index) => setState(() => _index = index),
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _index,
            children: [widget.local, widget.downloads, widget.cache],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- 账号卡

/// 账号卡（线框 图3）：左边头像与昵称，右边「登录网易云」实心按钮 +
/// 「QQ 音乐 · 即将支持」虚线占位 + 「同步到云端」。
class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.auth, required this.onLogin});

  final AuthController auth;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final loggedIn = auth.isLoggedIn;
    final nickname = auth.session?.nickname;
    final avatarUrl = auth.session?.avatarUrl;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: .045),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: scheme.onSurface.withValues(alpha: .06)),
      ),
      child: Row(
        children: [
          ClipOval(
            child: SizedBox.square(
              dimension: 44,
              child: avatarUrl == null || avatarUrl.isEmpty
                  ? Container(
                      color: scheme.onSurface.withValues(alpha: .08),
                      child: Icon(
                        Icons.person_rounded,
                        size: 24,
                        color: scheme.onSurfaceVariant,
                      ),
                    )
                  : RetryableNetworkImage(
                      url: avatarUrl,
                      placeholderBuilder: (_) => Container(
                        color: scheme.onSurface.withValues(alpha: .08),
                        child: Icon(
                          Icons.person_rounded,
                          size: 24,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  loggedIn ? (nickname ?? '网易云用户') : '未登录',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  loggedIn ? '已登录网易云 · 收藏只存在本机' : '未登录也能收藏，收藏会在本机保存',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (!loggedIn) ...[
            FilledButton(
              onPressed: onLogin,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('登录网易云'),
            ),
            const SizedBox(width: 8),
          ],
          _QQPlaceholder(),
          const SizedBox(width: 8),
          _SyncButton(loggedIn: loggedIn),
        ],
      ),
    );
  }
}

class _QQPlaceholder extends StatelessWidget {
  const _QQPlaceholder();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'QQ 音乐登录还没做：后续版本再接「我喜欢」、歌单与用户信息',
      child: OutlinedButton(
        onPressed: () => Toast.show('QQ 音乐登录即将支持'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          textStyle: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        child: Text(
          'QQ 音乐 · 即将支持',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

/// 「同步到我的设备」：跨设备同步本地收藏与歌单（v1 走 WebDAV）。
///
/// 口径（2026-12-30 拍板，审计早前"删掉这个按钮/改名从网易云导入"两说**作废**）：
/// - 搬的是**本机的收藏与本地歌单**，跟网易云/QQ 账号无关，所以未登录也能点；
/// - 只要没配置过同步，点它就跳设置「同步」，不弹"请先登录"；
/// - 真正执行在 [runSyncFlow]：读远端 → 合并 → 有删除先预览 → 应用 → 出计数报告。
class _SyncButton extends StatelessWidget {
  const _SyncButton({required this.loggedIn});

  /// 保留这个参数只为让账号卡布局和"未登录"文案对齐；同步本身不依赖登录。
  final bool loggedIn;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '在你的设备间同步收藏与歌单',
      child: OutlinedButton.icon(
        onPressed: () => runSyncFlow(context),
        icon: const Icon(Icons.sync_rounded, size: 16),
        label: const Text('同步到我的设备'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
          textStyle: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
