import 'dart:async';

import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../sources/catalog_aggregator.dart';
import '../../sources/music_source.dart';
import '../../sources/source_collection.dart';
import '../../sources/source_runtime.dart';
import '../../services/local_library_service.dart';
import '../design_tokens.dart';
import '../widgets/glass_page.dart';
import '../widgets/mini_player.dart';
import '../widgets/song_actions.dart';
import 'collection_detail_page.dart';
import '../navigation/content_route.dart';

/// 插件内容浏览页：把用户导入的插件提供的「榜单」和「推荐歌单」摆出来。
///
/// 这一页完全是空壳逻辑——不内置任何榜单地址，标题、封面、曲目全部来自
/// 插件；插件不支持某块能力时，对应的入口不会出现。
///
/// 版面口径（用户 2026-12-27 拍板，方案 A）：按内容维度聚合，而不是按插件
/// 分组。酷我/网易/酷狗都有「热歌榜」，这里只出现一行、标出「3 源」，
/// 进到曲目页可以在顶栏原地换源。名字对不上的榜单不硬合，带来源后缀
/// 单独占一行，避免把「酷我华语榜」和「网易华语榜」当成同一张榜。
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

/// 一个插件一次拿到的榜单与推荐分类。
class _SourceCatalog {
  const _SourceCatalog({
    required this.source,
    required this.tops,
    required this.tags,
  });

  final MusicSource source;
  final List<SourceCollection> tops;
  final List<SourceCollection> tags;
}

class _SourceCatalogPageState extends State<SourceCatalogPage> {
  /// 单个插件的一次调用最多等这么久：某家插件卡住时不能拖着整页转圈。
  static const Duration _sourceTimeout = Duration(seconds: 8);

  /// 0 = 榜单，1 = 推荐歌单
  int _tab = 0;
  bool _loading = true;
  String? _error;

  List<MusicSource> _sources = const <MusicSource>[];
  List<CatalogBucket> _rankBuckets = const <CatalogBucket>[];
  List<CatalogBucket> _tagBuckets = const <CatalogBucket>[];

  int _rankIndex = 0;

  /// 当前榜单选的是哪一家出的那份（换源用）。
  int _rankSourceIndex = 0;

  int _tagIndex = 0;
  List<CatalogItem> _sheets = const <CatalogItem>[];
  bool _sheetsLoading = false;
  String? _sheetsError;
  bool _dailyAvailable = false;

  SourceCollection? _selectedSheet;

  List<Song> _songs = const <Song>[];
  bool _songsLoading = false;
  String? _songsError;
  int _page = 1;
  bool _hasMore = false;
  bool _moreLoading = false;

  /// 每次切换内容都自增，用于丢弃过期回调（切榜单时旧请求还在飞）。
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab == 1 ? 1 : 0;
    _loadCatalog();
  }

  CatalogBucket? get _rankBucket =>
      _rankIndex >= 0 && _rankIndex < _rankBuckets.length
      ? _rankBuckets[_rankIndex]
      : null;

  CatalogBucket? get _tagBucket =>
      _tagIndex >= 0 && _tagIndex < _tagBuckets.length
      ? _tagBuckets[_tagIndex]
      : null;

  SourceCollection? get _rankCollection {
    final bucket = _rankBucket;
    if (bucket == null || bucket.items.isEmpty) return null;
    final index = _rankSourceIndex.clamp(0, bucket.items.length - 1);
    return bucket.items[index].collection;
  }

  Future<T> _guard<T>(Future<T> future) => future.timeout(_sourceTimeout);

  /// 首屏：并发问每一家插件（同一插件内部仍是串行），失败的插件直接跳过。
  Future<void> _loadCatalog({bool force = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    if (force) CatalogCache.clear();
    try {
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
      final results = await Future.wait(
        sources.map((source) => _fetchSource(source, force: force)),
      );
      if (!mounted) return;
      final usable = results.whereType<_SourceCatalog>().toList(
        growable: false,
      );
      _sources = sources;
      _rankBuckets = groupTopLists(<(MusicSource, List<SourceCollection>)>[
        for (final item in usable) (item.source, item.tops),
      ]);
      // 推荐分类按「先音乐后有声」排：听书/电台插件也有每日推荐，
      // 但内容是儿童故事和评书，占满整屏会让用户以为推错了。
      final tagOrder = <_SourceCatalog>[...usable]
        ..sort((a, b) => _musicRank(a.source).compareTo(_musicRank(b.source)));
      _tagBuckets = groupTags(<(MusicSource, List<SourceCollection>)>[
        for (final item in tagOrder) (item.source, item.tags),
      ]);
      _dailyAvailable = _tagBuckets.any(
        (bucket) => bucket.title.contains('每日'),
      );

      if (_rankBuckets.isEmpty && _tagBuckets.isEmpty) {
        setState(() {
          _loading = false;
          _error = '你导入的插件都没有提供榜单或推荐歌单。\n可以在「设置 → 音源」里再导入一个，或者直接用搜索找歌。';
        });
        return;
      }

      setState(() {
        _loading = false;
        _error = null;
        _rankIndex = _rankBuckets.isEmpty ? 0 : _pickRank();
        _rankSourceIndex = 0;
        _tagIndex = _tagBuckets.isEmpty ? 0 : _pickTag();
        _sheets = const <CatalogItem>[];
      });

      if (_tab == 0) {
        final collection = _rankCollection;
        if (collection != null) await _loadSongs(collection);
      } else {
        await _loadSheets();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = SourceRuntime.describeError(error);
      });
    }
  }

  /// 推荐内容里音乐插件优先，听书/有声/电台类排到最后。
  static int _musicRank(MusicSource source) {
    const hints = <String>['听书', '有声', '评书', '相声', '小说', '电台'];
    return hints.any(source.name.contains) ? 1 : 0;
  }

  /// 默认榜单：优先多家共有的（chip 上带角标的）。
  int _pickRank() {
    for (var i = 0; i < _rankBuckets.length; i++) {
      if (_rankBuckets[i].multi) return i;
    }
    return 0;
  }

  /// 默认推荐分类：带「每日」的第一个。
  int _pickTag() {
    for (var i = 0; i < _tagBuckets.length; i++) {
      if (_tagBuckets[i].title.contains('每日')) return i;
    }
    return 0;
  }

  Future<_SourceCatalog?> _fetchSource(
    MusicSource source, {
    bool force = false,
  }) async {
    final key = 'catalog:${source.id}';
    if (!force) {
      final cached = CatalogCache.read<_SourceCatalog>(key);
      if (cached != null) return cached;
    }
    List<SourceCollection> tops = const <SourceCollection>[];
    List<SourceCollection> tags = const <SourceCollection>[];
    try {
      final groups = await _guard(SourceRuntime.topListsOf(source));
      tops = groups.expand((group) => group.items).toList(growable: false);
    } catch (_) {
      // 这家插件没实现榜单，或者榜单接口挂了：不影响其它插件
    }
    try {
      final groups = await _guard(SourceRuntime.tagsOf(source));
      tags = groups.expand((group) => group.items).toList(growable: false);
    } catch (_) {
      // 推荐分类取不到不影响榜单
    }
    if (tops.isEmpty && tags.isEmpty) return null;
    final data = _SourceCatalog(source: source, tops: tops, tags: tags);
    CatalogCache.write(key, data);
    return data;
  }

  Future<void> _switchTab(int tab) async {
    if (_tab == tab) return;
    setState(() {
      _tab = tab;
      _songs = const <Song>[];
      _songsError = null;
      _hasMore = false;
      _page = 1;
      _sheets = const <CatalogItem>[];
      _selectedSheet = null;
      _sheetsError = null;
    });
    if (tab == 0) {
      final collection = _rankCollection;
      if (collection != null) await _loadSongs(collection);
    } else if (_sheets.isEmpty) {
      await _loadSheets();
    }
  }

  Future<void> _selectRank(int index) async {
    if (index == _rankIndex && _selectedSheet == null) return;
    setState(() {
      _rankIndex = index;
      _rankSourceIndex = 0;
      _selectedSheet = null;
      _tab = 0;
    });
    final collection = _rankCollection;
    if (collection != null) await _loadSongs(collection);
  }

  /// 在同一张榜单的不同音源之间换源：标题不变，曲目换一家的。
  Future<void> _selectRankSource(int index) async {
    final bucket = _rankBucket;
    if (bucket == null || index == _rankSourceIndex) return;
    if (index < 0 || index >= bucket.items.length) return;
    setState(() => _rankSourceIndex = index);
    await _loadSongs(bucket.items[index].collection);
  }

  Future<void> _selectTag(int index, {bool force = false}) async {
    if (!force && index == _tagIndex && _sheets.isNotEmpty) return;
    setState(() {
      _tagIndex = index;
      _selectedSheet = null;
      _songs = const <Song>[];
      _songsError = null;
      _hasMore = false;
      _page = 1;
    });
    await _loadSheets();
  }

  /// 取这个推荐分类下各家的歌单，跨源去重后按音源优先级排列。
  Future<void> _loadSheets() async {
    final bucket = _tagBucket;
    if (bucket == null) return;
    final seq = ++_loadSeq;
    setState(() {
      _sheetsLoading = true;
      _sheetsError = null;
      _sheets = const <CatalogItem>[];
    });
    final lists = await Future.wait(
      bucket.items.map((item) async {
        try {
          final sheets = await _guard(
            SourceRuntime.recommendSheets(item.collection),
          );
          return sheets
              .map(
                (sheet) => CatalogItem(
                  source: item.source,
                  sourceName: item.sourceName,
                  collection: sheet,
                ),
              )
              .toList(growable: false);
        } catch (_) {
          return const <CatalogItem>[];
        }
      }),
    );
    if (!mounted || seq != _loadSeq) return;
    final merged = dedupeSheets(lists.expand((list) => list).toList());
    setState(() {
      _sheets = merged;
      _sheetsLoading = false;
      _sheetsError = merged.isEmpty ? '这个分类下暂时没有歌单' : null;
    });
  }

  Future<void> _selectSheet(CatalogItem item) async {
    // 点歌单卡 → 走真正的二级页：顶栏显示「← 歌单名」，导航栏与播放条常驻
    // （docs §2.5）。不再在列表里内联展开一条「页中页」详情。
    await Navigator.of(context).push(
      contentRoute<void>(
        title: item.collection.title,
        builder: (_) => CollectionDetailPage(
          player: widget.player,
          auth: widget.auth,
          collection: item.collection,
          embedded: true,
          titleInTopBar: true,
        ),
      ),
    );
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
      final page = await _guard(SourceRuntime.collectionPage(collection));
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
    final collection = _selectedSheet ?? _rankCollection;
    if (collection == null || !_hasMore || _moreLoading || _songsLoading) {
      return;
    }
    final seq = _loadSeq;
    setState(() => _moreLoading = true);
    try {
      final page = await _guard(
        SourceRuntime.collectionPage(collection, page: _page + 1),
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
      _toast('「${song.title}」是会员曲目，插件取不到免费地址；换一首或换个音源试试');
      return;
    }
    await widget.player.playSong(song, queue: _songs);
  }

  /// 「播放全部」的数字必须和真正入队的数量一致：会员曲目会被跳过，
  /// 只显示总数会让用户以为「点了却少了几首」。
  String _playAllLabel() {    final total = _songs.length;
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
        else if (_sources.isEmpty ||
            (_rankBuckets.isEmpty && _tagBuckets.isEmpty))
          SliverFillRemaining(
            hasScrollBody: false,
            child: GlassEmptyState(
              icon: Icons.extension_outlined,
              title: '这里还没有内容',
              message: _error ?? '还没有可用的音源插件',
              actionLabel: '重新加载',
              onAction: () => _loadCatalog(force: true),
            ),
          )
        else ...[
          SliverFillRemaining(
            hasScrollBody: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                // 内容区太窄就没地方摆左栏，退化成顶部的分组下拉。
                if (constraints.maxWidth < _railBreakpoint) {
                  return Column(
                    children: [
                      _compactGroupPicker(),
                      Expanded(child: _contentScroll()),
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: _railWidth, child: _groupRail()),
                    const SizedBox(width: 6),
                    Expanded(child: _contentScroll()),
                  ],
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  /// 右栏（或整页）的可滚动内容：分组已经搬到左栏，这里只留当前分组的曲目。
  Widget _contentScroll() {
    return CustomScrollView(
      slivers: [
        ..._contentSlivers(),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  Widget _header() {
    // 在展示区里打开时，标题已经在外壳顶栏（「← 标题」）上，hero 头部也会
    // 承担标题与动作：页内不再来一行合规说明，否则多出一条与 hero 之间的空档
    // （线框 图1 的头部只有封面 + 标题 + 动作三项）。
    if (widget.embedded) return const SizedBox.shrink();
    final sourceCount = _sources.length;
    return GlassPageHeader(
      title: widget.title,
      subtitle: sourceCount == 0
          ? '内容全部来自你导入的音源插件'
          : '内容来自你导入的 $sourceCount 个音源 · 不内置任何榜单',
      // 在展示区里打开时，标题已经在外壳顶栏（「← 标题」）上：
      // 页内不再重复一遍大标题，只留合规说明那一行（docs §2.5 方案 A2）。
      showTitle: !widget.embedded,
      showBack: widget.embedded ? false : null,
      actions: [
        IconButton(
          tooltip: '刷新',
          iconSize: 19,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
          onPressed: _loading ? null : () => _loadCatalog(force: true),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    );
  }

  // ---------------- 分组左栏 ----------------

  /// 左栏宽度，以及内容区窄于此值时退化成顶部下拉。
  static const double _railWidth = 176;
  static const double _railBreakpoint = 760;

  /// 点左栏：先切页签，再切分组（切页签会清掉上一次的曲目与歌单缓存）。
  Future<void> _selectGroup(int tab, int index) async {
    if (_tab != tab) await _switchTab(tab);
    if (!mounted) return;
    if (tab == 0) {
      await _selectRank(index);
    } else {
      await _selectTag(index, force: true);
    }
  }

  Widget _groupRail() {
    final buckets = _tab == 0 ? _rankBuckets : _tagBuckets;
    final index = _tab == 0 ? _rankIndex : _tagIndex;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(8, 2, 6, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 上面两行是页签，下面只列当前页签的分组：
          // 榜单动辄二十来条，两段全铺开会把另一半挤出可视区。
          _railTab('排行榜', 0, enabled: _rankBuckets.isNotEmpty),
          _railTab(
            _dailyAvailable ? '每日推荐' : '推荐歌单',
            1,
            enabled: _tagBuckets.isNotEmpty,
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < buckets.length; i++)
            _railItem(
              bucket: buckets[i],
              selected: i == index,
              onTap: () => _selectGroup(_tab, i),
            ),
        ],
      ),
    );
  }

  Widget _railTab(String label, int tab, {required bool enabled}) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _tab == tab;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Opacity(
        opacity: enabled ? 1 : .45,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: enabled && !selected ? () => _switchTab(tab) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: .3,
                      color: selected
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant.withValues(alpha: .85),
                    ),
                  ),
                ),
                if (selected)
                  Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.onSurface,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 左栏的一项：一条榜单 / 一个推荐分类，带「几源」小角标。
  Widget _railItem({
    required CatalogBucket bucket,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Material(
        color: selected ? scheme.onSurface : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    bucket.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: selected ? scheme.surface : scheme.onSurface,
                    ),
                  ),
                ),
                if (bucket.badge.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(
                    bucket.badge,
                    style: textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      color: selected
                          ? scheme.surface.withValues(alpha: .72)
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 窄内容区的兜底：一个下拉把所有分组选完，不再横向铺一长排 chip。
  Widget _compactGroupPicker() {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final current = _tab == 0 ? _rankBucket : _tagBucket;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: PopupMenuButton<int>(
          tooltip: '切换分组',
          position: PopupMenuPosition.under,
          onSelected: (value) {
            if (value >= 1000) {
              _selectGroup(1, value - 1000);
            } else {
              _selectGroup(0, value);
            }
          },
          itemBuilder: (context) => [
            for (var i = 0; i < _rankBuckets.length; i++)
              PopupMenuItem<int>(
                value: i,
                child: Text(
                  _rankBuckets[i].badge.isEmpty
                      ? _rankBuckets[i].title
                      : '${_rankBuckets[i].title} · ${_rankBuckets[i].badge}',
                ),
              ),
            for (var i = 0; i < _tagBuckets.length; i++)
              PopupMenuItem<int>(
                value: 1000 + i,
                child: Text(
                  _tagBuckets[i].badge.isEmpty
                      ? _tagBuckets[i].title
                      : '${_tagBuckets[i].title} · ${_tagBuckets[i].badge}',
                ),
              ),
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: .05),
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    current?.title ?? '选择分组',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.unfold_more_rounded,
                  size: 16,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _contentSlivers() {
    if (_tab == 0) {
      final bucket = _rankBucket;
      if (bucket == null) {
        return [const SliverToBoxAdapter(child: _Hint('没有取到榜单，换个音源插件试试'))];
      }
      final index = _rankSourceIndex.clamp(0, bucket.items.length - 1);
      final item = bucket.items.isEmpty ? null : bucket.items[index];
      return [
        SliverToBoxAdapter(
          child: _heroBlock(
            kicker: '排行榜',
            title: bucket.title,
            coverUrl: item?.collection.coverUrl,
            sourceName: item?.sourceName,
            description: item?.collection.description,
            count: _songs.isEmpty ? null : _songs.length,
            actions: _heroActions(),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '重新拉取',
                  iconSize: 18,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 32,
                    height: 32,
                  ),
                  onPressed: _loading ? null : () => _loadCatalog(force: true),
                  icon: const Icon(Icons.refresh_rounded),
                ),
                if (bucket.multi) ...[
                  const SizedBox(width: 4),
                  _sourcePicker(bucket),
                ],
              ],
            ),
          ),
        ),
        ..._songSlivers(),
      ];
    }

    if (_selectedSheet == null) {
      return [
        if (!_dailyAvailable)
          SliverToBoxAdapter(
            child: _Hint('「${_tagBucket?.title ?? '这个分类'}」下各家的推荐歌单，按音源聚合。'),
          ),
        if (_sheetsLoading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (_sheetsError != null)
          SliverToBoxAdapter(child: _Hint(_sheetsError!))
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 240,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.1,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) => _sheetCard(_sheets[index]),
                childCount: _sheets.length,
              ),
            ),
          ),
      ];
    }

    CatalogItem? sheetItem;
    for (final item in _sheets) {
      if (item.collection.id == _selectedSheet!.id) {
        sheetItem = item;
        break;
      }
    }
    return [
      SliverToBoxAdapter(
        child: _heroBlock(
          kicker: '推荐歌单',
          title: _selectedSheet!.title,
          coverUrl: _selectedSheet!.coverUrl,
          sourceName: sheetItem?.sourceName,
          description: _selectedSheet!.description,
          count: _songs.isEmpty ? null : _songs.length,
          onBack: () => setState(() {
            _selectedSheet = null;
            _songs = const <Song>[];
            _songsError = null;
            _hasMore = false;
            _page = 1;
          }),
          backLabel: '全部歌单',
          actions: _heroActions(),
        ),
      ),
      ..._songSlivers(),
    ];
  }

  /// 头部的三个动作：播放全部 / 随机播放 / 收藏（整张存进本地歌单）。
  ///
  /// 「重新拉取」收进右侧小图标，不再占一颗大按钮。
  List<Widget> _heroActions() {
    final empty = _songs.isEmpty;
    return [
      FilledButton.icon(
        onPressed: empty ? null : _playAll,
        icon: const Icon(Icons.play_arrow_rounded, size: 19),
        label: Text(empty ? '播放全部' : _playAllLabel()),
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
      ),
      OutlinedButton.icon(
        onPressed: empty ? null : _shuffleAll,
        icon: const Icon(Icons.shuffle_rounded, size: 17),
        label: const Text('随机播放'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
      OutlinedButton.icon(
        onPressed: empty ? null : _collectCurrentList,
        icon: const Icon(Icons.favorite_border_rounded, size: 17),
        label: const Text('收藏'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
    ];
  }

  /// 当前头部标题（收藏歌单的默认命名用）。
  String _heroTitle() {
    if (_tab == 0) return _rankBucket?.title ?? '榜单';
    if (_selectedSheet != null) return _selectedSheet!.title;
    return _tagBucket?.title ?? '推荐歌单';
  }

  /// 「收藏」：把当前列表整体存进本地歌单。
  ///
  /// 直接以列表标题为名建一个歌单；已经有同名歌单就追加进去。整条流程不弹
  /// 对话框——带输入框的 AlertDialog 在这台 Windows 上按钮收不到点击（实测
  /// 复现），所以这里只给 Toast 反馈，重命名/删歌单都在「我的 → 歌单」里做。
  Future<void> _collectCurrentList() async {
    final songs = _songs.where((s) => s.hash.trim().isNotEmpty).toList();
    if (songs.isEmpty) {
      _toast('这个列表没有可收藏的曲目');
      return;
    }
    final store = LocalLibraryService.instance;
    final name = _heroTitle();
    LocalPlaylist? existing;
    for (final playlist in store.playlists) {
      if (playlist.name == name) {
        existing = playlist;
        break;
      }
    }
    final int added;
    if (existing == null) {
      final playlist = await store.createPlaylist(name, songs: songs);
      added = playlist.songCount;
    } else {
      added = await store.addSongsToPlaylist(existing.id, songs);
    }
    if (added <= 0) {
      _toast('「$name」里已经有这些歌了');
      return;
    }
    _toast('已把 $added 首存进「$name」，在「我的 → 歌单」里可见');
  }

  /// 随机播放：打乱后整队列续播，不动原列表顺序。
  Future<void> _shuffleAll() async {
    final playable = _songs.where((s) => !s.needsVip).toList(growable: false);
    if (playable.isEmpty) {
      _toast('这个列表里都是会员曲目，插件无法取到播放地址');
      return;
    }
    final queue = [...playable]..shuffle();
    await widget.player.playSong(queue.first, queue: queue);
  }

  /// 同一份内容在多家的换源下拉：替代原来那一长排音源 chip。
  Widget _sourcePicker(CatalogBucket bucket) {
    final scheme = Theme.of(context).colorScheme;
    final index = _rankSourceIndex.clamp(0, bucket.items.length - 1);
    final current = bucket.items[index].sourceName;
    return PopupMenuButton<int>(
      tooltip: '换音源',
      position: PopupMenuPosition.under,
      onSelected: _selectRankSource,
      itemBuilder: (context) => [
        for (var i = 0; i < bucket.items.length; i++)
          PopupMenuItem<int>(
            value: i,
            child: Row(
              children: [
                Icon(
                  i == index
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 16,
                  color: i == index
                      ? scheme.onSurface
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    bucket.items[i].sourceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(color: scheme.onSurface.withValues(alpha: .12)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.swap_horiz_rounded,
              size: 15,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              '音源 · $current',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.unfold_more_rounded,
              size: 15,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  /// 插件给的榜单说明常常是一整段运营文案，头部只留第一句。
  String _shortDescription(String text) {
    final cut = text.split(RegExp(r'[。\n]')).first.trim();
    final clipped = cut.length > 46 ? '${cut.substring(0, 46)}…' : cut;
    return clipped;
  }

  /// 三级页头部（线框 图1）：132 封面、大标题、一行元信息、动作按钮。
  Widget _heroBlock({
    required String kicker,
    required String title,
    required List<Widget> actions,
    String? coverUrl,
    String? sourceName,
    String? description,
    int? count,
    Widget? trailing,
    VoidCallback? onBack,
    String? backLabel,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final meta = <String>[
      if (sourceName != null && sourceName.isNotEmpty) sourceName,
      if (count != null) '$count 首',
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (onBack != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: TextButton.icon(
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_rounded, size: 16),
                label: Text(backLabel ?? '返回'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.lg),
                child: SizedBox.square(
                  dimension: 132,
                  child: coverUrl == null || coverUrl.isEmpty
                      ? Container(
                          color: scheme.onSurface.withValues(alpha: .06),
                          child: Icon(
                            Icons.queue_music_rounded,
                            size: 40,
                            color: scheme.onSurfaceVariant,
                          ),
                        )
                      : Image.network(
                          coverUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            color: scheme.onSurface.withValues(alpha: .06),
                            child: Icon(
                              Icons.queue_music_rounded,
                              size: 40,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kicker,
                      style: textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.1,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.headlineSmall?.copyWith(
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -.4,
                        height: 1.1,
                      ),
                    ),
                    if (meta.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            fontSize: 12.5,
                            height: 1.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (description != null && description.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          _shortDescription(description),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            fontSize: 11.5,
                            height: 1.5,
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: .78,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        for (final action in actions) ...[
                          action,
                          const SizedBox(width: 8),
                        ],
                        const Spacer(),
                        if (trailing != null) trailing,
                      ],
                    ),
                  ],
                ),
              ),
            ],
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
              final collection = _selectedSheet ?? _rankCollection;
              if (collection != null) _loadSongs(collection);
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
            onMoreAt: (position) => _showSongMenu(song, at: position),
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

  void _showSongMenu(Song song, {Offset? at}) {
    final artist = _collectionFromSong(song, SourceCollectionKind.artist);
    final album = _collectionFromSong(song, SourceCollectionKind.album);
    showSongRowMenu(
      context: context,
      song: song,
      player: widget.player,
      auth: widget.auth,
      globalPosition: at,
      onViewArtist: artist == null ? null : () => _openCollection(artist),
      onViewAlbum: album == null ? null : () => _openCollection(album),
    );
  }

  void _openCollection(SourceCollection collection) {
    Navigator.of(context).push(
      contentRoute<void>(
        title: collection.title,
        builder: (_) => CollectionDetailPage(
          player: widget.player,
          auth: widget.auth,
          collection: collection,
          embedded: true,
          titleInTopBar: true,
        ),
      ),
    );
  }

  Widget _sheetCard(CatalogItem item) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final sheet = item.collection;
    return Material(
      color: scheme.onSurface.withValues(alpha: .045),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: () => _selectSheet(item),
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
              // 角标：这张歌单是哪家给的，混排后必须让用户看得见。
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  sheet.description?.isNotEmpty == true
                      ? '${item.sourceName} · ${sheet.description}'
                      : item.sourceName,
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
