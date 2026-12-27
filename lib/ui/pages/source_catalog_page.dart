import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../sources/music_source.dart';
import '../../sources/source_collection.dart';
import '../../sources/source_runtime.dart';
import '../../sources/source_settings.dart';
import '../design_tokens.dart';
import '../widgets/glass_page.dart';
import '../widgets/mini_player.dart';
import 'collection_detail_page.dart';

/// 插件内容浏览页：把当前音源插件提供的「榜单」和「推荐歌单」摆出来。
///
/// 这一页完全是空壳逻辑——不内置任何榜单地址，标题、封面、曲目全部来自
/// 用户自己导入的插件；插件不支持某块能力时，对应的入口就不会出现。
///
/// 二级维度是「插件」而不是把所有插件的榜单平铺：酷我/QQ/网易/汽水都有
/// 「热歌榜」，混在一个胶囊条里用户根本分不清是哪家的。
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

  SourceBrowseMemory? _memory;
  List<MusicSource> _sources = const <MusicSource>[];
  MusicSource? _source;

  List<SourceCollection> _topItems = const <SourceCollection>[];
  SourceCollection? _selectedTop;

  List<SourceCollection> _tags = const <SourceCollection>[];
  SourceCollection? _selectedTag;
  bool _dailyAvailable = false;
  List<SourceCollection> _sheets = const <SourceCollection>[];
  SourceCollection? _selectedSheet;

  List<Song> _songs = const <Song>[];
  bool _songsLoading = false;
  String? _songsError;
  int _page = 1;
  bool _hasMore = false;
  bool _moreLoading = false;

  /// 每次切换内容源都自增，用于丢弃过期回调（切音源时旧请求还在飞）。
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab == 1 ? 1 : 0;
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _memory ??= await SourceBrowseMemory.open();
      final sources = await SourceRuntime.catalogSources();
      if (!mounted) return;
      if (sources.isEmpty) {
        setState(() {
          _loading = false;
          _sources = const <MusicSource>[];
          _error = '还没有可用的音源插件。\n到「设置 → 音源」里粘贴插件地址导入后再回来。';
        });
        return;
      }
      _sources = sources;
      final preferredId = _memory?.lastSourceId(_tab);
      _source = sources.firstWhere(
        (s) => s.id == preferredId,
        orElse: () => _defaultSource(sources),
      );
      await _loadSourceContent();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  /// 默认音源：榜单页取第一个能出榜单的插件；
  /// 每日推荐页避开听书/有声这类非音乐插件——这类插件也有「每日推荐」，
  /// 但内容是相声和儿童故事，放在音乐播放器的每日推荐里明显不对。
  MusicSource _defaultSource(List<MusicSource> sources) {
    if (_tab == 0) {
      for (final source in sources) {
        if (source.supportsTopLists) return source;
      }
      return sources.first;
    }
    for (final source in sources) {
      if (!source.supportsRecommendSheets) continue;
      if (_looksLikeAudiobookOrRadio(source.name)) continue;
      return source;
    }
    for (final source in sources) {
      if (source.supportsRecommendSheets) return source;
    }
    return sources.first;
  }

  static bool _looksLikeAudiobookOrRadio(String name) {
    const hints = <String>['听书', '有声', '评书', '相声', '小说', '电台'];
    return hints.any(name.contains);
  }

  /// 拉当前音源的榜单分组与推荐分类，然后按分页自动选中首个条目。
  Future<void> _loadSourceContent() async {
    final source = _source;
    if (source == null) return;
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _error = null;
      _topItems = const <SourceCollection>[];
      _tags = const <SourceCollection>[];
      _sheets = const <SourceCollection>[];
      _songs = const <Song>[];
      _selectedTop = null;
      _selectedTag = null;
      _selectedSheet = null;
      _dailyAvailable = false;
      _hasMore = false;
      _page = 1;
    });

    List<SourceCollectionGroup> topGroups = const <SourceCollectionGroup>[];
    List<SourceCollectionGroup> tagGroups = const <SourceCollectionGroup>[];
    // 串行取：插件的运行时同一时刻只认一个调用，而且一边失败不该拖垮另一边。
    try {
      topGroups = await SourceRuntime.topListsOf(source);
    } catch (_) {
      // 这个插件没实现榜单，或者榜单接口挂了
    }
    if (!mounted || seq != _loadSeq) return;
    try {
      tagGroups = await SourceRuntime.tagsOf(source);
    } catch (_) {
      // 推荐分类取不到不影响榜单
    }
    if (!mounted || seq != _loadSeq) return;

    final tags = tagGroups
        .expand((group) => group.items)
        .toList(growable: false);
    setState(() {
      _topItems = topGroups
          .expand((group) => group.items)
          .toList(growable: false);
      _tags = tags;
      _dailyAvailable = tags.any((tag) => tag.title.contains('每日'));
      _loading = false;
      _error = _topItems.isEmpty && _tags.isEmpty
          ? '「${source.name}」没有提供榜单或推荐歌单'
          : null;
    });

    if (_error != null) return;

    if (_tab == 0 && _topItems.isNotEmpty) {
      await _selectTop(_topItems.first, switchTab: false);
    } else if (_tab == 1) {
      final target = _preferredTag();
      if (target != null) await _selectTag(target);
    }
  }

  /// 优先选带「每日」的分类（每日推荐），没有就退回第一个分类。
  SourceCollection? _preferredTag() {
    for (final tag in _tags) {
      if (tag.title.contains('每日')) return tag;
    }
    return _tags.isEmpty ? null : _tags.first;
  }

  Future<void> _switchSource(MusicSource source) async {
    if (source.id == _source?.id) return;
    setState(() => _source = source);
    await _memory?.remember(_tab, source.id);
    await _loadSourceContent();
  }

  Future<void> _switchTab(int tab) async {
    if (_tab == tab) return;
    setState(() {
      _tab = tab;
      _songs = const <Song>[];
      _songsError = null;
      _hasMore = false;
      _page = 1;
    });
    final remembered = _memory?.lastSourceId(tab);
    MusicSource? rememberedSource;
    for (final source in _sources) {
      if (source.id == remembered) {
        rememberedSource = source;
        break;
      }
    }
    if (rememberedSource != null && rememberedSource.id != _source?.id) {
      setState(() => _source = rememberedSource);
      await _loadSourceContent();
      return;
    }
    // 同一插件下只是在两页之间切换：用已缓存的数据直接呈现，避免重新请求。
    if (tab == 0) {
      if (_topItems.isNotEmpty) await _selectTop(_topItems.first);
    } else {
      final target = _preferredTag();
      if (target != null) await _selectTag(target);
    }
  }

  Future<void> _selectTop(
    SourceCollection item, {
    bool switchTab = true,
  }) async {
    setState(() {
      _selectedTop = item;
      _selectedSheet = null;
      if (switchTab) _tab = 0;
    });
    await _loadSongs(item);
  }

  Future<void> _selectTag(SourceCollection tag) async {
    setState(() {
      _selectedTag = tag;
      _selectedSheet = null;
      _sheets = const <SourceCollection>[];
      _songs = const <Song>[];
      _songsError = null;
      _hasMore = false;
      _page = 1;
    });
    final sheets = await SourceRuntime.recommendSheets(tag);
    if (!mounted || _selectedTag?.id != tag.id) return;
    setState(() => _sheets = sheets);
  }

  Future<void> _selectSheet(SourceCollection sheet) async {
    setState(() => _selectedSheet = sheet);
    await _loadSongs(sheet);
  }

  /// 取集合第一页曲目。
  Future<void> _loadSongs(SourceCollection collection) async {
    final seq = ++_loadSeq;
    setState(() {
      _songsLoading = true;
      _songsError = null;
      _songs = const <Song>[];
      _hasMore = false;
      _page = 1;
    });
    try {
      final page = await SourceRuntime.collectionPage(collection);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _songs = SourceRuntime.songsFrom(page?.tracks ?? const []);
        _hasMore = page?.hasMore ?? false;
        _songsLoading = false;
      });
    } catch (error) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _songsLoading = false;
        _songsError = SourceRuntime.describeError(error);
      });
    }
  }

  /// 追加下一页（榜单/歌单动辄 100 首，只给第一页等于只能听前 30 首）。
  Future<void> _loadMore() async {
    final collection = _tab == 0 ? _selectedTop : _selectedSheet;
    if (collection == null || !_hasMore || _moreLoading || _songsLoading) {
      return;
    }
    final seq = _loadSeq;
    setState(() => _moreLoading = true);
    try {
      final page = await SourceRuntime.collectionPage(
        collection,
        page: _page + 1,
      );
      if (!mounted || seq != _loadSeq) return;
      final seen = _songs.map((song) => song.id).toSet();
      final more = SourceRuntime.songsFrom(
        page?.tracks ?? const [],
      ).where((song) => seen.add(song.id)).toList(growable: false);
      setState(() {
        _songs = <Song>[..._songs, ...more];
        _page += 1;
        // 插件有时 hasMore 常驻为 true，本页没新歌就当作到底，避免死循环
        _hasMore = (page?.hasMore ?? false) && more.isNotEmpty;
        _moreLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _moreLoading = false);
      _toast('加载更多失败：${SourceRuntime.describeError(error)}');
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

  /// 「播放全部」的数字必须和真正入队的数量一致：会员曲目会被跳过，
  /// 只显示总数会让用户以为「点了却少了几首」。
  String _playAllLabel() {
    final total = _songs.length;
    final playable = _songs.where((s) => !s.needsVip).length;
    if (playable == total) return '播放全部 $total';
    if (playable == 0) return '播放全部（全是会员曲）';
    return '播放全部 $playable（跳过 ${total - playable} 首会员）';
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
        else if (_sources.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: GlassEmptyState(
              icon: Icons.extension_outlined,
              title: '这里还没有内容',
              message: _error ?? '还没有可用的音源插件',
              actionLabel: '重新加载',
              onAction: _bootstrap,
            ),
          )
        else ...[
          SliverToBoxAdapter(child: _tabBar()),
          if (_sources.length > 1) SliverToBoxAdapter(child: _sourceBar()),
          if (_error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: GlassEmptyState(
                icon: Icons.extension_outlined,
                title: '这家插件没有这类内容',
                message: '$_error\n可以在上面换一个音源，或到「设置 → 音源」导入新插件。',
                actionLabel: '重新加载',
                onAction: _loadSourceContent,
              ),
            )
          else ...[
            SliverToBoxAdapter(child: _chipSection()),
            ..._contentSlivers(),
          ],
        ],
      ],
    );
  }

  Widget _header() {
    final source = _source;
    return GlassPageHeader(
      title: widget.title,
      subtitle: source == null
          ? '内容全部来自你导入的音源插件'
          : '内容来自「${source.name}」· 不内置任何榜单',
      showBack: widget.embedded ? false : null,
      actions: [
        IconButton(
          tooltip: '刷新',
          onPressed: _loading ? null : _bootstrap,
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
          onTap: enabled ? () => _switchTab(index) : null,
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

  /// 音源（插件）选择条：只在装了多个插件时出现。
  Widget _sourceBar() {
    final index = _sources.indexWhere((s) => s.id == _source?.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: GlassChipBar(
        labels: [for (final source in _sources) source.name],
        selectedIndex: index < 0 ? 0 : index,
        leadingIcon: Icons.extension_rounded,
        onSelected: (i) => _switchSource(_sources[i]),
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
        if (!_dailyAvailable)
          SliverToBoxAdapter(
            child: _Hint('「${_source?.name ?? '这个音源'}」没有提供每日推荐，下面是它的推荐歌单。'),
          ),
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
                  _songs = const <Song>[];
                  _songsError = null;
                  _hasMore = false;
                  _page = 1;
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
              label: Text(_playAllLabel()),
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
                _loadSongs(top);
              } else if (sheet != null) {
                _loadSongs(sheet);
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
      if (_hasMore)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
            child: Center(
              child: OutlinedButton.icon(
                onPressed: _moreLoading ? null : _loadMore,
                icon: _moreLoading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.expand_more_rounded, size: 18),
                label: Text(_moreLoading ? '加载中…' : '加载更多'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                ),
              ),
            ),
          ),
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
                item(
                  Icons.person_outline_rounded,
                  '查看歌手：${artist.title}',
                  artist,
                ),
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
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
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
