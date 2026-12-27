import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../sources/music_source.dart';
import '../../sources/source_collection.dart';
import '../../sources/source_runtime.dart';
import '../layout/skeleton.dart';
import '../pages/collection_detail_page.dart';
import '../widgets/app_feedback.dart';
import '../widgets/app_section.dart';
import '../widgets/glass_page.dart';
import '../widgets/source_collection_card.dart';
import '../widgets/toast.dart';

/// 搜索结果的类型。
///
/// 只要这四类：歌词与 MV 明确不要（用户 2026-12-27 定的），
/// 因为歌词已经从取链通道里拿得到，MV 与「放歌」这件事不是一条路。
enum SearchResultType { song, album, artist, playlist }

extension SearchResultTypeLabel on SearchResultType {
  String get label => switch (this) {
    SearchResultType.song => '单曲',
    SearchResultType.album => '专辑',
    SearchResultType.artist => '歌手',
    SearchResultType.playlist => '歌单',
  };

  SourceSearchScope get scope => switch (this) {
    SearchResultType.song => SourceSearchScope.song,
    SearchResultType.album => SourceSearchScope.album,
    SearchResultType.artist => SourceSearchScope.artist,
    SearchResultType.playlist => SourceSearchScope.sheet,
  };
}

/// 内容区里的搜索结果视图。
///
/// 它不是独立页面：外壳进入「搜索态」时把它放进右侧内容区，导航栏选中项
/// 保持不变，返回由顶栏返回箭头 / Esc 提供（PRD FR-04）。
///
/// 版面口径（用户 2026-12-27 拍板，参照青听）：顶部四类 → 一行音源 chip →
/// 选中那一家自己的结果。不做跨音源混排：同一首歌各家版本差别很大，
/// 混在一起用户不知道自己在听谁家的；歌词 / MV 两类明确砍掉；
/// 搜索只走用户导入的插件，不回退任何内置接口。
class SearchResultsView extends StatefulWidget {
  const SearchResultsView({
    super.key,
    required this.player,
    required this.query,
    this.auth,
    this.refreshTick,
  });

  final PlayerController player;

  /// 迷你播放条与二级页需要它；外壳里一直有。
  final AuthController? auth;

  /// 顶栏输入框里已提交的关键词。空串表示还没提交过。
  final String query;

  /// 同一个关键词又按了一次回车时自增：靠它触发重搜。
  final ValueNotifier<int>? refreshTick;

  @override
  State<SearchResultsView> createState() => _SearchResultsViewState();
}

class _SearchResultsViewState extends State<SearchResultsView> {
  SearchResultType _type = SearchResultType.song;

  List<MusicSource> _sources = const <MusicSource>[];
  MusicSource? _source;
  bool _loadingSources = true;

  List<Song> _songs = const <Song>[];
  List<SourceCollection> _collections = const <SourceCollection>[];
  bool _loading = false;
  bool _hasMore = false;
  bool _moreLoading = false;
  int _page = 1;
  String? _error;
  int _serial = 0;

  @override
  void initState() {
    super.initState();
    widget.refreshTick?.addListener(_onRefreshRequested);
    _loadSources();
  }

  @override
  void didUpdateWidget(covariant SearchResultsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      oldWidget.refreshTick?.removeListener(_onRefreshRequested);
      widget.refreshTick?.addListener(_onRefreshRequested);
    }
    // 提交式：关键词变了就是用户回车了，立刻搜，不再做边输边搜的防抖。
    if (oldWidget.query != widget.query) _runSearch();
  }

  @override
  void dispose() {
    widget.refreshTick?.removeListener(_onRefreshRequested);
    super.dispose();
  }

  void _onRefreshRequested() {
    if (mounted) _runSearch();
  }

  Future<void> _loadSources() async {
    try {
      final ready = await SourceRuntime.searchableSources();
      // 音乐插件排在前面：听书/有声插件也能搜，但默认落在它身上
      // 会让用户搜「周杰伦」直接看到一句「没找到」。
      const hints = <String>['听书', '有声', '评书', '相声', '小说', '电台'];
      final sources = <MusicSource>[...ready]
        ..sort((a, b) {
          final rankA = hints.any(a.name.contains) ? 1 : 0;
          final rankB = hints.any(b.name.contains) ? 1 : 0;
          return rankA.compareTo(rankB);
        });
      if (!mounted) return;
      setState(() {
        _sources = sources;
        _source = sources.isEmpty ? null : sources.first;
        _loadingSources = false;
      });
      if (widget.query.trim().isNotEmpty) await _runSearch();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sources = const <MusicSource>[];
        _source = null;
        _loadingSources = false;
      });
    }
  }

  Future<void> _runSearch({int page = 1}) async {
    final keyword = widget.query.trim();
    final source = _source;
    final serial = ++_serial;
    if (keyword.isEmpty || source == null) {
      if (mounted) {
        setState(() {
          _songs = const <Song>[];
          _collections = const <SourceCollection>[];
          _loading = false;
          _error = null;
          _hasMore = false;
          _page = 1;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _songs = const <Song>[];
      _collections = const <SourceCollection>[];
      _hasMore = false;
      _page = page;
    });
    try {
      if (_type == SearchResultType.song) {
        final songs = await SourceRuntime.searchInSource(
          source.id,
          keyword,
          page: page,
        );
        if (!mounted || serial != _serial) return;
        setState(() {
          _songs = songs;
          _loading = false;
          _hasMore = songs.length >= 30;
        });
      } else {
        final items = await SourceRuntime.searchCollectionsInSource(
          source.id,
          _type.scope,
          keyword,
          page: page,
        );
        if (!mounted || serial != _serial) return;
        setState(() {
          _collections = items;
          _loading = false;
          _hasMore = items.length >= 30;
        });
      }
    } catch (error) {
      if (!mounted || serial != _serial) return;
      setState(() {
        _songs = const <Song>[];
        _collections = const <SourceCollection>[];
        _loading = false;
        _hasMore = false;
        _error = SourceRuntime.describeError(error);
      });
    }
  }

  /// 加载更多：只在同一音源、同一类型、同一关键词下往后翻。
  Future<void> _loadMore() async {
    final keyword = widget.query.trim();
    final source = _source;
    if (keyword.isEmpty || source == null || _moreLoading) return;
    final serial = _serial;
    setState(() => _moreLoading = true);
    try {
      final next = _page + 1;
      if (_type == SearchResultType.song) {
        final songs = await SourceRuntime.searchInSource(
          source.id,
          keyword,
          page: next,
        );
        if (!mounted || serial != _serial) return;
        final seen = _songs.map((s) => s.id).toSet();
        final more = songs.where((s) => seen.add(s.id)).toList();
        setState(() {
          _songs = <Song>[..._songs, ...more];
          _page = next;
          _hasMore = more.isNotEmpty;
          _moreLoading = false;
        });
      } else {
        final items = await SourceRuntime.searchCollectionsInSource(
          source.id,
          _type.scope,
          keyword,
          page: next,
        );
        if (!mounted || serial != _serial) return;
        final seen = _collections.map((c) => c.id).toSet();
        final more = items.where((c) => seen.add(c.id)).toList();
        setState(() {
          _collections = <SourceCollection>[..._collections, ...more];
          _page = next;
          _hasMore = more.isNotEmpty;
          _moreLoading = false;
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _moreLoading = false);
      Toast.error('加载更多失败：${SourceRuntime.describeError(error)}');
    }
  }

  Future<void> _play(Song song) async {
    if (song.needsVip) {
      Toast.info('「${song.title}」是会员曲目，插件取不到免费地址；换一首或换个音源试试');
      return;
    }
    try {
      await widget.player.playSong(song, queue: _songs);
    } catch (_) {
      Toast.error('这首歌没播起来：音源可能限流，或这首插件的地址已失效');
    }
  }

  void _openCollection(SourceCollection collection) {
    final auth = widget.auth;
    if (auth == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CollectionDetailPage(
          player: widget.player,
          auth: auth,
          collection: collection,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final breakpoint = SkeletonScope.breakpointOf(context);
    final padding = breakpoint.contentPadding;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            padding.left,
            LayoutSkeleton.spaceXs,
            padding.right,
            LayoutSkeleton.spaceXs,
          ),
          child: Row(
            children: [
              // 只留四个类型，不再挂「全部音源 · N 个」胶囊（用户 2026-12-27 定）。
              AppSegmentedControl<SearchResultType>(
                values: SearchResultType.values,
                selected: _type,
                labelBuilder: (value) => value.label,
                onSelected: (value) {
                  setState(() => _type = value);
                  _runSearch();
                },
                expanded: false,
              ),
            ],
          ),
        ),
        // 音源 chip：选中哪家就看哪家的结果，切源即重搜。
        if (_sources.length > 1)
          Padding(
            padding: EdgeInsets.only(bottom: LayoutSkeleton.spaceXs),
            child: GlassChipBar(
              labels: [for (final source in _sources) source.name],
              selectedIndex: _sources.indexWhere((s) => s.id == _source?.id),
              leadingIcon: Icons.cloud_done_rounded,
              onSelected: (index) {
                if (_sources[index].id == _source?.id) return;
                setState(() => _source = _sources[index]);
                _runSearch();
              },
            ),
          ),
        Expanded(child: _buildBody(breakpoint)),
      ],
    );
  }

  Widget _buildBody(SkeletonBreakpoint breakpoint) {
    if (_loadingSources) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_sources.isEmpty) {
      return const AppEmptyState(
        icon: Icons.extension_outlined,
        title: '还没有可用的音源',
        subtitle: '搜索能力来自你导入的插件，先去「设置 → 音源」加一个再回来搜。',
      );
    }
    if (widget.query.trim().isEmpty) {
      return const AppEmptyState(
        icon: Icons.search_rounded,
        title: '输入关键词开始搜',
        subtitle: '搜索只走你自己导入的音源，输入歌手或歌名都可以',
      );
    }
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return AppEmptyState(
        icon: Icons.wifi_off_rounded,
        title: '没搜成',
        subtitle: _error,
        action: FilledButton.tonal(
          onPressed: () => _runSearch(),
          child: const Text('再试一次'),
        ),
      );
    }

    if (_type == SearchResultType.song) {
      if (_songs.isEmpty) return _emptyState();
      return _songList(breakpoint);
    }
    if (_collections.isEmpty) return _emptyState();
    return _collectionGrid(breakpoint);
  }

  Widget _emptyState() {
    return AppEmptyState(
      icon: Icons.search_off_rounded,
      title:
          '「${_source?.name ?? ''}」没有找到「${widget.query.trim()}」相关${_type.label}',
      subtitle: '这家音源可能不提供这类内容，换个音源或换个关键词试试。',
    );
  }

  Widget _songList(SkeletonBreakpoint breakpoint) {
    final currentId = widget.player.currentSong?.id;
    final list = ListView.builder(
      padding: EdgeInsets.fromLTRB(
        breakpoint.contentPadding.left,
        0,
        breakpoint.contentPadding.right,
        LayoutSkeleton.spaceL,
      ),
      itemCount: _songs.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _songs.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(child: _moreButton()),
          );
        }
        final song = _songs[index];
        return GlassSongRow(
          song: song,
          index: index + 1,
          active: song.id == currentId,
          playing: widget.player.isPlaying,
          onTap: () => _play(song),
        );
      },
    );

    final maxWidth = breakpoint.listMaxWidth;
    if (maxWidth == null) return list;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: list,
      ),
    );
  }

  Widget _collectionGrid(SkeletonBreakpoint breakpoint) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / 180).floor().clamp(2, 6);
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(
            breakpoint.contentPadding.left,
            0,
            breakpoint.contentPadding.right,
            20,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: _type == SearchResultType.artist ? .82 : .72,
          ),
          itemCount: _collections.length + (_hasMore ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= _collections.length) {
              return Center(child: _moreButton());
            }
            return SourceCollectionCard(
              collection: _collections[index],
              round: _type == SearchResultType.artist,
              badge: _source?.name,
              onTap: () => _openCollection(_collections[index]),
            );
          },
        );
      },
    );
  }

  Widget _moreButton() {
    return OutlinedButton.icon(
      onPressed: _moreLoading ? null : _loadMore,
      icon: _moreLoading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.expand_more_rounded, size: 18),
      label: Text(_moreLoading ? '加载中…' : '加载更多'),
    );
  }
}
