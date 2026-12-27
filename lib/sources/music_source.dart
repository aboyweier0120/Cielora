import 'platform_keys.dart';
import 'source_collection.dart';
import 'track_ref.dart';

/// 音源插件的实现类型。
enum SourceType {
  /// 洛雪兼容：`.js` 音源脚本，运行在 QuickJS 沙箱里。
  lxScript('lx_script', '洛雪脚本'),

  /// MusicFree 插件：`.js` 单文件 CommonJS 模块，提供搜索/榜单/歌单/歌手等完整能力。
  ///
  /// 是 Cielora 的主协议；洛雪脚本只用作取址与歌词封面兜底。
  musicFree('musicfree', 'MusicFree 插件');

  const SourceType(this.key, this.label);

  final String key;
  final String label;

  static SourceType? tryParse(Object? raw) {
    final text = raw?.toString().trim().toLowerCase();
    if (text == null || text.isEmpty) return null;
    for (final type in SourceType.values) {
      if (type.key == text) return type;
    }
    return null;
  }
}

/// 解析失败的原因分类。
///
/// 分类的意义在于给用户准确的提示：不能把所有失败都显示成「音源挂了」。
enum SourceFailureKind {
  /// 插件还没初始化完成。
  notReady,

  /// 插件不支持该平台。
  unsupportedPlatform,

  /// 插件不支持该音质。
  unsupportedQuality,

  /// 上游无版权 / 无资源。
  noCopyright,

  /// 搜索无结果。
  notFound,

  /// 网络错误。
  network,

  /// 超时。
  timeout,

  /// 脚本抛错。
  scriptError,

  /// 直链已过期。
  expired,

  /// 其它未知错误。
  unknown,
}

/// 音源侧的统一异常。
class SourceFailure implements Exception {
  const SourceFailure(this.kind, this.message, {this.sourceId});

  final SourceFailureKind kind;
  final String message;
  final String? sourceId;

  /// 给用户看的一句话说明。
  String get userMessage => switch (kind) {
    SourceFailureKind.notReady => '音源尚未就绪',
    SourceFailureKind.unsupportedPlatform => '该音源不支持此平台',
    SourceFailureKind.unsupportedQuality => '该音源无此音质',
    SourceFailureKind.noCopyright => '上游无版权或资源已下架',
    SourceFailureKind.notFound => '没有找到结果',
    SourceFailureKind.network => '网络请求失败',
    SourceFailureKind.timeout => '请求超时',
    SourceFailureKind.scriptError => '音源脚本执行出错',
    SourceFailureKind.expired => '播放地址已过期',
    SourceFailureKind.unknown => '未知错误',
  };

  @override
  String toString() =>
      'SourceFailure(${kind.name}${sourceId == null ? '' : ' @$sourceId'}): $message';
}

/// 搜索结果页。
class SearchResult {
  const SearchResult({
    required this.platform,
    required this.tracks,
    this.hasMore = false,
  });

  final PlatformKey platform;
  final List<TrackRef> tracks;
  final bool hasMore;

  static const SearchResult empty = SearchResult(
    platform: PlatformKey.local,
    tracks: <TrackRef>[],
  );
}

/// 歌单 / 榜单 / 专辑等曲目集合页。
class TrackPage {
  const TrackPage({
    required this.tracks,
    this.name,
    this.coverUrl,
    this.description,
    this.hasMore = false,
  });

  final List<TrackRef> tracks;
  final String? name;
  final String? coverUrl;
  final String? description;
  final bool hasMore;
}

/// 解析出来的播放地址。
class ResolvedUrl {
  const ResolvedUrl({
    required this.url,
    required this.quality,
    this.headers = const <String, String>{},
    this.mimeType,
  });

  final String url;
  final Quality quality;

  /// 取流时必须携带的请求头（部分平台需要 Referer / UA / Cookie）。
  final Map<String, String> headers;

  final String? mimeType;
}

/// 歌词载荷。原始文本由上层解析成 LRC / KRC 行。
class LyricPayload {
  const LyricPayload({this.lrc, this.krc, this.translation, this.roma});

  /// 标准 LRC 文本。
  final String? lrc;

  /// 逐字歌词（酷狗 KRC / QQ 音乐 QRC 等）。
  final String? krc;

  /// 翻译歌词（通常也是 LRC）。
  final String? translation;

  /// 罗马音（日语歌常见）。
  final String? roma;

  bool get isEmpty =>
      (lrc == null || lrc!.trim().isEmpty) &&
      (krc == null || krc!.trim().isEmpty);

  static const LyricPayload empty = LyricPayload();
}

/// 搜索范围。
///
/// MusicFree 插件的 `search(query, page, type)` 支持四种 type，
/// 但各家实现并不齐（汽水只有 `music`，QQ 全空），所以上层要按
/// 「这家有没有结果」而不是「协议允许不允许」来显示。
enum SourceSearchScope {
  song('music', '单曲'),
  album('album', '专辑'),
  artist('artist', '歌手'),
  sheet('sheet', '歌单');

  const SourceSearchScope(this.protocolType, this.label);

  /// 传给插件 `search` 的第三个参数。
  final String protocolType;
  final String label;

  bool get isCollective => this != SourceSearchScope.song;
}

/// 所有音源插件必须实现的统一接口。
///
/// 上层（[SourceManager]、播放器、UI）只依赖本接口，不关心背后是
/// 声明式 JSON 还是 QuickJS 脚本。
abstract class MusicSource {
  String get id;
  String get name;
  String get version;
  String get author;
  String get description;
  SourceType get type;

  /// 该音源支持的平台。
  Set<PlatformKey> get platforms;

  /// 该音源声明的音质档位。
  Set<Quality> get qualities;

  /// 是否支持读取他人歌单。
  bool get supportsPlaylist => false;

  /// 是否已就绪（脚本加载完成、声明校验通过）。
  bool get isReady;

  Future<void> init();

  Future<void> dispose();

  Future<SearchResult> search(
    PlatformKey platform,
    String keyword, {
    int page = 1,
    int limit = 30,
    SourceSearchScope scope = SourceSearchScope.song,
  });

  /// 集合类搜索（专辑 / 歌手 / 歌单）。插件没实现就返回空。
  Future<List<SourceCollection>> searchCollections(
    SourceSearchScope scope,
    String keyword, {
    int page = 1,
  }) async => const <SourceCollection>[];

  Future<ResolvedUrl> resolve(
    PlatformKey platform,
    TrackRef track,
    Quality quality,
  );

  Future<LyricPayload?> lyric(PlatformKey platform, TrackRef track);

  Future<TrackPage?> playlist(
    PlatformKey platform,
    String playlistId, {
    int page = 1,
  }) async => null;

  // ------------------------------------------------------------ 集合类能力
  //
  // 榜单 / 歌单 / 歌手 / 每日推荐都不是每款插件都有，所以全部做成「可选能力」：
  // 默认不支持，插件实现了才返回数据，UI 按能力显示入口。

  /// 是否支持榜单列表。
  bool get supportsTopLists => false;

  /// 榜单列表，按插件给的标题分组。
  Future<List<SourceCollectionGroup>> topLists() async =>
      const <SourceCollectionGroup>[];

  /// 某个榜单里的歌曲。
  Future<TrackPage?> topListDetail(
    SourceCollection collection, {
    int page = 1,
  }) async => null;

  /// 是否支持推荐歌单（含每日推荐）。
  bool get supportsRecommendSheets => false;

  /// 推荐歌单的分类标签（含「每日推荐」这类 pinned 项）。
  Future<List<SourceCollectionGroup>> recommendSheetTags() async =>
      const <SourceCollectionGroup>[];

  /// 某个分类下的推荐歌单；[tag] 为空表示不分类的默认推荐。
  Future<List<SourceCollection>> recommendSheets(
    SourceCollection? tag, {
    int page = 1,
  }) async => const <SourceCollection>[];

  /// 是否支持歌单详情。
  bool get supportsSheetInfo => false;

  /// 歌单 / 推荐歌单里的歌曲。
  Future<TrackPage?> sheetInfo(
    SourceCollection collection, {
    int page = 1,
  }) async => null;

  /// 是否支持歌手作品页。
  bool get supportsArtistWorks => false;

  /// 歌手页：作品类型 `music` / `album` / `sheet`。
  Future<TrackPage?> artistWorks(
    SourceCollection artist, {
    String type = 'music',
    int page = 1,
  }) async => null;

  /// 是否支持专辑详情。
  bool get supportsAlbumInfo => false;

  /// 专辑里的歌曲。
  Future<TrackPage?> albumInfo(SourceCollection album) async => null;
}
