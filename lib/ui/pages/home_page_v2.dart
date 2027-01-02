import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/download_controller.dart';
import '../../controllers/local_music_controller.dart';
import '../../controllers/player_controller.dart';
import '../../controllers/theme_controller.dart';
import '../widgets/glass_surface.dart';
import '../../models/music_models.dart';
import '../../services/app_events.dart';
import '../../services/cache_service.dart';
import '../../services/card_cover_store.dart';
import '../../services/daily_mix_service.dart';
import '../../services/familiar_mix_service.dart';
import '../../services/home_feed_service.dart';
import '../../services/local_library_service.dart';
import '../../services/music_api.dart';
import '../../sources/catalog_aggregator.dart';
import '../../sources/platform_keys.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';
import '../widgets/liquid_glass_ui.dart';
import '../widgets/marquee_text.dart';
import '../widgets/play_tap_area.dart';
import '../widgets/toast.dart';
import 'collection_detail_page.dart';
import 'source_catalog_page.dart';
import 'daily_mix_page.dart';
import '../navigation/content_route.dart';

/// Cielora 首页（按 docs/information-architecture.md 落地）。
///
/// 版面契约（用户 2026-12-28 定稿）：
/// 1. **尽量一屏放完**——1336×864 下不滚动就能看到三张可播卡 + 热歌榜 + 下半两栏。
/// 2. 三张可播卡：每日推荐 / 私人漫游 / 熟歌模式，点一下直接开播。
/// 3. 热歌榜整行、**横向可滑**；新歌榜与推荐歌单各占半栏、各自横向可滑。
///    行尾露半张卡告诉用户「还有更多」，翻页箭头放在标题行右侧，不遮挡卡片。
///
/// 这一版仍是版面骨架：熟歌模式已按「收藏池 + 歌手/专辑扩相似」真开播，私人漫游
/// 与三个模块的取数留到后续阶段接入。
class HomePageV2 extends StatefulWidget {
  const HomePageV2({
    super.key,
    required this.api,
    required this.auth,
    required this.player,
    required this.cache,
    required this.theme,
    required this.downloads,
    required this.localMusic,
  });

  final MusicApi api;
  final AuthController auth;
  final PlayerController player;
  final CacheService cache;
  final ThemeController theme;
  final DownloadController downloads;
  final LocalMusicController localMusic;

  @override
  State<HomePageV2> createState() => _HomePageV2State();
}

/// [HomePageV2] 当天五张封面的载体（三张播放卡 + 两张榜单大卡）。
class _CardCovers {
  const _CardCovers({
    this.daily,
    this.roam,
    this.familiar,
    this.hot,
    this.newBoard,
  });

  final String? daily;
  final String? roam;
  final String? familiar;
  final String? hot;
  final String? newBoard;
}

class _HomePageV2State extends State<HomePageV2> {
  /// 三排的真实内容（聚合各源榜单与推荐歌单，点播时才去要地址）。
  HomeFeed? _feed;

  /// 首页**当天**的五张封面（见 [_resolveCardCovers]）：跨天重算，当天复用。
  String? _dailyCover;
  String? _roamCover;
  String? _familiarCover;
  String? _hotCover;
  String? _newCover;

  bool get _feedReady => _feed != null && !_feed!.isEmpty;

  // ---- 一屏布局：三块高度由 LayoutBuilder 按可用高度算出（见 build），
  // 这里只留与高度无关的常量 ----

  /// 大卡标题行高度：标题 28 + 6 留白（与下面推荐歌单的标题行对齐）。
  static const double _panelHeaderHeight = 34;

  /// 卡片下方文字区高度。
  static const double _cardTextHeight = 28;

  /// 榜单大卡右侧列表摆几首（用户 2026-12-29 定稿：5 首）。
  static const int _panelRows = 5;

  /// 模块之间 / 半栏之间的留白。
  static const double _rowGap = 16;

  @override
  void initState() {
    super.initState();
    AppEvents.sourceStatusRevision.addListener(_onSourcesChanged);
    // 收藏数要在卡片副标题上实时反映（点红心后回首页不该还是旧文案）。
    LocalLibraryService.instance.addListener(_onLibraryChanged);
    _loadFeed();
  }

  @override
  void dispose() {
    AppEvents.sourceStatusRevision.removeListener(_onSourcesChanged);
    LocalLibraryService.instance.removeListener(_onLibraryChanged);
    super.dispose();
  }

  void _onLibraryChanged() {
    if (mounted) setState(() {});
  }

  /// 音源增删/启停后重取三排：旧榜单可能来自已经关掉的插件。
  void _onSourcesChanged() {
    HomeFeedService.instance.invalidate();
    _feed = null;
    _feedRetry = 0;
    _loadFeed(force: true);
  }

  /// 空结果自动补取的次数（防插件一直没就绪时无限重试）。
  int _feedRetry = 0;

  /// 取首页三排内容。
  ///
  /// 冷启动时首页可能早于插件就绪，第一趟拿空就直接认输会让首页一直是
  /// 「待接入」，所以空结果最多再补三次（空结果不进缓存）。
  void _loadFeed({bool force = false}) {
    HomeFeedService.instance.load(force: force).then((feed) async {
      if (!mounted) return;
      // 卡面封面跟着 feed 一起算好再 setState，避免先闪一帧兜底渐变。
      final covers = await _resolveCardCovers(feed);
      if (!mounted) return;
      setState(() {
        _feed = feed;
        _dailyCover = covers.daily;
        _roamCover = covers.roam;
        _familiarCover = covers.familiar;
        _hotCover = covers.hot;
        _newCover = covers.newBoard;
      });
      if (feed.isEmpty && _feedRetry < 3) {
        _feedRetry++;
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted && !_feedReady) _loadFeed(force: true);
        });
      }
    });
  }

  // ---------------------------------------------------------------- 交互

  /// 首页「每日推荐」卡：**点卡身只进页，不自动开播**（用户 2026-12-29 定稿）。
  ///
  /// 之前进来就起播，用户返回首页再点一次又从第一首开始，等于每次点卡都被
  /// 强行重置队列；改成「卡身 = 进页面，圆钮 = 直接播」之后，两边各管一件事。
  void _openDaily() {
    Navigator.of(context).push(
      contentRoute<void>(
        title: '今日推荐',
        titleOptionalOnWide: true,
        builder: (_) => DailyMixPage(
          api: widget.api,
          auth: widget.auth,
          player: widget.player,
          embedded: true,
          titleInTopBar: true,
          autoplay: false,
        ),
      ),
    );
  }

  bool _dailyPending = false;

  /// 播放卡右下角圆钮：直接把今日推荐整批压进队列开播。
  Future<void> _playDaily() async {
    if (_dailyPending) return;
    _dailyPending = true;
    Toast.info('正在准备今日推荐…');
    try {
      final songs = await DailyMixService.load();
      if (!mounted) return;
      if (songs.isEmpty) {
        Toast.info('今日推荐还没凑够，先去音源管理确认插件可用');
        return;
      }
      final queue = List<Song>.of(songs.take(30));
      widget.player.playSong(queue.first, queue: queue);
      Toast.success('每日推荐：${queue.length} 首');
    } catch (e) {
      if (mounted) Toast.info('每日推荐取不到：$e');
    } finally {
      _dailyPending = false;
    }
  }

  /// 进内容二级页。
  ///
  /// [rankKey] 是榜单桶的 key：带上它页面才落得到「热歌榜」「新歌榜」各自
  /// 那个桶上，否则两个入口都落到默认桶（多源共有的那个），看起来一样。
  void _openCatalog({
    required int tab,
    required String title,
    String? rankKey,
  }) {
    Navigator.of(context).push(
      contentRoute<void>(
        title: title,
        titleOptionalOnWide: true,
        builder: (_) => SourceCatalogPage(
          player: widget.player,
          auth: widget.auth,
          title: title,
          initialTab: tab,
          initialRankKey: rankKey,
          embedded: true,
        ),
      ),
    );
  }

  bool _familiarPending = false;

  /// 熟歌卡（用户 2026-12-29 定口径、2026-12-30 重写）：
  /// **收藏是唯一来源**，不再拿播放历史凑数。从整个收藏里随机抽 N 首（N∈[1,15]，
  /// 抽到收藏总数就等于全入列）当种子，剩下的位置按歌手 / 专辑扩相似补齐到 30 首。
  Future<void> _startFamiliar() async {
    if (_familiarPending) return;
    final likedCount = LocalLibraryService.instance.likedCount;
    if (likedCount == 0) {
      Toast.info('还没有收藏。先去把喜欢的歌点个心，熟歌模式才凑得动');
      return;
    }
    _familiarPending = true;
    Toast.info('正在凑熟歌…');
    try {
      final mix = await FamiliarMixService.build();
      if (!mounted) return;
      if (mix.isEmpty) {
        Toast.info(mix.hint ?? '熟歌模式这次没凑出歌单');
        return;
      }
      final queue = mix.songs;
      widget.player.playSong(queue.first, queue: queue);
      Toast.success(
        mix.hint == null
            ? '熟歌模式：收藏 ${mix.seedCount} 首 + 相似 ${queue.length - mix.seedCount} 首'
            : mix.hint!,
      );
    } catch (e) {
      if (mounted) Toast.info('熟歌模式取不到：$e');
    } finally {
      _familiarPending = false;
    }
  }

  void _startRoam() {
    Toast.info('私人漫游需要音源数据，接入后开放');
  }

  /// 榜单卡：点第几首就从第几首起播，队列就是这一排。
  void _playFromRow(List<Song> songs, int index) {
    if (index < 0 || index >= songs.length) return;
    final song = songs[index];
    if (song.needsVip) {
      Toast.info('「${song.title}」是会员曲目，插件取不到免费地址；换一首或进榜单换个源试试');
      return;
    }
    widget.player.playSong(song, queue: songs);
  }

  /// 歌单卡：进歌单详情（二级页，壳层与播放条保持常驻）。
  void _openSheet(CatalogItem item, {String? heroCover}) {
    Navigator.of(context).push(
      contentRoute<void>(
        title: item.collection.title,
        // 歌单详情在宽屏下自带左栏标题，顶栏中段留空。
        titleOptionalOnWide: true,
        builder: (_) => CollectionDetailPage(
          player: widget.player,
          auth: widget.auth,
          collection: item.collection,
          // 榜单大卡进来时把卡面那张图带进去：详情页左栏和外面大卡同一张图，
          // 而不是插件给的另一张（用户 2027-01-02 指出两处封面不一致）。
          heroCover: heroCover,
          embedded: true,
          titleInTopBar: true,
        ),
      ),
    );
  }

  /// 收藏歌曲的封面池（去重、保序）。
  ///
  /// 只取封面、不取歌曲本身：卡面只需要"内容的取样"，不需要把整批队列
  /// 提前装进 widget，避免首页随收藏数量一起变重。
  static List<String> _songCoverPool(Iterable<Song> songs) {
    final urls = <String>[];
    for (final song in songs) {
      final url = song.coverUrl?.trim() ?? '';
      if (url.isEmpty || urls.contains(url)) continue;
      urls.add(url);
    }
    return urls;
  }

  /// 榜单 / 歌单这类 CatalogItem 的封面池（去重、保序）。
  ///
  /// 为什么卡面不直接用 Song.coverUrl：各源榜单返回的曲目大多不带封面
  /// （列表里那些音符占位图就是证据），拿它当卡面只会得到灰底；
  /// 榜单与歌单本身是有封面的，语义上也正好是「这张卡代表的那批内容」。
  static List<String> _collectionCoverPool(Iterable<CatalogItem?> items) {
    final urls = <String>[];
    for (final item in items) {
      final url = item?.collection.coverUrl?.trim() ?? '';
      if (url.isEmpty || urls.contains(url)) continue;
      urls.add(url);
    }
    return urls;
  }

  /// 当天的日期键，格式 `2026-12-30`。
  ///
  /// 卡面按天轮换靠它做种子：**同一天内恒定**（不会切一次页换一张图），
  /// 跨天自然换一张——这正好就是「每日」应有的含义，且不联网、不动缓存。
  static String _dayKey() {
    final now = DateTime.now();
    final month = now.month.toString().padLeft(2, '0');
    final day = now.day.toString().padLeft(2, '0');
    return '${now.year}-$month-$day';
  }

  /// FNV-1a 32 位散列。
  ///
  /// 不直接用 `String.hashCode`：Dart 的字符串 hashCode 不保证跨进程稳定，
  /// 那样会出现"重启后同一天换了一张图"的抖动。
  static int _seedHash(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = (hash ^ unit) & 0xFFFFFFFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash & 0x7FFFFFFF;
  }

  /// 解析首页**当天**的五张封面。
  ///
  /// 为什么不能只在 build 里按日期算索引：推荐歌单池是每次启动现拉的
  /// （`CatalogCache` 只有 30 分钟内存缓存、不落盘），池的组成和顺序每次都
  /// 可能不同，同一个日期算出来的下标就会落到不同的图上——用户会看到
  /// "同一天重启一次，卡面就换一张"。
  ///
  /// 所以这里把「日期 + 选中的 url」写进 prefs（键 `home-card-cover.<slot>`）：
  /// **当天复用、跨天重算**。这样"一天一张图"是真的成立，且不受音源抖动影响。
  /// 只写五个短字符串、一天最多写一次，不碰本地库那份大 JSON。
  ///
  /// 四个歌单槽（每日 / 漫游 / 热歌 / 新歌）从**同一份按日期打乱的牌堆**里
  /// 依次发牌，保证首页这四张图当天互不重复；熟歌单独从收藏池取。
  Future<_CardCovers> _resolveCardCovers(HomeFeed feed) async {
    final day = _dayKey();
    final sheetDeck = _dailyDeck(_collectionCoverPool(feed.sheets), day);
    final likedDeck = _dailyDeck(
      _songCoverPool(LocalLibraryService.instance.likedSongs),
      day,
    );

    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      // prefs 挂了不影响首页：退化成"本次运行内按日期算一张"。
      prefs = null;
    }

    final used = <String>{};
    String? pick(String slot, List<String> deck) {
      final url = _stickyCover(prefs, slot, deck, day, used);
      if (url != null) used.add(url);
      return url;
    }

    final daily = pick('daily', sheetDeck);
    final roam = pick('roam', sheetDeck);
    final hot = pick('hot', sheetDeck);
    final newBoard = pick('new', sheetDeck);
    final familiar = pick('familiar', likedDeck);
    return _CardCovers(
      daily: daily,
      roam: roam,
      hot: hot,
      newBoard: newBoard,
      familiar: familiar,
    );
  }

  /// 取某张卡的当日封面：当天已存过就直接用，否则按日期种子从牌堆里挑一张存下来。
  ///
  /// [used] 是本次已经发出去的图，跳过它们，避免首页几张卡撞同一张。
  static String? _stickyCover(
    SharedPreferences? prefs,
    String slot,
    List<String> pool,
    String day,
    Set<String> used,
  ) {
    final key = CardCoverStore.keyOf(slot);
    final saved = prefs?.getString(key);
    if (saved != null) {
      final sep = saved.indexOf('|');
      if (sep > 0 && saved.substring(0, sep) == day) {
        final url = saved.substring(sep + 1).trim();
        if (url.isNotEmpty && !used.contains(url)) return url;
      }
    }
    for (final url in pool) {
      if (used.contains(url)) continue;
      prefs?.setString(key, '$day|$url');
      return url;
    }
    // 池子被用光了（池比槽位少）：允许复用第一张，总比空着好看。
    if (pool.isEmpty) return null;
    prefs?.setString(key, '$day|${pool.first}');
    return pool.first;
  }

  /// 按日期把封面池打乱成一副"牌堆"（Fisher–Yates，种子来自日期）。
  ///
  /// 用牌堆而不是"算一个下标"，是为了让四个槽位依次发牌时天然不重复；
  /// 同一天内牌堆顺序恒定，跨天才变，跨天也不保证完全不同（池子就那么大）。
  static List<String> _dailyDeck(List<String> pool, String day) {
    final deck = List<String>.of(pool);
    var seed = _seedHash('deck|$day');
    for (var i = deck.length - 1; i > 0; i--) {
      seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
      final j = seed % (i + 1);
      final tmp = deck[i];
      deck[i] = deck[j];
      deck[j] = tmp;
    }
    return deck;
  }

  // ---------------------------------------------------------------- 版面

  @override
  Widget build(BuildContext context) {
    final bp = SkeletonScope.breakpointOf(context);
    final padding = bp.contentPadding;
    // 歌名平移只在桌面端启用（移动端没有 hover），且只有真被截断时才动。
    final hoverMarquee = switch (defaultTargetPlatform) {
      TargetPlatform.windows ||
      TargetPlatform.macOS ||
      TargetPlatform.linux => true,
      _ => false,
    };
    final compact = bp == SkeletonBreakpoint.compact;
    final hotSongs = _feed?.hotSongs ?? const <Song>[];
    final newSongs = _feed?.newSongs ?? const <Song>[];
    final likedCount = LocalLibraryService.instance.likedCount;
    // 卡面素材：五张图（三张播放卡 + 两张榜单大卡）各取**一张**封面铺满。
    // 按**当天日期**从同一份牌堆里依次发牌并落盘锁定：同一天内恒定（含重启），
    // 跨天换一张。取图逻辑见 `_resolveCardCovers`。
    final dailyCovers = _dailyCover == null
        ? const <String>[]
        : <String>[_dailyCover!];
    final roamCovers = _roamCover == null
        ? const <String>[]
        : <String>[_roamCover!];
    final familiarCovers = _familiarCover == null
        ? const <String>[]
        : <String>[_familiarCover!];

    return LayoutBuilder(
      builder: (context, constraints) {
        // 一屏装下（2027-01-01 用户要求）：可播卡 + 两张榜单大卡 + 推荐歌单一行
        // 必须整块落在视口里，不留半截被裁的卡片。
        // 除这三块之外的高度都是固定的（上下留白、两排小节标题、卡下文字），
        // 先扣掉再按 32.5% : 45.5% : 22% 分给三块；窗口变高时按上限停。
        const fixedChrome = 176.0;
        final fit = (constraints.maxHeight - fixedChrome).clamp(300.0, 560.0);
        // 矮窗口（1024×720 这类）下三块的最小值加起来会超过可用高，
        // 推荐歌单那行的歌名被播放条压掉。所以矮窗口直接把「推荐歌单」整行收掉，
        // 高度让给上面两块——和成熟软件一样：装不下就降级，不留半截。
        final compactRows = fit < 430;
        // 矮窗口下不再用「fit 的比例」分配，而是按真实可用高把两块撑满：
        // 上面还有一个区块标题（约 34）和块间 16 的空档，其余全部给榜单大卡与可播卡，
        // 否则会在面板底部留一条空带（1024×720 实测遗留 100+ 空档）。
        final avail = constraints.maxHeight;
        final panelH = compactRows
            ? (avail - (avail * .34).clamp(120.0, 190.0) - 82).clamp(176.0, 320.0)
            : (fit * .455).clamp(196.0, 260.0);
        final playH = compactRows
            ? (avail * .34).clamp(120.0, 190.0)
            : (fit * .325).clamp(140.0, 196.0);
        final cardSize = (fit * .22).clamp(96.0, 124.0);
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(padding.left, 22, padding.right, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PlayCardRow(
                height: playH,
                compact: bp == SkeletonBreakpoint.compact,
            cards: [
              _PlayCardData(
                icon: Icons.auto_awesome_outlined,
                label: '每日',
                title: '每日推荐',
                // 2026-12-30 用户定稿：一句说清这张卡给什么，含「30 首」；
                // 不写几点换（卡面按自然日 0 点跨天，写 6:00 是对不上号的承诺）。
                caption: '每天 30 首新口味',
                colors: const [
                  Color(0xFF2B3A55),
                  Color(0xFF5B6F8C),
                  Color(0xFF8B9DB5),
                ],
                coverUrls: dailyCovers,
                onTap: _openDaily,
                onPlay: _playDaily,
              ),
              _PlayCardData(
                icon: Icons.explore_outlined,
                label: '漫游',
                title: '私人漫游',
                caption: '从你没听过的歌开始',
                colors: const [
                  Color(0xFF3A2B46),
                  Color(0xFF6B4A63),
                  Color(0xFF9A7288),
                ],
                coverUrls: roamCovers,
                onTap: _startRoam,
                onPlay: _startRoam,
              ),
              _PlayCardData(
                icon: Icons.history_rounded,
                label: '熟歌',
                title: '熟歌模式',
                // 副标题只说"这张卡给什么"，不塞数量（2026-12-30 用户定稿）：
                // 原先「从 4 首收藏里抽几首 · 扩到 30 首」太长且随收藏数抖动。
                caption: likedCount == 0 ? '先去收藏几首' : '从收藏里猜你喜欢',
                colors: const [
                  Color(0xFF2D3B33),
                  Color(0xFF4F6555),
                  Color(0xFF7F9179),
                ],
                coverUrls: familiarCovers,
                onTap: _startFamiliar,
                onPlay: _startFamiliar,
              ),
            ],
          ),
          const SizedBox(height: _rowGap),
          // 两张榜单并排：左边封面 + 榜单名 + 播放钮，右侧「序号 · 歌名 · 歌手」单列 5 首。
          // 宽屏多出来的宽度全给右侧列表（歌手永远贴右边），消掉原先排名卡中部那片空白。
          if (compact)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _hotPanel(hotSongs, hoverMarquee, panelH),
                const SizedBox(height: _rowGap),
                _newPanel(newSongs, hoverMarquee, panelH),
              ],
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _hotPanel(hotSongs, hoverMarquee, panelH)),
                const SizedBox(width: AppSpacing.xxl),
                Expanded(child: _newPanel(newSongs, hoverMarquee, panelH)),
              ],
            ),
          if (!compactRows) ...[
            const SizedBox(height: _rowGap),
            _ModuleRow(
              title: '推荐歌单',
              subtitle: _feedReady ? '${_feed!.sheetsTitle} · 跨源去重' : '封面墙',
              dense: true,
              cardSize: cardSize,
              textHeight: _cardTextHeight,
              count: 8,
              items: <_RowItem>[
                for (final item in _feed?.sheets ?? const <CatalogItem>[])
                  _RowItem(
                    title: item.collection.title,
                    subtitle: item.sourceName,
                    coverUrl: item.collection.coverUrl,
                    onTap: () => _openSheet(item),
                  ),
              ],
              onMore: () => _openCatalog(tab: 1, title: '推荐歌单'),
            ),
          ],
        ],
      ),
        );
      },
    );
  }

  /// 从插件自报的名字里认出**平台短名**，用于榜单副标题。
  ///
  /// 插件名长这样：`酷我(念心音源)`、`网易云音乐`、`QQ音乐-某某`。副标题里塞
  /// 整串会顶满一行还读不出重点，所以按 `PlatformKey.label` 认平台；
  /// 认不出来才退回原名（并去掉括号里的作者闲话），保证不会出现半截乱码。
  /// 真是空名时给空串，调用方拼成「【推荐】热榜」。
  static String _boardPlatformLabel(String? raw) {
    final text = raw?.trim() ?? '';
    if (text.isEmpty) return '';
    for (final platform in PlatformKey.values) {
      if (platform == PlatformKey.other || platform == PlatformKey.local) {
        continue;
      }
      if (text.contains(platform.label)) return platform.label;
    }
    // 插件名的常见别名写法（`PlatformKey.label` 里没有的）。
    const aliases = <String, String>{
      'QQ': 'QQ音乐',
      'qq': 'QQ音乐',
      '网易': '网易云',
      '云音乐': '网易云',
      '抖音': '汽水',
    };
    for (final entry in aliases.entries) {
      if (text.contains(entry.key)) return entry.value;
    }
    final stripped = text.replaceAll(RegExp(r'[（(][^）)]*[）)]'), '').trim();
    return stripped.isEmpty ? text : stripped;
  }

  Widget _hotPanel(List<Song> songs, bool hoverMarquee, double panelH) {
    return _BoardPanel(
      title: '热歌榜',
      // 2026-12-30 用户定稿：副标题只写「【推荐】平台热榜」，不写"前 5 首 / 共 10 首"
      // —— 列了几首眼睛看得见，数字留给页内；「【推荐】」标签保留（表示该榜是
      // 插件推荐的榜单，而非编辑精选）。
      subtitle: _feedReady
          ? '【推荐】${_boardPlatformLabel(_feed!.hotBoard?.sourceName)}热榜'
          : '各源热歌聚合 · 接入音源后显示真实榜单',
      // 左侧大图也按天轮换（用户 2026-12-30 定稿），图上的「热歌榜」由
      // `_BoardCover` 的固定文字层负责，所以图怎么换都不会和张号脱节。
      coverUrls: _hotCover == null ? const <String>[] : <String>[_hotCover!],
      titleArtAsset: _kBoardTitleHotAsset,
      // 130 宽：热歌榜图高 51.4，墨迹主体底在图片底上方 6.6，主体底距卡底 21 → 14.4
      titleArtBottom: 14.4,
      songs: songs,
      board: _feed?.hotBoard,
      height: panelH,
      headerHeight: _panelHeaderHeight,
      maxRows: _panelRows,
      hoverMarquee: hoverMarquee,
      emptyHint: '等音源就绪后拉真实榜单',
      onMore: () =>
          _openCatalog(tab: 0, title: '热歌榜', rankKey: _feed?.hotBucketKey),
      onPlayAt: (i) => _playFromRow(songs, i),
      onPlayAll: songs.isEmpty ? null : () => _playFromRow(songs, 0),
      onOpenBoard: _feed?.hotBoard == null
          ? null
          : () => _openSheet(_feed!.hotBoard!, heroCover: _hotCover),
    );
  }

  Widget _newPanel(List<Song> songs, bool hoverMarquee, double panelH) {
    return _BoardPanel(
      title: '新歌榜',
      // 口径同热歌榜：只留「【推荐】平台新歌」。
      subtitle: _feedReady
          ? '【推荐】${_boardPlatformLabel(_feed!.newBoard?.sourceName)}新歌'
          : '最新上架',
      coverUrls: _newCover == null ? const <String>[] : <String>[_newCover!],
      titleArtAsset: _kBoardTitleNewAsset,
      // 130 宽：新歌榜图高 69.5，墨迹主体底在图片底上方 20.6，主体底距卡底 21 → 0.4
      // （bottom 只有 0.4，靠 ClipRRect 把「榜」右下撇的下探笔画裁在卡角上）
      titleArtBottom: 0.4,
      songs: songs,
      board: _feed?.newBoard,
      height: panelH,
      headerHeight: _panelHeaderHeight,
      maxRows: _panelRows,
      hoverMarquee: hoverMarquee,
      emptyHint: '等音源就绪后拉真实榜单',
      onMore: () =>
          _openCatalog(tab: 0, title: '新歌榜', rankKey: _feed?.newBucketKey),
      onPlayAt: (i) => _playFromRow(songs, i),
      onPlayAll: songs.isEmpty ? null : () => _playFromRow(songs, 0),
      onOpenBoard: _feed?.newBoard == null
          ? null
          : () => _openSheet(_feed!.newBoard!, heroCover: _newCover),
    );
  }
}

// ==================================================================== 可播卡

class _PlayCardData {
  const _PlayCardData({
    required this.icon,
    required this.label,
    required this.title,
    required this.caption,
    required this.colors,
    this.coverUrls = const <String>[],
    required this.onTap,
    required this.onPlay,
  });

  final IconData icon;

  /// 左上角小标签（简称），避免和底部大标题重复。
  final String label;

  final String title;
  final String caption;

  /// 卡面兜底色。拼贴图没取到（无封面 / 全部加载失败）时退回这组渐变，
  /// 保证卡片永远不是一块空白。
  final List<Color> colors;

  /// 卡面拼贴用的封面 URL（1–4 张）。
  ///
  /// 2026-12-30（甲）：三张播放卡原来是纯色渐变，和下面热歌榜/新歌榜的
  /// 真实封面放在一起显得"廉价"。改成用**该卡将要播放的那批内容的封面**
  /// 拼成一条竖条墙，再压一层同色相的暗罩统一色调 —— 卡的语义没变，
  /// 只是卡面从"色块"变成"内容的取样"。
  final List<String> coverUrls;

  /// 点卡身：进页面，**不**起播（用户 2026-12-29 定稿）。
  final VoidCallback onTap;

  /// 点右下角圆钮：直接把这张卡对应的列表压进队列开播。
  final VoidCallback onPlay;
}

class _PlayCardRow extends StatelessWidget {
  const _PlayCardRow({
    required this.cards,
    required this.height,
    required this.compact,
  });

  final List<_PlayCardData> cards;
  final double height;
  final bool compact;

  static const double _gap = LayoutSkeleton.gridGap;

  @override
  Widget build(BuildContext context) {
    // 紧凑档（内容区 < 600）：不压成窄条，改成横向滚动保比例。
    if (compact) {
      return SizedBox(
        height: height,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: cards.length,
          separatorBuilder: (_, _) => const SizedBox(width: _gap),
          itemBuilder: (_, i) =>
              SizedBox(width: 264, child: _PlayCard(data: cards[i])),
        ),
      );
    }

    // 用 Expanded 等分，宽度由父容器决定，永不横向溢出。
    return SizedBox(
      height: height,
      child: Row(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(width: _gap),
            Expanded(child: _PlayCard(data: cards[i])),
          ],
        ],
      ),
    );
  }
}

class _PlayCard extends StatefulWidget {
  const _PlayCard({required this.data});

  final _PlayCardData data;

  @override
  State<_PlayCard> createState() => _PlayCardState();
}

class _PlayCardState extends State<_PlayCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final card = Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: data.onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _PlayCardBackdrop(colors: data.colors, coverUrls: data.coverUrls),
            // 卡面自己也要吃光：这张图的左上角有和外壳同一条斜向光，
            // 上沿有一道软光带。少了这两笔，三张封面卡就是三块「贴上去的
            // 照片」，和下面榜单大卡的玻璃完全不是一种材质——用户这次抓的
            // 就是这个断层。全部 IgnorePointer，不抢命中区。
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0x1FFFFFFF), Color(0x0DFFFFFF), Color(0x00FFFFFF)],
                    stops: [0, .34, .72],
                  ),
                ),
              ),
            ),
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x30FFFFFF), Color(0x0FFFFFFF), Color(0x00FFFFFF)],
                    stops: [0, .16, .30],
                  ),
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0x8A000000)],
                  stops: [0.42, 1],
                ),
              ),
            ),
            Padding(
              // 右侧多留 52：右下角那颗圆钮（视觉 34 + 右边距 10）会盖住底部
              // 两行文字，熟歌卡那行「从 N 首收藏里抽几首 · 扩到 30 首」曾被压住。
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                52,
                AppSpacing.lg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(data.icon, size: 15, color: const Color(0xFFF2F4F7)),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        data.label,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.2,
                          color: Color(0xFFE8EBF0),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    data.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    data.caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      color: Color(0xCCFFFFFF),
                    ),
                  ),
                ],
              ),
            ),
            // 圆钮独立命中区（44×44，视觉 34），点它才直接开播；
            // 外层 InkWell 的 onTap 只负责「进页面」，两者靠手势竞技场自动分开。
            Positioned(
              right: 10,
              bottom: 8,
              child: _RoundPlayButton(size: 34, onTap: data.onPlay),
            ),
          ],
        ),
      ),
    );

    // 批 5：卡背后的主光场撤掉了——光场上移到整窗底色层（CanvasBackdrop），
    // 一处光源照亮整块玻璃，不再只围着一张卡、也不会在导航栏边界被切断。
    // 卡自己只保留 2px 悬停抬起。
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: _hovered ? -2 : 0),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        builder: (context, dy, child) =>
            Transform.translate(offset: Offset(0, dy), child: child),
        // 卡外面套一层同款玻璃：棱线（左上亮、右下归零）、上沿软光、
        // 上左受光全部和外壳、榜单大卡一模一样，三张封面卡才落在同一套材料里。
        child: GlassSurface(
          radius: AppRadius.lg,
          weight: GlassWeight.card,
          child: card,
        ),
      ),
    );
  }
}

// ================================================ 播放卡卡面（单图铺满 + 暗罩）

/// 三张播放卡的卡面。
///
/// 2026-12-30 二次调整（用户口径）：**单张封面铺满**，不做多图拼接。
/// 拼接版有两个硬毛病：① 多图在卡里会被切成各自一条，像"相册缩略"，
/// 比不上单图满铺的那种"一张剧照"的味道；② 横向 `Row` 里的 `Image` 只受
/// `Expanded` 约束宽度、不吃高度，图按自身比例摆放，卡上下就会露出兜底
/// 渐变色条（用户看到的那圈廉价色边就是这个）。所以这里直接
/// `Positioned.fill` + `BoxFit.cover`，保证图真的铺满整张卡。
///
/// 层次：兜底渐变（图没下完/挂了时不白闪）→ 单图铺满 →
/// 卡主色相的薄暗罩（alpha .30，统一三张卡的调子）→
/// 卡片自身那层自上而下的黑罩（负责白色文字可读性）。
class _PlayCardBackdrop extends StatelessWidget {
  const _PlayCardBackdrop({required this.colors, required this.coverUrls});

  final List<Color> colors;
  final List<String> coverUrls;

  @override
  Widget build(BuildContext context) {
    String? url;
    for (final raw in coverUrls) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      url = trimmed;
      break;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
          ),
        ),
        if (url != null)
          Positioned.fill(
            child: Image.network(
              url,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.low,
              // 封面挂了不能把整张卡变成灰块，露出下面的兜底渐变即可。
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        if (url != null)
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.first.withValues(alpha: .30),
              ),
            ),
          ),
      ],
    );
  }
}

// ============================================================ 榜单大卡（并排两张）

/// 榜单大卡的毛笔书法字标题素材（透明 PNG）。
///
/// 来源：用户 2026-12-30 用千问生成的「热歌榜 / 新歌榜」书法字（同一套笔迹），
/// 抹掉右下「AI生成」水印后按亮度抠成透明层，再缩到 390 宽（显示 130 的 3x）。
/// 为什么不直接把 2048 原图打进包：两张原图各 3 MB 级，缩到 390 后每张 34 KB。
const String _kBoardTitleHotAsset =
    'lib/assets/board_title/board_title_hot.png';
const String _kBoardTitleNewAsset =
    'lib/assets/board_title/board_title_new.png';

/// 书法字标题在封面上的显示宽度（用户 2026-12-31 定稿 130）。
///
/// 定档过程：150（线稿 A 版）→ 136（按用户红框换算）→ 130（用户最终选）。
/// 130 是新歌榜还能看出飞白的下限，再小就只剩毛笔剪影。
const double _kBoardTitleWidth = 130;

/// 首页热歌榜 / 新歌榜的大卡（用户 2026-12-29 定稿的形态）。
///
/// 左边：榜单封面（撑满卡高的正方形）+ 右下角圆形播放钮；
/// 右边：**单列** 5 首，「序号 · 歌名 · 歌手」三段式，歌手永远右对齐。
///
/// 为什么是单列 5 首而不是两列 10 首：卡宽 512 固定、封面吃掉 214 之后，
/// 右侧列表区只剩 258；分两列时每列歌名只有约 10 个字，中文歌名必被截断，
/// 而且右侧中部会空出一整片。单列 5 首时歌名有约 15 个字、行高 42.8，
/// 宽屏多出来的宽度全加给歌名，观感是「越宽越松」而不是「越宽越空」。
class _BoardPanel extends StatelessWidget {
  const _BoardPanel({
    required this.title,
    required this.subtitle,
    required this.songs,
    required this.height,
    required this.headerHeight,
    required this.maxRows,
    required this.hoverMarquee,
    required this.emptyHint,
    required this.onMore,
    required this.onPlayAt,
    this.coverUrls = const <String>[],
    this.titleArtAsset,
    this.titleArtBottom = 0,
    this.board,
    this.onOpenBoard,
    this.onPlayAll,
  });

  final String title;
  final String subtitle;
  final List<Song> songs;

  /// 左侧大图按天轮换用的封面（0–1 张；空则退到榜单海报）。
  final List<String> coverUrls;

  /// 封面左下角的书法字标（透明 PNG，按 [_kBoardTitleWidth] 显示）。
  /// 为 null 时退回原来的 20px 白字标题。
  final String? titleArtAsset;

  /// 书法字「墨迹主体底」距封面底的距离。
  ///
  /// 两张字的图片外框高度差 37%（390 宽下 154 高 vs 208 高），但**墨迹主体高只差
  /// 3%**——新歌榜的「新」长竖、「榜」右下撇向下探得很深，把外框撑高了。所以只能
  /// 按宽度对齐、按主体底定位：热歌榜 14.4、新歌榜 0.4。这两个数不是手调的，是由
  /// 主体带（热 109..633 / 新 189..698，1836×726 / 1857×992 原图坐标）换算而来，
  /// 以后改 [_kBoardTitleWidth] 必须一起重算。
  final double titleArtBottom;

  final CatalogItem? board;
  final double height;
  final double headerHeight;

  /// 右侧最多摆几行（多出来的点「查看全部」进榜单页看）。
  final int maxRows;

  /// 歌名是否用「只有被截断才 hover 平移」的展示口径（桌面端开）。
  final bool hoverMarquee;

  final String emptyHint;
  final VoidCallback onMore;
  final void Function(int index) onPlayAt;

  /// 点封面进榜单详情；榜单对象还没有时为 null（这时点封面等同播放全部）。
  final VoidCallback? onOpenBoard;
  final VoidCallback? onPlayAll;

  static const double _pad = 12;
  static const double _coverGap = 16;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = songs.take(maxRows).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: headerHeight,
          child: _PanelHeader(title: title, subtitle: subtitle, onMore: onMore),
        ),
        HoverLift(
          builder: (context, hovered) => Container(
            height: height,
            padding: const EdgeInsets.all(_pad),
            decoration: glassCardDecoration(
              context,
              hovered: hovered,
              radius: AppRadius.lg,
            ),
            child: LayoutBuilder(
              builder: (context, panelBox) {
                // 左侧封面按卡高走（高 = 宽），但必须给右侧歌单列留够位置：
                // 矮窗口下卡变高后「高即宽」会把文字列挤成 0（1024 实测只剩序号）。
                final coverW = (height - _pad * 2)
                    .clamp(96.0, (panelBox.maxWidth - 176).clamp(96.0, 999.0))
                    .toDouble();
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: coverW,
                      child: _BoardCover(
                        title: title,
                        coverUrls: coverUrls,
                        fallbackCoverUrl: board?.collection.coverUrl,
                        titleArtAsset: titleArtAsset,
                        titleArtBottom: titleArtBottom,
                        onTap: onOpenBoard ?? onPlayAll,
                        onPlay: onPlayAll,
                      ),
                    ),
                    const SizedBox(width: _coverGap),
                    Expanded(
                      child: rows.isEmpty
                          ? Center(
                              child: Text(
                                emptyHint,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.5,
                                  color: scheme.onSurfaceVariant.withValues(
                                    alpha: .75,
                                  ),
                                ),
                              ),
                            )
                          : Column(
                              children: [
                                for (var i = 0; i < rows.length; i++)
                                  Expanded(
                                    child: _BoardSongRow(
                                      number: i + 1,
                                      title: rows[i].title,
                                      artist: rows[i].artist,
                                      songHash: rows[i].hash,
                                      hoverMarquee: hoverMarquee,
                                      onTap: () => onPlayAt(i),
                                    ),
                                  ),
                              ],
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// 大卡标题行：标题 + 副标题 + 「查看全部 ›」，高度与大卡上方的模块行一致。
class _PanelHeader extends StatelessWidget {
  const _PanelHeader({
    required this.title,
    required this.subtitle,
    required this.onMore,
  });

  final String title;
  final String subtitle;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 28,
          child: Row(
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .2,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton(
                onPressed: onMore,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                  ),
                  minimumSize: const Size(0, 24),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: scheme.onSurfaceVariant,
                  textStyle: const TextStyle(fontSize: 11),
                ),
                child: const Text('查看全部 ›'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}

/// 大卡左侧封面：点封面进榜单，右下角圆钮直接播整张榜单。
///
/// 2026-12-30 用户定稿：这张图也**按天轮换**（不再是插件给的那张官方海报），
/// 靠"遮罩 + 顶层固定白字"保证图怎么换都读得懂是哪张榜。四层从下往上：
///
/// 1. 兜底（轮换池空且有榜单海报时用海报，都没有就用渐变）；
/// 2. 轮换图铺满整卡；
/// 3. **灰罩**（黑色 alpha .34，全幅）把背景压成一个"氛围"，不抢字；
/// 4. **固定白字**（20px w700，左下角）+ 底部渐变（给右下圆钮垫底）。
class _BoardCover extends StatelessWidget {
  const _BoardCover({
    required this.title,
    required this.coverUrls,
    required this.fallbackCoverUrl,
    required this.onTap,
    required this.onPlay,
    this.titleArtAsset,
    this.titleArtBottom = 0,
  });

  final String title;

  /// 左下角书法字标（透明 PNG）；为 null 时用 20px 白字。
  final String? titleArtAsset;

  /// 书法字墨迹主体底距封面底的距离（见 [_BoardPanel.titleArtBottom]）。
  final double titleArtBottom;

  /// 按天轮换取出的封面（1 张；空表示今天没取到，退到 [fallbackCoverUrl]）。
  final List<String> coverUrls;

  /// 轮换池空时的硬兜底：插件给的榜单海报。
  final String? fallbackCoverUrl;

  final VoidCallback? onTap;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    String? cover;
    for (final raw in coverUrls) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      cover = trimmed;
      break;
    }
    final poster = fallbackCoverUrl?.trim();
    final image = cover ?? (poster?.isEmpty ?? true ? null : poster);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (image == null)
            _fallback(scheme)
          else
            Positioned.fill(
              child: Image.network(
                image,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.low,
                errorBuilder: (_, _, _) => _fallback(scheme),
              ),
            ),
          // 灰罩：把任意一张背景图压成同一个调子，下面的白字才有对比度。
          // 用黑色而不是白色——浅色主题下白罩会让文字发飘。
          if (image != null)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .34),
                ),
              ),
            ),
          // 底部再压暗一层，右下角播放钮在任何封面上都看得清。
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.center,
                end: Alignment.bottomCenter,
                colors: [Color(0x00000000), Color(0x66000000)],
              ),
            ),
          ),
          // 固定字标层：图怎么轮换，这一层都不动。
          // 2026-12-31 用户定稿：热/新两张换成千问的毛笔书法字，宽 130、左边 11，
          // 竖向按「墨迹主体底」距卡底 21 定位（不是按图片底），所以两榜的 bottom
          // 值不同，靠 titleArtBottom 传进来。
          if (titleArtAsset != null)
            Positioned(
              left: 11,
              bottom: titleArtBottom,
              width: _kBoardTitleWidth,
              child: Image.asset(
                titleArtAsset!,
                fit: BoxFit.fitWidth,
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
                // 字是纯白的透明层，压在同一张按天轮换的图上，缩放到 130 宽时
                // 需要一点柔化，否则飞白的硬边会出锯齿。
                gaplessPlayback: true,
              ),
            )
          else
            Positioned(
              left: 12,
              right: 52,
              bottom: 12,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 20,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .5,
                  color: Colors.white,
                  shadows: [Shadow(color: Color(0x66000000), blurRadius: 6)],
                ),
              ),
            ),
          Positioned.fill(
            child: Material(
              color: Colors.transparent,
              child: InkWell(onTap: onTap),
            ),
          ),
          if (onPlay != null)
            Positioned(
              right: 2,
              bottom: 2,
              child: _RoundPlayButton(size: 34, onTap: onPlay!),
            ),
        ],
      ),
    );
  }

  Widget _fallback(ColorScheme scheme) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.onSurface.withValues(alpha: .18),
            scheme.onSurface.withValues(alpha: .07),
          ],
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '榜',
              style: TextStyle(
                fontSize: 56,
                height: 1,
                fontWeight: FontWeight.w800,
                color: scheme.onSurfaceVariant.withValues(alpha: .38),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              title,
              style: TextStyle(
                fontSize: 11,
                height: 1.2,
                color: scheme.onSurfaceVariant.withValues(alpha: .55),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 大卡右侧的一首歌：序号（右对齐小字）+ 歌名（占用剩余宽度）+ 歌手（贴右，最多 40%）。
class _BoardSongRow extends StatefulWidget {
  const _BoardSongRow({
    required this.number,
    required this.title,
    required this.artist,
    required this.songHash,
    required this.hoverMarquee,
    required this.onTap,
  });

  final int number;
  final String title;
  final String artist;

  /// 选中态标识（`song.hash`），桌面双击模式下单击只高亮这一行。
  final String songHash;
  final bool hoverMarquee;
  final VoidCallback onTap;

  @override
  State<_BoardSongRow> createState() => _BoardSongRowState();
}

class _BoardSongRowState extends State<_BoardSongRow> {
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    SongSelection.instance.addListener(_onSelectionChanged);
  }

  @override
  void dispose() {
    SongSelection.instance.removeListener(_onSelectionChanged);
    super.dispose();
  }

  void _onSelectionChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final top3 = widget.number <= 3;
    final selected = SongSelection.instance.isSelected(widget.songHash);
    final titleStyle = TextStyle(
      fontSize: 12.5,
      height: 1.2,
      fontWeight: top3 ? FontWeight.w700 : FontWeight.w600,
      color: scheme.onSurface,
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: PlayTapArea(
        onPlay: widget.onTap,
        songHash: widget.songHash,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final artistMax = constraints.maxWidth * .40;
            return Container(
              margin: const EdgeInsets.symmetric(vertical: 1),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: selected
                    ? scheme.onSurface.withValues(alpha: .06)
                    : (_hovered
                          ? scheme.onSurface.withValues(alpha: .04)
                          : Colors.transparent),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: Text(
                      '${widget.number}',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1,
                        fontWeight: FontWeight.w800,
                        color: scheme.onSurface.withValues(
                          alpha: top3 ? .62 : .34,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: MarqueeText(
                      text: widget.title,
                      style: titleStyle,
                      hoverTriggered: widget.hoverMarquee,
                      velocity: 22,
                      pauseDuration: const Duration(milliseconds: 800),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: artistMax),
                    child: Text(
                      widget.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.2,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 圆形播放钮：视觉 34/32，命中区固定 44×44（线稿要求点得着）。
class _RoundPlayButton extends StatelessWidget {
  const _RoundPlayButton({required this.onTap, this.size = 32});

  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Center(
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: const Color(0xF5FFFFFF),
                shape: BoxShape.circle,
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 8,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Icon(
                Icons.play_arrow_rounded,
                size: size * .58,
                color: const Color(0xFF14151A),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ==================================================================== 模块行

/// 一个内容模块：标题行 + 一行**横向可滑**的卡片。
///
/// 卡片固定边长，超出容器就横向滚动；翻页箭头在标题行右侧，
/// 只在还能往那一侧滑时点亮，不遮挡卡片内容。
class _ModuleRow extends StatefulWidget {
  const _ModuleRow({
    required this.title,
    required this.subtitle,
    required this.cardSize,
    required this.textHeight,
    required this.count,
    required this.onMore,
    this.items = const <_RowItem>[],
    this.dense = false,
  });

  final String title;
  final String subtitle;
  final double cardSize;
  final double textHeight;

  /// 没有真实内容时摆多少个占位卡。
  final int count;

  /// 真实内容；为空就退回占位卡（音源没就绪/没有榜单时）。
  final List<_RowItem> items;

  final VoidCallback onMore;

  /// 半栏模块用紧凑版标题。
  final bool dense;

  @override
  State<_ModuleRow> createState() => _ModuleRowState();
}

class _ModuleRowState extends State<_ModuleRow> {
  final ScrollController _controller = ScrollController();

  static const double _cardGap = 12;

  @override
  void initState() {
    super.initState();
    // 首帧后重建一次，让箭头按真实的 maxScrollExtent 决定亮/灭。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _page(int direction) {
    if (!_controller.hasClients) return;
    final position = _controller.position;
    if (position.maxScrollExtent <= 0) return;
    // 步长取整张卡（含间距），翻页后卡片始终对齐，不会停在半张上。
    final step = (widget.cardSize + _cardGap) * 2;
    final target = (_controller.offset + direction * step).clamp(
      0.0,
      position.maxScrollExtent,
    );
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  bool get _canLeft => _controller.hasClients && _controller.offset > 2;

  bool get _canRight =>
      !_controller.hasClients ||
      _controller.offset < _controller.position.maxScrollExtent - 2;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final titleStyle = TextStyle(
      fontSize: widget.dense ? 15 : 17,
      height: 1.2,
      fontWeight: FontWeight.w700,
      letterSpacing: .2,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 28,
          child: Row(
            children: [
              Text(widget.title, style: titleStyle),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  widget.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              ListenableBuilder(
                listenable: _controller,
                builder: (context, _) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _PageArrow(
                        icon: Icons.chevron_left_rounded,
                        enabled: _canLeft,
                        onTap: () => _page(-1),
                      ),
                      const SizedBox(width: 2),
                      _PageArrow(
                        icon: Icons.chevron_right_rounded,
                        enabled: _canRight,
                        onTap: () => _page(1),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      TextButton(
                        onPressed: widget.onMore,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                          ),
                          minimumSize: const Size(0, 24),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: scheme.onSurfaceVariant,
                          textStyle: const TextStyle(fontSize: 11),
                        ),
                        child: const Text('查看全部 ›'),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: widget.cardSize + widget.textHeight,
          child: ListView.separated(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: widget.items.isEmpty
                ? widget.count
                : widget.items.length,
            separatorBuilder: (_, _) => const SizedBox(width: _cardGap),
            itemBuilder: (context, i) {
              if (widget.items.isEmpty) {
                return SizedBox(
                  width: widget.cardSize,
                  child: _ModuleCard(seed: i, textHeight: widget.textHeight),
                );
              }
              return SizedBox(
                width: widget.cardSize,
                child: _FeedCard(
                  item: widget.items[i],
                  textHeight: widget.textHeight,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _PageArrow extends StatelessWidget {
  const _PageArrow({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 22,
      height: 22,
      child: Material(
        color: enabled ? scheme.surfaceContainerHighest : Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: enabled ? onTap : null,
          child: Icon(
            icon,
            size: 16,
            color: enabled
                ? scheme.onSurfaceVariant
                : scheme.onSurfaceVariant.withValues(alpha: .28),
          ),
        ),
      ),
    );
  }
}

/// 一行里的一张真实卡：歌曲（封面 + 歌名）或歌单（封面 + 歌单名）。
class _RowItem {
  const _RowItem({
    required this.title,
    required this.coverUrl,
    required this.onTap,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final String? coverUrl;

  final VoidCallback onTap;
}

/// 真实内容的卡片：封面方图 + 一行标题。
///
/// 高度和占位卡严格一致（`cardSize + textHeight`），所以占位换真实内容时
/// 版面一格都不动。
class _FeedCard extends StatelessWidget {
  const _FeedCard({required this.item, required this.textHeight});

  final _RowItem item;
  final double textHeight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cover = item.coverUrl?.trim();
    return HoverLift(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: item.onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: (cover == null || cover.isEmpty)
                    ? _coverFallback(scheme)
                    : Image.network(
                        cover,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => _coverFallback(scheme),
                      ),
              ),
            ),
            SizedBox(
              height: textHeight,
              child: Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _coverFallback(ColorScheme scheme) {
    return DecoratedBox(
      decoration: BoxDecoration(color: scheme.onSurface.withValues(alpha: .06)),
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          size: 20,
          color: scheme.onSurfaceVariant.withValues(alpha: .55),
        ),
      ),
    );
  }
}

/// 接入前的占位封面：灰阶渐变 + 音符。
class _ModuleCard extends StatelessWidget {
  const _ModuleCard({required this.seed, required this.textHeight});

  final int seed;
  final double textHeight;

  static const List<List<Color>> _gradients = [
    [Color(0xFF3A3F49), Color(0xFF23272E)],
    [Color(0xFF44403A), Color(0xFF2A2723)],
    [Color(0xFF363F42), Color(0xFF21282B)],
    [Color(0xFF3F3A45), Color(0xFF26232B)],
    [Color(0xFF3C4148), Color(0xFF24282D)],
    [Color(0xFF3B3A3E), Color(0xFF252426)],
  ];

  @override
  Widget build(BuildContext context) {
    final colors = _gradients[seed % _gradients.length];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.md),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors,
              ),
            ),
            child: const Center(
              child: Icon(
                Icons.music_note_rounded,
                size: 20,
                color: Color(0x38FFFFFF),
              ),
            ),
          ),
        ),
        SizedBox(
          height: textHeight,
          child: const Padding(
            padding: EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              '待接入',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                color: Color(0xFF9AA0AC),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
