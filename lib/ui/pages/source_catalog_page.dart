import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../sources/source_collection.dart';
import '../../sources/source_runtime.dart';
import '../design_tokens.dart';
import '../widgets/glass_page.dart';
import '../widgets/mini_player.dart';
import 'collection_detail_page.dart';

/// 插件内容浏览页：把当前音源插件提供的「榜单」和「推荐歌单」摆出来。
///
/// 这一页完全是空壳逻辑——不内置任何榜单地址，标题、封面、曲目全部来自
/// 用户自己导入的插件；插件不支持某块能力时，对应的入口就不会出现。
class SourceCatalogPage extends StatefulWidget {
  const SourceCatalogPage({
    super.key,
    required this.player,
    required this.auth,
    this.embedded = false,
    this.title = '发现',
    this.initialTab = 0,
  });

  final PlayerController player;

  /// 迷你播放条需要它；嵌入主框架时由外层提供播放条。
  final AuthController auth;

  final bool embedded;
  final String title;

  /// 初始分页：0 = 榜单，1 = 推荐歌单。
  final int initialTab;

  @override
  State<SourceCatalogPage> createState() => _SourceCatalogPageState();
}

class _SourceCatalogPageState extends State<SourceCatalogPage> {
  /// 0 = 榜单，1 = 推荐歌单
  int _tab = 0;
  bool _loading = true;
  String? _error;

  List<SourceCollection> _topItems = const [];
  SourceCollection? _selectedTop;

  List<SourceCollection> _tags = const [];
  SourceCollection? _selectedTag;
  List<SourceCollection> _sheets = const [];
  SourceCollection? _selectedSheet;

  List<Song> _songs = const [];
  bool _songsLoading = false;
  String? _songsError;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab == 1 ? 1 : 0;
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final topGroups = await SourceRuntime.topLists();
      final tagGroups = await SourceRuntime.recommendSheetTags();

      _topItems = topGroups.expand((group) => group.items).toList();
      // 插件常把「每日推荐/流行/华语」同时放进置顶和推荐组，这里按 id 去重一次，
      // 否则 chips 会出现两遍同名分类。
      final seen = <String>{};
      _tags = [
        for (final tag in tagGroups.expand((group) => group.items))
          if (seen.add('${tag.sourceId}|${tag.id}|${tag.title}')) tag,
      ];

      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _topItems.isEmpty && _tags.isEmpty
            ? '当前音源没有提供榜单或推荐'
            : null;
      });

      if (_topItems.isNotEmpty) {
        // 初次加载时不要抢走用户指定的分页（从首页「每日推荐」进来应停在推荐歌单）
        await _selectTop(_topItems.first, switchTab: false);
      }
      if (_tab == 1 && _tags.isNotEmpty) {
        await _selectTag(_tags.first);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _selectTop(SourceCollection item, {bool switchTab = true}) async {
    setState(() {
      _selectedTop = item;
      _songsLoading = true;
      _songsError = null;
      _songs = const [];
      if (switchTab) _tab = 0;
    });
    try {
      final songs = await SourceRuntime.collectionSongs(item);
      if (!mounted || _selectedTop?.id != item.id) return;
      setState(() {
        _songs = songs;
        _songsLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _songsLoading = false;
        _songsError = '$error';
      });
    }
  }

  Future<void> _selectTag(SourceCollection tag) async {
    setState(() {
      _selectedTag = tag;
      _selectedSheet = null;
      _sheets = const [];
      _songs = const [];
    });
    final sheets = await SourceRuntime.recommendSheets(tag);
    if (!mounted || _selectedTag?.id != tag.id) return;
    setState(() => _sheets = sheets);
  }

  Future<void> _selectSheet(SourceCollection sheet) async {
    setState(() {
      _selectedSheet = sheet;
      _songsLoading = true;
      _songsError = null;
      _songs = const [];
    });
    try {
      final songs = await SourceRuntime.collectionSongs(sheet);
      if (!mounted || _selectedSheet?.id != sheet.id) return;
      setState(() {
        _songs = songs;
        _songsLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _songsLoading = false;
        _songsError = '$error';
      });
    }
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
    // 会员曲目插件取不到地址，混在队列里会在切歌时反复失败，直接跳过。
    final playable = _songs.where((s) => !s.needsVip).toList(growable: false);
    if (playable.isEmpty) {
      _toast('这个列表里都是会员曲目，插件无法取到播放地址');
      return;
    }
    await widget.player.playSong(playable.first, queue: playable);
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  @override
  Widget build(BuildContext context) {
    return GlassPageScaffold(
      embedded: widget.embedded,
      miniPlayer: widget.embedded
          ? null
          : MiniPlayer(player: widget.player, auth: widget.auth),
      slivers: [
        SliverToBoxAdapter(child: _header()),
        if (_loading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_error != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: GlassEmptyState(
              icon: Icons.extension_outlined,
              title: '这里还没有内容',
              message: _error!,
              actionLabel: '重新加载',
              onAction: _loadCatalog,
            ),
          )
        else ...[
          SliverToBoxAdapter(child: _tabBar()),
          SliverToBoxAdapter(child: _chipSection()),
          ..._contentSlivers(),
        ],
      ],
    );
  }

  Widget _header() {
    return GlassPageHeader(
      title: widget.title,
      subtitle: '内容全部来自你导入的音源插件',
      showBack: widget.embedded ? false : null,
      actions: [
        IconButton(
          tooltip: '刷新',
          onPressed: _loading ? null : _loadCatalog,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    );
  }

  Widget _tabBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
      child: Row(
        children: [
          _tabButton('榜单', 0, _topItems.isNotEmpty),
          const SizedBox(width: 8),
          _tabButton('推荐歌单', 1, _tags.isNotEmpty),
        ],
      ),
    );
  }

  Widget _tabButton(String label, int index, bool enabled) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _tab == index;
    return Opacity(
      opacity: enabled ? 1 : .45,
      child: Material(
        color: selected
            ? scheme.onSurface
            : scheme.onSurface.withValues(alpha: .05),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          onTap: enabled ? () => setState(() => _tab = index) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: selected ? scheme.surface : scheme.onSurface,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _chipSection() {
    if (_tab == 0) {
      if (_topItems.isEmpty) return const SizedBox.shrink();
      final index = _topItems.indexWhere((e) => e.id == _selectedTop?.id);
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: GlassChipBar(
          labels: [for (final item in _topItems) item.title],
          selectedIndex: index < 0 ? 0 : index,
          onSelected: (i) => _selectTop(_topItems[i]),
        ),
      );
    }

    if (_tags.isEmpty) return const SizedBox.shrink();
    final index = _tags.indexWhere((e) => e.id == _selectedTag?.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: GlassChipBar(
        labels: [for (final tag in _tags) tag.title],
        selectedIndex: index,
        onSelected: (i) => _selectTag(_tags[i]),
      ),
    );
  }

  List<Widget> _contentSlivers() {
    if (_tab == 0) {
      return [
        SliverToBoxAdapter(child: _songsHeader(_selectedTop?.title ?? '榜单')),
        ..._songSlivers(),
      ];
    }

    return [
      if (_selectedSheet == null) ...[
        if (_selectedTag == null)
          const SliverToBoxAdapter(child: _Hint('先选一个推荐分类'))
        else if (_sheets.isEmpty)
          const SliverToBoxAdapter(child: _Hint('这个分类下暂时没有歌单'))
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 240,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.15,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => _sheetCard(_sheets[index]),
                childCount: _sheets.length,
              ),
            ),
          ),
      ] else ...[
        SliverToBoxAdapter(
          child: Row(
            children: [
              IconButton(
                tooltip: '返回歌单列表',
                onPressed: () => setState(() {
                  _selectedSheet = null;
                  _songs = const [];
                }),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              Expanded(child: _songsHeader(_selectedSheet!.title)),
            ],
          ),
        ),
        ..._songSlivers(),
      ],
    ];
  }

  Widget _songsHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 14, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          if (_songs.isNotEmpty)
            FilledButton.icon(
              onPressed: _playAll,
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: Text('播放全部 ${_songs.where((s) => !s.needsVip).length}'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _songSlivers() {
    if (_songsLoading) {
      return const [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      ];
    }
    if (_songsError != null) {
      return [
        SliverToBoxAdapter(
          child: GlassEmptyState(
            icon: Icons.cloud_off_rounded,
            title: '没取到曲目',
            message: _songsError!,
            actionLabel: '重试',
            onAction: () {
              final top = _selectedTop;
              final sheet = _selectedSheet;
              if (_tab == 0 && top != null) {
                _selectTop(top);
              } else if (sheet != null) {
                _selectSheet(sheet);
              }
            },
          ),
        ),
      ];
    }
    if (_songs.isEmpty) {
      // 部分插件的推荐歌单只给标题和封面、不给曲目（汽水插件就是如此），
      // 这不是宿主取链失败，得把话说清楚，别让人一直点。
      final hint = _selectedSheet != null
          ? '这个歌单只有标题和封面，插件没有提供曲目（插件侧限制）。\n可以回榜单听歌，或直接搜索想听的歌。'
          : '这里还没有歌曲';
      return [SliverToBoxAdapter(child: _Hint(hint))];
    }

    final currentId = widget.player.currentSong?.id;
    return [
      SliverList.builder(
        itemCount: _songs.length,
        itemBuilder: (context, index) {
          final song = _songs[index];
          return GlassSongRow(
            song: song,
            index: index + 1,
            active: song.id == currentId,
            playing: widget.player.isPlaying,
            onTap: () => _playAt(index),
            onMore: () => _showSongMenu(song),
          );
        },
      ),
    ];
  }

  /// 从一首歌反查插件原始 MusicItem，拼出「歌手」「专辑」集合对象。
  ///
  /// 插件认的是它自己返回的那份对象（里面有 artistId / albumId），
  /// 宿主只负责把 raw 原样带回去。
  SourceCollection? _collectionFromSong(Song song, SourceCollectionKind kind) {
    final track = SourceRuntime.trackFor(song);
    final raw = track?.extra['mfItem'];
    if (track == null || raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final id = switch (kind) {
      SourceCollectionKind.artist => map['artistId']?.toString(),
      SourceCollectionKind.album => map['albumId']?.toString(),
      _ => null,
    };
    if (id == null || id.isEmpty) return null;
    final title = switch (kind) {
      SourceCollectionKind.artist => song.artist,
      SourceCollectionKind.album => song.albumName ?? song.title,
      _ => song.title,
    };
    return SourceCollection(
      id: id,
      title: title,
      kind: kind,
      sourceId: track.sourceId,
      coverUrl: song.coverUrl,
      raw: map,
    );
  }

  void _showSongMenu(Song song) {
    final artist = _collectionFromSong(song, SourceCollectionKind.artist);
    final album = _collectionFromSong(song, SourceCollectionKind.album);
    if (artist == null && album == null) {
      _toast('这个音源没有提供歌手/专辑信息');
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        Widget item(IconData icon, String label, SourceCollection target) {
          return ListTile(
            leading: Icon(icon),
            title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () {
              Navigator.of(sheetContext).pop();
              _openCollection(target);
            },
          );
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (artist != null)
                item(Icons.person_outline_rounded, '查看歌手：${artist.title}', artist),
              if (album != null)
                item(Icons.album_outlined, '查看专辑：${album.title}', album),
            ],
          ),
        );
      },
    );
  }

  void _openCollection(SourceCollection collection) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CollectionDetailPage(
          player: widget.player,
          auth: widget.auth,
          collection: collection,
        ),
      ),
    );
  }

  Widget _sheetCard(SourceCollection sheet) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Material(
      color: scheme.onSurface.withValues(alpha: .045),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: () => _selectSheet(sheet),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: sheet.coverUrl == null
                      ? Container(
                          color: scheme.onSurface.withValues(alpha: .06),
                          child: Icon(
                            Icons.queue_music_rounded,
                            color: scheme.onSurfaceVariant,
                          ),
                        )
                      : Image.network(
                          sheet.coverUrl!,
                          fit: BoxFit.cover,
                          width: double.infinity,
                          errorBuilder: (_, _, _) => Container(
                            color: scheme.onSurface.withValues(alpha: .06),
                            child: Icon(
                              Icons.queue_music_rounded,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                sheet.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (sheet.description != null && sheet.description!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    sheet.description!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 28, 18, 28),
      child: Center(
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            height: 1.6,
          ),
        ),
      ),
    );
  }
}
