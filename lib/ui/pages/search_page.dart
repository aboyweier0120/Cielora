import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../sources/music_source.dart';
import '../../sources/source_collection.dart';
import '../../sources/source_runtime.dart';
import '../../services/search_history_service.dart';
import '../design_tokens.dart';
import '../widgets/glass_page.dart';
import '../widgets/mini_player.dart';
import '../widgets/source_collection_card.dart';
import '../widgets/toast.dart';
import 'collection_detail_page.dart';

/// 搜索页。
///
/// 版面口径（用户 2026-12-27 拍板，参照青听）：
/// 顶部「单曲 / 专辑 / 歌手 / 歌单」四个类型 → 一行音源 chip → 该音源的结果。
/// 不做跨音源混排，因为各家的同首歌质量差别很大，混排后用户不知道自己在听谁；
/// 也不再有「歌词 / MV」类型，也不再有酷狗 / 网易这类内置接口的平台切换——
/// Cielora 不内置音源，搜索能力全部来自用户导入的插件。
class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    required this.auth,
    required this.player,
    this.initialKeyword = '',
  });

  final String initialKeyword;
  final AuthController auth;
  final PlayerController player;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  final _history = SearchHistoryService();
  final _scroll = ScrollController();

  List<MusicSource> _sources = const [];
  MusicSource? _source;
  List<String> _historyWords = const [];

  SourceSearchScope _scope = SourceSearchScope.song;
  String _keyword = '';
  bool _loadingSources = true;
  bool _loading = false;
  bool _searched = false;
  String? _error;
  bool _noSource = false;

  List<Song> _songs = const [];
  List<SourceCollection> _collections = const [];
  int _page = 1;
  bool _hasMore = false;
  bool _moreLoading = false;
  int _serial = 0;

  /// 每次查询的 canvas key，用来丢弃过期回调（切 tab / 切源都会并发）。
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
    _controller.addListener(() => setState(() {}));
    _loadHistory();
    _boot(initial: widget.initialKeyword.trim());
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onFocusChanged() => setState(() {});

  Future<void> _loadHistory() async {
    final words = await _history.getHistory();
    if (!mounted) return;
    setState(() => _historyWords = words);
  }

  Future<void> _boot({String initial = ''}) async {
    try {
      final sources = await SourceRuntime.searchableSources();
      if (!mounted) return;
      setState(() {
        _sources = sources;
        _source = sources.isEmpty ? null : sources.first;
        _noSource = sources.isEmpty;
        _loadingSources = false;
      });
      if (initial.isNotEmpty) {
        _controller.text = initial;
        await _search(initial);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingSources = false;
        _noSource = true;
      });
    }
  }

  bool get _focused => _focusNode.hasFocus;

  Future<void> _submit() async {
    final word = _controller.text.trim();
    if (word.isEmpty) {
      _focusNode.requestFocus();
      return;
    }
    _focusNode.unfocus();
    await _search(word);
  }

  Future<void> _search(String word) async {
    final source = _source;
    if (source == null) {
      setState(() => _noSource = true);
      return;
    }
    final seq = ++_serial;
    final scope = _scope;
    final tab = ++_tab;
    setState(() {
      _keyword = word;
      _loading = true;
      _searched = true;
      _error = null;
      _songs = const [];
      _collections = const [];
      _page = 1;
      _hasMore = false;
    });
    unawaited(_history.add(word));
    unawaited(_loadHistory());
    if (_scroll.hasClients) _scroll.jumpTo(0);
    try {
      if (scope == SourceSearchScope.song) {
        final songs = await SourceRuntime.searchInSource(source.id, word);
        if (!mounted || seq != _serial || tab != _tab) return;
        setState(() {
          _songs = songs;
          _hasMore = songs.length >= 30;
          _loading = false;
        });
      } else {
        final items = await SourceRuntime.searchCollectionsInSource(
          source.id,
          scope,
          word,
        );
        if (!mounted || seq != _serial || tab != _tab) return;
        setState(() {
          _collections = items;
          _hasMore = items.length >= 30;
          _loading = false;
        });
      }
    } catch (error) {
      if (!mounted || seq != _serial || tab != _tab) return;
      setState(() {
        _loading = false;
        _error = SourceRuntime.describeError(error);
      });
    }
  }

  Future<void> _loadMore() async {
    final source = _source;
    if (source == null || _moreLoading) return;
    final seq = _serial;
    final tab = _tab;
    setState(() => _moreLoading = true);
    try {
      final next = _page + 1;
      if (_scope == SourceSearchScope.song) {
        final songs = await SourceRuntime.searchInSource(
          source.id,
          _keyword,
          page: next,
        );
        if (!mounted || seq != _serial || tab != _tab) return;
        final seen = _songs.map((s) => s.id).toSet();
        final more = songs.where((s) => seen.add(s.id)).toList(growable: false);
        setState(() {
          _songs = <Song>[..._songs, ...more];
          _page = next;
          _hasMore = more.isNotEmpty;
          _moreLoading = false;
        });
      } else {
        final items = await SourceRuntime.searchCollectionsInSource(
          source.id,
          _scope,
          _keyword,
          page: next,
        );
        if (!mounted || seq != _serial || tab != _tab) return;
        final seen = _collections.map((c) => c.id).toSet();
        final more = items.where((c) => seen.add(c.id)).toList(growable: false);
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
      Toast.show('加载更多失败：${SourceRuntime.describeError(error)}');
    }
  }

  void _switchScope(SourceSearchScope scope) {
    if (scope == _scope) return;
    setState(() => _scope = scope);
    if (_keyword.isNotEmpty) unawaited(_search(_keyword));
  }

  void _switchSource(MusicSource source) {
    if (source.id == _source?.id) return;
    setState(() => _source = source);
    if (_keyword.isNotEmpty) unawaited(_search(_keyword));
  }

  Future<void> _playAt(int index) async {
    if (index < 0 || index >= _songs.length) return;
    final song = _songs[index];
    if (song.needsVip) {
      Toast.show('「${song.title}」是会员曲目，插件取不到免费地址；换一首试试');
      return;
    }
    await widget.player.playSong(song, queue: _songs);
  }

  void _openCollection(SourceCollection collection) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CollectionDetailPage(
          player: widget.player,
          auth: widget.auth,
          collection: collection,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Column(
        children: [
          _searchBar(scheme),
          if (_searched) _scopeTabs(scheme),
          if (_searched && _sources.length > 1)
            GlassChipBar(
              labels: <String>[for (final s in _sources) s.name],
              selectedIndex: _sources.indexWhere((s) => s.id == _source?.id),
              onSelected: (index) => _switchSource(_sources[index]),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
              leadingIcon: Icons.cloud_done_rounded,
            ),
          Expanded(child: _body(scheme)),
          MiniPlayer(player: widget.player, auth: widget.auth),
        ],
      ),
    );
  }

  Widget _searchBar(ColorScheme scheme) {
    final hasText = _controller.text.trim().isNotEmpty;
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
            ),
            Expanded(
              child: Container(
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: .5),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Row(
                  children: [
                    // 聚焦时放大镜让位：光标里已经说明这里是输入框，
                    // 再挂一个图标反而挤掉正文。
                    AnimatedOpacity(
                      duration: AppMotion.fast,
                      opacity: _focused ? 0 : 1,
                      child: AnimatedSize(
                        duration: AppMotion.fast,
                        child: _focused
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Icon(
                                  Icons.search_rounded,
                                  size: 18,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        focusNode: _focusNode,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _submit(),
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurface,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          hintText: _focused ? '搜歌曲、歌手、歌单、专辑' : '搜索歌曲、歌手、歌单',
                          hintStyle: TextStyle(
                            fontSize: 14.5,
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: .8,
                            ),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    if (_focused && hasText)
                      IconButton(
                        tooltip: '搜索',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 28,
                          height: 28,
                        ),
                        iconSize: 18,
                        onPressed: _submit,
                        icon: Icon(
                          Icons.arrow_forward_rounded,
                          color: scheme.onSurface,
                        ),
                      )
                    else if (!_focused && hasText)
                      IconButton(
                        tooltip: '清空',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 28,
                          height: 28,
                        ),
                        iconSize: 16,
                        onPressed: () {
                          _controller.clear();
                          setState(() {
                            _searched = false;
                            _songs = const [];
                            _collections = const [];
                            _keyword = '';
                          });
                        },
                        icon: Icon(
                          Icons.close_rounded,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scopeTabs(ColorScheme scheme) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
        children: [
          for (final scope in SourceSearchScope.values)
            Padding(
              padding: const EdgeInsets.only(right: 18),
              child: Center(
                child: GestureDetector(
                  onTap: () => _switchScope(scope),
                  behavior: HitTestBehavior.opaque,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        scope.label,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: scope == _scope
                              ? FontWeight.w800
                              : FontWeight.w600,
                          color: scope == _scope
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      AnimatedContainer(
                        duration: AppMotion.fast,
                        height: 3,
                        width: scope == _scope ? 18 : 0,
                        decoration: BoxDecoration(
                          color: scheme.onSurface,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _body(ColorScheme scheme) {
    if (_loadingSources) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_noSource) return _noSourceState(scheme);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error case final error?) {
      return _feedback(scheme, '搜索失败', error, retry: true);
    }
    if (!_searched) return _historyView(scheme);

    final empty = _scope == SourceSearchScope.song
        ? _songs.isEmpty
        : _collections.isEmpty;
    if (empty) {
      return _feedback(
        scheme,
        '「${_source?.name ?? ''}」没有找到「$_keyword」相关${_scope.label}',
        '这个音源可能不支持这类内容，换一个音源或者换个关键词试试',
      );
    }
    return _scope == SourceSearchScope.song ? _songList() : _collectionGrid();
  }

  Widget _songList() {
    final currentId = widget.player.currentSong?.id;
    final playing = widget.player.isPlaying;
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: 12),
      itemCount: _songs.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _songs.length) return _moreButton();
        final song = _songs[index];
        return GlassSongRow(
          song: song,
          index: index + 1,
          active: song.id == currentId,
          playing: playing,
          onTap: () => _playAt(index),
        );
      },
    );
  }

  Widget _collectionGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / 180).floor().clamp(2, 6);
        return GridView.builder(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: _scope == SourceSearchScope.artist ? .82 : .72,
          ),
          itemCount: _collections.length + (_hasMore ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= _collections.length) {
              return Center(child: _moreButton());
            }
            return SourceCollectionCard(
              collection: _collections[index],
              round: _scope == SourceSearchScope.artist,
              onTap: () => _openCollection(_collections[index]),
            );
          },
        );
      },
    );
  }

  Widget _moreButton() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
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
        ),
      ),
    );
  }

  Widget _historyView(ColorScheme scheme) {
    if (_historyWords.isEmpty) {
      return _feedback(scheme, '搜点什么吧', '歌曲、歌手、歌单、专辑都能搜');
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '搜索历史',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton(
              onPressed: () async {
                await _history.clear();
                await _loadHistory();
              },
              child: const Text('清空'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final word in _historyWords)
              InputChip(
                label: Text(word),
                onPressed: () {
                  _controller.text = word;
                  unawaited(_search(word));
                },
                onDeleted: () async {
                  await _history.remove(word);
                  await _loadHistory();
                },
              ),
          ],
        ),
      ],
    );
  }

  Widget _noSourceState(ColorScheme scheme) {
    return _feedback(scheme, '还没有可用的音源', '搜索能力来自你导入的插件，先去「设置 → 音源」加一个');
  }

  Widget _feedback(
    ColorScheme scheme,
    String title,
    String hint, {
    bool retry = false,
    Widget? action,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_rounded,
              size: 34,
              color: scheme.onSurfaceVariant.withValues(alpha: .6),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
            if (retry) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => _search(_keyword),
                child: const Text('重试'),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 12), action],
          ],
        ),
      ),
    );
  }
}
