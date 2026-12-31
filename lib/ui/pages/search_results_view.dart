import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../sources/music_source.dart';
import '../../sources/source_collection.dart';
import '../../sources/source_runtime.dart';
import '../../services/app_events.dart';
import '../../services/search_history_service.dart';
import '../../services/search_source_health.dart';
import '../layout/skeleton.dart';
import '../pages/collection_detail_page.dart';
import '../settings_section.dart';
import '../widgets/app_feedback.dart';
import '../widgets/app_section.dart';
import '../widgets/glass_page.dart';
import '../widgets/source_collection_card.dart';
import '../widgets/song_actions.dart';
import '../widgets/toast.dart';
import '../navigation/content_route.dart';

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
/// 版面口径见 `docs/search-page-wireframe.md`（用户 2026-12-28 拍板）：
/// 四类型 → 一行音源 chip（圆点 + 命中数）→ 只显示选中那一个源的结果，
/// **不做跨源混排**；并发取数、渐进渲染。
///
/// 2026-12-29 改：chip 行只摆**成功的源**，失败的整组收到末尾一个折叠 chip
/// （排在「其余 N 个源 · 未搜」之后），点开是居中模态；原来那条失败提示条撤掉。
class SearchResultsView extends StatefulWidget {
  const SearchResultsView({
    super.key,
    required this.player,
    required this.query,
    this.auth,
    this.refreshTick,
    this.onSearchKeyword,
    this.onRequestSearchFocus,
    this.initialType,
    this.typeTick = 0,
  });

  final PlayerController player;

  /// 迷你播放条与二级页需要它；外壳里一直有。
  final AuthController? auth;

  /// 顶栏输入框里已提交的关键词。空串表示还没提交过。
  final String query;

  /// 同一个关键词又按了一次回车时自增：靠它触发重搜。
  final ValueNotifier<int>? refreshTick;

  /// 未搜索态点历史词时，交回外壳去填输入框并提交。
  final ValueChanged<String>? onSearchKeyword;

  /// 空态里的「换个关键词」：把焦点交回顶栏搜索框，不让用户自己去找。
  final VoidCallback? onRequestSearchFocus;

  /// 首次挂载时默认停在哪个分类（发现页「搜歌手」会传 artist）。
  final SearchResultType? initialType;

  /// 每次从别的入口要求切分类时自增，靠它把已保活的 State 拨到目标分类。
  final int typeTick;

  @override
  State<SearchResultsView> createState() => _SearchResultsViewState();
}

/// 单次搜索里某个音源的取数状态。
class _SourceQuery {
  _SourceQuery(this.source);

  final MusicSource source;
  bool loading = true;
  String? error;
  List<Song> songs = const <Song>[];
  List<SourceCollection> collections = const <SourceCollection>[];
  int page = 1;
  bool hasMore = false;

  int get count => songs.length + collections.length;
  bool get failed => error != null;

  _ChipKind get kind {
    if (loading) return _ChipKind.loading;
    if (failed) return _ChipKind.fail;
    return count > 0 ? _ChipKind.ok : _ChipKind.empty;
  }
}

enum _ChipKind { loading, ok, empty, fail }

/// 一次 (关键词, 类型) 的缓存：5 分钟内切 tab、切源不重复打源。
class _CachedSearch {
  _CachedSearch(this.queries, this.searchedIds);

  final Map<String, _SourceQuery> queries;
  final Set<String> searchedIds;
  final DateTime at = DateTime.now();

  bool get fresh => DateTime.now().difference(at) < const Duration(minutes: 5);
}

/// 并发上限：一次最多同时打 6 个源。
const int _concurrency = 6;

/// 单源超时：慢源不许拖着整页不出结果。
const Duration _sourceTimeout = Duration(seconds: 6);

class _SearchResultsViewState extends State<SearchResultsView> {
  SearchResultType _type = SearchResultType.song;

  List<MusicSource> _sources = const <MusicSource>[];
  bool _loadingSources = true;

  final Map<String, _CachedSearch> _cache = <String, _CachedSearch>{};
  final Map<String, _SourceQuery> _queries = <String, _SourceQuery>{};
  final Set<String> _searchedIds = <String>{};

  String? _selectedId;
  bool _userPicked = false;
  bool _moreLoading = false;
  int _serial = 0;

  final _health = SearchSourceHealth.instance;

  final _history = SearchHistoryService();
  List<String> _historyWords = const <String>[];

  @override
  void initState() {
    super.initState();
    // 发现页「搜歌手」进来时默认停在歌手，普通搜索仍是歌曲。
    _type = widget.initialType ?? SearchResultType.song;
    widget.refreshTick?.addListener(_onRefreshRequested);
    // 先把连败记录读进内存，_runSearch 选第一批源时才是准的。
    unawaited(_health.warmUp());
    _loadSources();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    final words = await _history.getHistory();
    if (!mounted) return;
    setState(() => _historyWords = words);
  }

  @override
  void didUpdateWidget(covariant SearchResultsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      oldWidget.refreshTick?.removeListener(_onRefreshRequested);
      widget.refreshTick?.addListener(_onRefreshRequested);
    }
    // 这一页在 IndexedStack 里保活，换入口不会重建 State，
    // 所以靠 typeTick 自增把分类拨过去（didUpdateWidget 之后必有 build，不必 setState）。
    // 入口没指定分类时按「单曲」落，这样上次的歌手锁不会粘到下一次搜索。
    if (widget.typeTick != oldWidget.typeTick) {
      _type = widget.initialType ?? SearchResultType.song;
    }
    // 提交式：关键词变了就是用户回车了，立刻搜。
    if (oldWidget.query != widget.query) _runSearch();
  }

  @override
  void dispose() {
    widget.refreshTick?.removeListener(_onRefreshRequested);
    super.dispose();
  }

  void _onRefreshRequested() {
    if (mounted) _runSearch(force: true);
  }

  _SourceQuery? get _current {
    final id = _selectedId;
    return id == null ? null : _queries[id];
  }

  int get _hitTotal => _queries.values
      .where((query) => !query.failed)
      .fold(0, (sum, query) => sum + query.count);

  List<_SourceQuery> get _failures =>
      _queries.values.where((query) => query.failed).toList(growable: false);

  /// 还没搜过的那批源：chip 条末尾留一个入口，点它再跑一批。
  List<MusicSource> get _unsearched => _sources
      .where((s) => !_searchedIds.contains(s.id))
      .toList(growable: false);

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
        _loadingSources = false;
      });
      if (widget.query.trim().isNotEmpty) await _runSearch();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sources = const <MusicSource>[];
        _loadingSources = false;
      });
    }
  }

  Future<void> _runSearch({bool force = false}) async {
    final keyword = widget.query.trim();
    if (keyword.isEmpty || _sources.isEmpty) {
      setState(() {
        _queries.clear();
        _searchedIds.clear();
        _selectedId = null;
        _userPicked = false;
      });
      return;
    }
    final seq = ++_serial;
    final type = _type;
    unawaited(_history.add(keyword));
    unawaited(_loadHistory());
    setState(() {
      _userPicked = false;
      _selectedId = null;
      _queries.clear();
      _searchedIds.clear();
      _moreLoading = false;
    });

    final key = _cacheKey(keyword, type);
    final cached = _cache[key];
    if (!force && cached != null && cached.fresh) {
      setState(() {
        _queries.addAll({
          for (final entry in cached.queries.entries)
            entry.key: _restore(entry.value),
        });
        _searchedIds.addAll(cached.searchedIds);
        _selectedId = _bestId();
      });
      return;
    }

    // 降权：连败两次的源不再自动排进第一批，落到「其余 N 个源 · 未搜」里
    // 等用户点（不是删源，点一下照样能搜）。全部被降权时退回全体，
    // 免得一个源都搜不了。
    // 这里必须 await：initState 里的 warmUp 是并发的，搜索常常比它先到，
    // 不 await 就会读到空账本，降权等于没开（实测踩过）。
    await _health.warmUp();
    if (!mounted || seq != _serial) return;
    final healthy = _sources.where((s) => !_health.isDemoted(s.id)).toList();
    final candidates = healthy.isEmpty ? _sources : healthy;
    await _runBatch(
      seq,
      keyword,
      type,
      candidates.take(_concurrency).toList(growable: false),
    );
  }

  String _cacheKey(String keyword, SearchResultType type) =>
      '${type.name}|$keyword';

  /// 缓存里的对象只读复用，改字段会串味，所以拷一份。
  _SourceQuery _restore(_SourceQuery cached) {
    return _SourceQuery(cached.source)
      ..loading = false
      ..error = cached.error
      ..songs = cached.songs
      ..collections = cached.collections
      ..page = cached.page
      ..hasMore = cached.hasMore;
  }

  /// 这一批源并发跑，**谁先回来谁先上屏**（渐进渲染）。
  ///
  /// 早先要等整批 `Future.wait` 完才 setState，一个必失败的源（6s 超时）
  /// 就能把首屏拖到 5.5–6s。现在每回包一个源就提交一次，
  /// 首屏时间 = 最快那个源的时间；选中源靠 [_refineSelection] 单调改善，
  /// 不会出现「列表行来回跳」。
  Future<void> _runBatch(
    int seq,
    String keyword,
    SearchResultType type,
    List<MusicSource> batch,
  ) async {
    if (batch.isEmpty) return;
    setState(() {
      for (final source in batch) {
        _queries[source.id] = _SourceQuery(source);
        _searchedIds.add(source.id);
      }
    });

    final queue = List<MusicSource>.of(batch);
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (!mounted || seq != _serial) return;
        final source = queue.removeAt(0);
        final query = _queries[source.id];
        if (query == null) continue;
        try {
          if (type == SearchResultType.song) {
            final songs = await SourceRuntime.searchInSource(
              source.id,
              keyword,
            ).timeout(_sourceTimeout);
            query.songs = songs;
            query.hasMore = songs.length >= 30;
          } else {
            final items = await SourceRuntime.searchCollectionsInSource(
              source.id,
              type.scope,
              keyword,
            ).timeout(_sourceTimeout);
            query.collections = items;
            query.hasMore = items.length >= 30;
          }
        } catch (error) {
          query.error = SourceRuntime.describeError(error);
          unawaited(_health.recordFailure(source.id));
        }
        query.loading = false;
        if (query.error == null) unawaited(_health.recordSuccess(source.id));
        if (!mounted || seq != _serial) return;
        // 这个源一回来就上屏，不等同批的其他源。
        setState(() {
          if (!_userPicked) _selectedId = _refineSelection();
        });
      }
    }

    await Future.wait([
      for (var i = 0; i < _concurrency && i < batch.length; i++) worker(),
    ]);

    if (!mounted || seq != _serial) return;
    setState(() {
      if (!_userPicked) _selectedId = _bestId();
      _cache[_cacheKey(keyword, type)] = _CachedSearch({
        for (final entry in _queries.entries) entry.key: _restore(entry.value),
      }, Set<String>.of(_searchedIds));
    });
  }

  /// 默认选中「按音源顺序第一个有结果的源」。
  ///
  /// 不按命中数选：命中数随关键词变，选中块每搜一次就跳到别处，chip 条
  /// 看起来像在乱动（docs v2 第 1 条）。没有绿源时退到第一个没失败的源。
  ///
  /// **只看已经回包的源**（`!loading`）：渐进渲染下没回包的源还不知道有没有
  /// 结果，拿它当选中会一直显示骨架。
  String? _bestId() {
    for (final source in _sources) {
      final query = _queries[source.id];
      if (query == null || query.loading || query.failed) continue;
      if (query.count > 0) return source.id;
    }
    for (final source in _sources) {
      final query = _queries[source.id];
      if (query != null && !query.loading && !query.failed) return source.id;
    }
    for (final source in _sources) {
      final query = _queries[source.id];
      if (query != null && !query.loading) return source.id;
    }
    return null;
  }

  int _indexOfSource(String id) =>
      _sources.indexWhere((source) => source.id == id);

  /// 渐进渲染时挑当前显示的源：只允许往「更靠前」改，所以天然不会来回跳。
  ///
  /// 1) 还没有选中 → 直接取 [_bestId]；
  /// 2) 选中的源此刻是空的或失败 → 立刻换成 [_bestId]（有结果的优先）；
  /// 3) 选中的源已经有内容 → 只有更靠前的源也有内容时才让位（推荐源后到也能上位）。
  String? _refineSelection() {
    final best = _bestId();
    if (best == null) return _selectedId;
    final current = _selectedId;
    if (current == null) return best;
    final now = _queries[current];
    final hasHitsNow = now != null && !now.loading && !now.failed && now.count > 0;
    if (!hasHitsNow) return best;
    final curIdx = _indexOfSource(current);
    final bestIdx = _indexOfSource(best);
    if (curIdx < 0 || bestIdx < 0) return best;
    return bestIdx < curIdx ? best : current;
  }

  /// 「看别的源」：下一个有结果的源，不是下一个空源。
  _SourceQuery? _nextWithHits() {
    for (final source in _sources) {
      if (source.id == _selectedId) continue;
      final query = _queries[source.id];
      if (query == null || query.failed || query.count == 0) continue;
      return query;
    }
    return null;
  }

  /// 单源重试：只重打这一个源，不重启整批（docs v2 第 4 条）。
  Future<void> _retrySource(_SourceQuery query) async {
    final keyword = widget.query.trim();
    if (keyword.isEmpty) return;
    final seq = _serial;
    setState(() {
      query.loading = true;
      query.error = null;
    });
    try {
      if (_type == SearchResultType.song) {
        final songs = await SourceRuntime.searchInSource(
          query.source.id,
          keyword,
          page: query.page,
        ).timeout(_sourceTimeout);
        if (!mounted || seq != _serial) return;
        setState(() {
          query.songs = songs;
          query.hasMore = songs.length >= 30;
          query.loading = false;
        });
      } else {
        final items = await SourceRuntime.searchCollectionsInSource(
          query.source.id,
          _type.scope,
          keyword,
          page: query.page,
        ).timeout(_sourceTimeout);
        if (!mounted || seq != _serial) return;
        setState(() {
          query.collections = items;
          query.hasMore = items.length >= 30;
          query.loading = false;
        });
      }
    } catch (error) {
      if (!mounted || seq != _serial) return;
      setState(() {
        query.error = SourceRuntime.describeError(error);
        query.loading = false;
      });
    }
  }

  Future<void> _searchRemaining() async {
    final rest = _unsearched;
    if (rest.isEmpty) return;
    final seq = _serial;
    await _runBatch(
      seq,
      widget.query.trim(),
      _type,
      rest.take(_concurrency * 2).toList(growable: false),
    );
  }

  Future<void> _loadMore() async {
    final query = _current;
    final keyword = widget.query.trim();
    if (query == null || _moreLoading || query.loading || keyword.isEmpty)
      return;
    final seq = _serial;
    setState(() => _moreLoading = true);
    try {
      final next = query.page + 1;
      if (_type == SearchResultType.song) {
        final songs = await SourceRuntime.searchInSource(
          query.source.id,
          keyword,
          page: next,
        );
        if (!mounted || seq != _serial) return;
        final seen = query.songs.map((s) => s.id).toSet();
        final more = songs.where((s) => seen.add(s.id)).toList(growable: false);
        setState(() {
          query.songs = <Song>[...query.songs, ...more];
          query.page = next;
          query.hasMore = more.isNotEmpty;
          _moreLoading = false;
        });
      } else {
        final items = await SourceRuntime.searchCollectionsInSource(
          query.source.id,
          _type.scope,
          keyword,
          page: next,
        );
        if (!mounted || seq != _serial) return;
        final seen = query.collections.map((c) => c.id).toSet();
        final more = items.where((c) => seen.add(c.id)).toList(growable: false);
        setState(() {
          query.collections = <SourceCollection>[...query.collections, ...more];
          query.page = next;
          query.hasMore = more.isNotEmpty;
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
      await widget.player.playSong(song, queue: _current?.songs ?? const []);
    } catch (_) {
      Toast.error('这首歌没播起来：音源可能限流，或这首插件的地址已失效');
    }
  }

  void _openCollection(SourceCollection collection) {
    final auth = widget.auth;
    if (auth == null) return;
    Navigator.of(context).push(
      contentRoute<void>(
        title: collection.title,
        builder: (_) => CollectionDetailPage(
          player: widget.player,
          auth: auth,
          collection: collection,
          embedded: true,
          titleInTopBar: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final breakpoint = SkeletonScope.breakpointOf(context);
    final padding = breakpoint.contentPadding;
    final anyLoading = _queries.values.any((query) => query.loading);
    final settledCount = _queries.values.where((q) => !q.loading).length;
    final failureCount = _failures.length;
    final summary = anyLoading
        // 渐进渲染：已有源上屏时也要说清「还在找」，别让用户以为搜完了。
        ? (settledCount == 0
              ? '正在找…'
              : '正在找… · 已回 $settledCount/${_queries.length} 个源')
        : (_searchedIds.isEmpty
              ? '还没搜'
              : '${_searchedIds.length} 个源 · $_hitTotal 命中'
                    '${failureCount > 0 ? ' · $failureCount 个失败' : ''}');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 结果头 56：左四类型，右「N 个源 · M 命中」。
        SizedBox(
          height: 56,
          child: Padding(
            padding: EdgeInsets.fromLTRB(padding.left, 0, padding.right, 0),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: AppSegmentedControl<SearchResultType>(
                      values: SearchResultType.values,
                      selected: _type,
                      labelBuilder: (value) => value.label,
                      onSelected: (value) {
                        if (value == _type) return;
                        setState(() => _type = value);
                        _runSearch();
                      },
                      expanded: false,
                    ),
                  ),
                ),
                Text(
                  summary,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!_loadingSources && _sources.isNotEmpty && _searchedIds.isNotEmpty)
          _chipBar(context, breakpoint),
        Expanded(child: _buildBody(breakpoint)),
      ],
    );
  }

  // ------------------------------------------------------------ 音源 chip 条

  Widget _chipBar(BuildContext context, SkeletonBreakpoint breakpoint) {
    final rest = _unsearched;
    final failures = _failures;
    return SizedBox(
      height: 52,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(
            breakpoint.contentPadding.left,
            0,
            breakpoint.contentPadding.right,
            0,
          ),
          children: [
            // 只摆成功的源（含还在找的）：失败的不在主展示位占地方。
            for (final source in _sources)
              if (_queries[source.id] case final query?)
                if (!query.failed)
                  Padding(
                    padding: const EdgeInsets.only(
                      right: LayoutSkeleton.spaceXs,
                    ),
                    child: Center(child: _chip(context, query)),
                  ),
            if (rest.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: LayoutSkeleton.spaceXs),
                child: Center(child: _restChip(context, rest)),
              ),
            // 失败整组收到最后（用户 2026-12-29：排在「其余 N 个源」后面）。
            if (failures.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: LayoutSkeleton.spaceXs),
                child: Center(child: _failedChip(context, failures)),
              ),
          ],
        ),
      ),
    );
  }

  /// 失败折叠 chip：一个红色小胶囊收住所有失败源，点开看明细。
  Widget _failedChip(BuildContext context, List<_SourceQuery> failures) {
    return GestureDetector(
      onTap: () => _showFailures(failures),
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: _failRed.withValues(alpha: .14),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: _failRed.withValues(alpha: .42)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.warning_amber_rounded,
              size: 14,
              color: _failRed.withValues(alpha: .90),
            ),
            const SizedBox(width: 4),
            Text(
              '${failures.length} 个源失败',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: _failRed.withValues(alpha: .90),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.expand_more_rounded,
              size: 15,
              color: _failRed.withValues(alpha: .72),
            ),
          ],
        ),
      ),
    );
  }

  static const Color _failRed = Color(0xFFFF3B30);

  /// 失败明细：居中模态，一行一个源，右端单项重试。
  ///
  /// 沿用「二级信息用居中模态，不做抽屉/底部弹层」的口径；
  /// 每行还带一个「恢复自动搜」——被降权的源在这里就能退出降权。
  Future<void> _showFailures(List<_SourceQuery> failures) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => _FailureDialog(
        failures: failures,
        onRetry: (query) {
          Navigator.of(dialogContext).pop();
          _retrySource(query);
        },
        onRetryAll: () {
          Navigator.of(dialogContext).pop();
          for (final query in failures) {
            _retrySource(query);
          }
        },
        onRestore: (query) async {
          // 先归零，再关窗。这里刻意**不立刻重搜**：马上重搜几乎必然再失败一次，
          // 等于当场把刚清掉的账又记回去（实测就是这样，点了跟没点一样）。
          // 「恢复自动搜」的字面意思就是下一轮带上它。
          await _health.reset(query.source.id);
          if (!dialogContext.mounted) return;
          Navigator.of(dialogContext).pop();
        },
        demotedAfter: SearchSourceHealth.demoteAfter,
        streakOf: (id) => _health.streakOf(id),
      ),
    );
  }

  Widget _chip(BuildContext context, _SourceQuery query) {
    final scheme = Theme.of(context).colorScheme;
    final selected = query.source.id == _selectedId;
    final dot = switch (query.kind) {
      _ChipKind.loading => scheme.onSurfaceVariant.withValues(alpha: .45),
      _ChipKind.ok => const Color(0xFF34C759),
      _ChipKind.empty => scheme.onSurfaceVariant.withValues(alpha: .35),
      _ChipKind.fail => const Color(0xFFFF3B30),
    };
    final countText = switch (query.kind) {
      _ChipKind.loading => '…',
      _ChipKind.fail => '失败',
      _ChipKind.empty => '—',
      _ChipKind.ok => '${query.count}',
    };
    final fg = selected ? scheme.surface : scheme.onSurface;
    return GestureDetector(
      onTap: () {
        if (query.source.id == _selectedId) return;
        setState(() {
          _selectedId = query.source.id;
          _userPicked = true;
        });
      },
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected
              ? scheme.onSurface
              : scheme.surfaceContainerHighest.withValues(alpha: .55),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              query.source.name,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: fg,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              countText,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: selected
                    ? fg.withValues(alpha: .72)
                    : scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _restChip(BuildContext context, List<MusicSource> rest) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: _searchRemaining,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          border: Border.all(
            color: scheme.onSurfaceVariant.withValues(alpha: .35),
          ),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.expand_more_rounded,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 4),
            Text(
              '其余 ${rest.length} 个源 · 未搜',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------ 失败提示条
  //
  // 2026-12-29 撤掉：失败信息全部收进 chip 条末尾那个折叠 chip 的模态里，
  // 不再单独占一条横幅，内容区整体上提 44。

  // ------------------------------------------------------------------ 内容

  Widget _buildBody(SkeletonBreakpoint breakpoint) {
    if (_loadingSources) return _skeleton(breakpoint);
    if (_sources.isEmpty) {
      return const AppEmptyState(
        icon: Icons.extension_outlined,
        title: '还没有可用的音源',
        subtitle: '搜索能力来自你导入的插件，先去「设置 → 音源」加一个再回来搜。',
      );
    }
    if (widget.query.trim().isEmpty) {
      if (_historyWords.isEmpty) {
        return const AppEmptyState(
          icon: Icons.search_rounded,
          title: '输入关键词开始搜',
          subtitle: '搜索只走你自己导入的音源，输入歌手或歌名都可以',
        );
      }
      return _historyPanel(breakpoint);
    }

    // 一个源都还没回包时先给骨架，别把「加载中」画成「没找到」。
    final anyLoading = _queries.values.any((q) => q.loading);
    // 搜过的源全部 0 命中（含全部失败）：给一张汇总空态，把搜过谁、谁失败、
    // 下一步都摆出来，而不是把某一个源的空态放大成整页结论。
    if (!anyLoading &&
        _queries.isNotEmpty &&
        _queries.values.every((q) => q.count == 0)) {
      return _noHitsState();
    }

    final query = _current;
    if (query == null) return _skeleton(breakpoint);
    if (query.loading) return _skeleton(breakpoint);

    final empty = _type == SearchResultType.song
        ? query.songs.isEmpty
        : query.collections.isEmpty;
    // 还有源在找时不下「没找到」的结论：先把已有内容亮出来，结论等回齐再说。
    if (empty && anyLoading) return _skeleton(breakpoint);
    if (empty) {
      final next = _nextWithHits();
      if (query.failed) {
        return AppEmptyState(
          icon: Icons.wifi_off_rounded,
          title: '「${query.source.name}」没返回结果',
          subtitle: query.error,
          action: _emptyActions(
            primaryLabel: '再试一次',
            onPrimary: () => _retrySource(query),
            next: next,
          ),
        );
      }
      return AppEmptyState(
        icon: Icons.search_off_rounded,
        title: '「${query.source.name}」没找到「${widget.query.trim()}」',
        subtitle: next == null
            ? '这个源里就没有，换个关键词、换成英文名，或者去音源页看看它是否还能用。'
            : '这个源里没有，但「${next.source.name}」有 ${next.count} 条。',
        action: next == null
            ? null
            : _emptyActions(
                primaryLabel: '看 ${next.source.name}',
                onPrimary: () {
                  setState(() {
                    _selectedId = next.source.id;
                    _userPicked = true;
                  });
                },
              ),
      );
    }

    if (_type == SearchResultType.song) return _songList(breakpoint, query);
    return _collectionGrid(breakpoint, query);
  }

  /// 空态下面这排按钮：主操作 + 「换个关键词」把焦点交回顶栏。
  Widget _emptyActions({
    required String primaryLabel,
    required VoidCallback onPrimary,
    _SourceQuery? next,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      children: [
        FilledButton.tonal(onPressed: onPrimary, child: Text(primaryLabel)),
        if (next != null)
          TextButton(
            onPressed: () {
              setState(() {
                _selectedId = next.source.id;
                _userPicked = true;
              });
            },
            child: Text('看 ${next.source.name}'),
          ),
        if (widget.onRequestSearchFocus != null)
          TextButton(
            onPressed: widget.onRequestSearchFocus,
            child: const Text('换个关键词'),
          ),
      ],
    );
  }

  /// 搜过的源全都没结果：一句标题说清搜了谁，失败原因摆一行，再给两条出路。
  ///
  /// 这是「全部失败」态，和单个源的空态不是一件事（docs v2 §4）。
  Widget _noHitsState() {
    final keyword = widget.query.trim();
    final names = <String>[
      for (final source in _sources)
        if (_queries.containsKey(source.id)) source.name,
    ];
    final head = names.take(3).join('、');
    final scope = names.length > 3 ? '$head 等 ${names.length} 个源' : head;
    final failures = _failures;
    final reasons = failures
        .take(3)
        .map((query) {
          final reason = (query.error ?? '').replaceAll('\n', ' ');
          final short = reason.length > 24
              ? '${reason.substring(0, 24)}…'
              : reason;
          return '${query.source.name} $short';
        })
        .join(' · ');
    final tail = failures.length > 3 ? ' 等 ${failures.length} 个' : '';
    final rest = _unsearched.length;
    final subtitle = failures.isEmpty
        ? (rest > 0
              ? '$scope 里都没有。点 chip 条末尾的「其余 $rest 个源」再捞一遍，或换个关键词。'
              : '$scope 里都没有。换个关键词、换成英文名，或去音源页看看这些源是否还能用。')
        : '$scope 里都没有。失败原因：$reasons$tail';
    return AppEmptyState(
      icon: Icons.search_off_rounded,
      title: '$scope 都没有找到「$keyword」',
      subtitle: subtitle,
      action: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: [
          if (widget.onRequestSearchFocus != null)
            FilledButton.tonal(
              onPressed: widget.onRequestSearchFocus,
              child: const Text('换个关键词'),
            ),
          TextButton(
            onPressed: () =>
                AppEvents.requestOpenSettings(section: SettingsSection.source),
            child: const Text('去音源页'),
          ),
        ],
      ),
    );
  }

  /// 未搜索态的搜索历史：胶囊流 + 右侧清空。
  Widget _historyPanel(SkeletonBreakpoint breakpoint) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        breakpoint.contentPadding.left,
        LayoutSkeleton.spaceXs,
        breakpoint.contentPadding.right,
        LayoutSkeleton.spaceL,
      ),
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
          spacing: LayoutSkeleton.spaceXs,
          runSpacing: LayoutSkeleton.spaceXs,
          children: [
            for (final word in _historyWords)
              InputChip(
                label: Text(word),
                onPressed: () => widget.onSearchKeyword?.call(word),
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

  Widget _skeleton(SkeletonBreakpoint breakpoint) {
    final scheme = Theme.of(context).colorScheme;
    final tone = scheme.surfaceContainerHighest.withValues(alpha: .5);
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
        breakpoint.contentPadding.left,
        LayoutSkeleton.spaceXs,
        breakpoint.contentPadding.right,
        LayoutSkeleton.spaceL,
      ),
      itemCount: 6,
      itemBuilder: (context, index) {
        return Padding(
          padding: const EdgeInsets.only(bottom: LayoutSkeleton.spaceXs),
          child: SizedBox(
            height: 56,
            child: Row(
              children: [
                Container(
                  width: 24,
                  height: 10,
                  decoration: BoxDecoration(
                    color: tone,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: tone,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 180,
                        height: 12,
                        decoration: BoxDecoration(
                          color: tone,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: 120,
                        height: 10,
                        decoration: BoxDecoration(
                          color: tone,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _songList(SkeletonBreakpoint breakpoint, _SourceQuery query) {
    final currentId = widget.player.currentSong?.id;
    final list = ListView.builder(
      padding: EdgeInsets.fromLTRB(
        breakpoint.contentPadding.left,
        0,
        breakpoint.contentPadding.right,
        LayoutSkeleton.spaceL,
      ),
      itemCount: query.songs.length + (query.hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= query.songs.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(child: _moreButton()),
          );
        }
        final song = query.songs[index];
        return GlassSongRow(
          song: song,
          index: index + 1,
          active: song.id == currentId,
          playing: widget.player.isPlaying,
          onTap: () => _play(song),
          onMoreAt: (position) => showSongRowMenu(
            context: context,
            song: song,
            player: widget.player,
            auth: widget.auth,
            globalPosition: position,
          ),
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

  Widget _collectionGrid(SkeletonBreakpoint breakpoint, _SourceQuery query) {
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
          itemCount: query.collections.length + (query.hasMore ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= query.collections.length) {
              return Center(child: _moreButton());
            }
            return SourceCollectionCard(
              collection: query.collections[index],
              round: _type == SearchResultType.artist,
              badge: query.source.name,
              onTap: () => _openCollection(query.collections[index]),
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

/// 失败源明细模态：一行一个源，右端单项重试。
///
/// 版面口径（线稿 2026-12-29）：520 宽的居中面板、标题一句话、每行
/// 「源名 / 一句人话原因 / 重试」，底部两个动作。不带输入框，
/// 所以不受「带 TextField 的 AlertDialog 按钮点不动」那个坑影响。
class _FailureDialog extends StatelessWidget {
  const _FailureDialog({
    required this.failures,
    required this.onRetry,
    required this.onRetryAll,
    required this.onRestore,
    required this.demotedAfter,
    required this.streakOf,
  });

  final List<_SourceQuery> failures;
  final ValueChanged<_SourceQuery> onRetry;
  final VoidCallback onRetryAll;
  final ValueChanged<_SourceQuery> onRestore;
  final int demotedAfter;
  final int Function(String sourceId) streakOf;

  /// 把插件抛出来的技术错误换成人话。
  ///
  /// 用户看不懂 `TimeoutException after 0:00:06`，但「超时了」能看懂；
  /// 插件没实现 search 这种要单独点出来，不然会被当成网络问题反复重试。
  String _plain(_SourceQuery query) {
    final raw = (query.error ?? '').replaceAll('\n', ' ').trim();
    if (raw.isEmpty) return '没返回结果';
    final lower = raw.toLowerCase();
    if (lower.contains('timeout') || raw.contains('超时')) {
      return '超时了，6 秒没返回';
    }
    if (raw.contains('未实现') || lower.contains('not implement')) {
      return '这个插件没写搜索，只支持取地址';
    }
    if (lower.contains('network') ||
        raw.contains('连接') ||
        raw.contains('网络')) {
      return '网络没连上，检查一下代理或网络';
    }
    return raw.length > 42 ? '${raw.substring(0, 42)}…' : raw;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Dialog(
      // 不透明面板：失败明细要一眼能读，半透明会让下面的列表透上来（线稿口径）。
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 18,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.onSurface.withValues(alpha: .12)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '这 ${failures.length} 个源没搜成',
                style: textTheme.titleMedium?.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '其他源的结果不受影响，照样在下面听',
                style: textTheme.bodySmall?.copyWith(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              for (final query in failures) _row(context, query),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '连败 $demotedAfter 次的源，下一轮不再自动搜',
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant.withValues(alpha: .75),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('知道了'),
                  ),
                  const SizedBox(width: 4),
                  FilledButton.tonal(
                    onPressed: onRetryAll,
                    child: const Text('全部重试'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, _SourceQuery query) {
    final scheme = Theme.of(context).colorScheme;
    final streak = streakOf(query.source.id);
    final demoted = streak >= demotedAfter;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: scheme.onSurface.withValues(alpha: .07)),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
              color: _SearchResultsViewState._failRed,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 122,
            child: Text(
              query.source.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              demoted ? '${_plain(query)} · 已降权' : _plain(query),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: scheme.onSurfaceVariant.withValues(
                  alpha: demoted ? .95 : .85,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (demoted)
            _pill(
              context,
              label: '恢复自动搜',
              onTap: () => onRestore(query),
            )
          else
            _pill(context, label: '重试', onTap: () => onRetry(query)),
        ],
      ),
    );
  }

  Widget _pill(
    BuildContext context, {
    required String label,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    // 这里刻意用 GestureDetector 而不是 InkWell：模态里的 InkWell 在 Windows
    // 实机上收不到点击（点了没反应，同一份代码在页面里点得动），
    // 换成 GestureDetector + opaque 命中区才稳。
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: scheme.onSurface.withValues(alpha: .24)),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: scheme.onSurface),
          ),
        ),
      ),
    );
  }
}
