import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/music_models.dart';
import '../services/log_service.dart';
import 'music_source.dart';
import 'lx/lx_source.dart';
import 'lx/lx_store.dart';
import 'platform_keys.dart';
import 'source_collection.dart';
import 'source_manager.dart';
import 'source_settings.dart';
import 'source_store.dart';
import 'track_ref.dart';

/// 全局音源运行时。
///
/// 应用里只有一份 [SourceManager]：音源管理页负责增删启停，搜索页与播放
/// 取链共用同一个实例，导入插件后立刻生效，不需要重启。
class SourceRuntime {
  SourceRuntime._();

  static SourceManager? _manager;
  static Future<SourceManager>? _pending;
  static LxSourceStore? _lxStore;

  /// 插件曲目与 [Song] 的映射：搜索结果创建 Song 时登记，播放取链时查回。
  static final Map<String, TrackRef> _tracks = <String, TrackRef>{};

  static SourceManager? get manager => _manager;

  /// 拿到运行时实例，首次调用时打开存储并加载全部启用插件。
  static Future<SourceManager> ensure() {
    final current = _manager;
    if (current != null) return Future<SourceManager>.value(current);
    return _pending ??= _open();
  }

  static Future<SourceManager> _open() async {
    final store = await SourceStore.open();
    LxSourceStore? lxStore;
    try {
      lxStore = await LxSourceStore.open();
    } catch (_) {
      lxStore = null;
    }
    _lxStore = lxStore;
    String? root;
    try {
      final support = await getApplicationSupportDirectory();
      root = '${support.path}${Platform.pathSeparator}plugins';
      final dir = Directory(root);
      if (!dir.existsSync()) dir.createSync(recursive: true);
    } catch (_) {
      // 拿不到应用目录时退回临时目录，插件存储不持久但不影响使用
      root = null;
    }
    final manager = SourceManager(
      store: store,
      lxStore: lxStore,
      pluginStorageRoot: root,
      onLog: (level, message) {
        LogService.instance.record(
          message,
          tag: 'source',
          level: switch (level) {
            'error' => LogLevel.error,
            'warn' || 'warning' => LogLevel.warning,
            'debug' => LogLevel.debug,
            _ => LogLevel.info,
          },
        );
      },
    );
    try {
      manager.applyRouting(await SourceRouting.open());
    } catch (_) {
      // 读不到偏好就按插件顺序兜底，不影响使用
    }
    await manager.reload();
    _manager = manager;
    return manager;
  }

  /// 插件列表变化后重新加载（导入、启用、排序、删除）。
  static Future<void> reload() async {
    final manager = _manager;
    if (manager == null) {
      await ensure();
      return;
    }
    await manager.reload();
  }

  static void rememberSong(String songId, TrackRef track) {
    _tracks[songId] = track;
  }

  static TrackRef? trackFor(Song song) {
    final cached = _tracks[song.id];
    if (cached != null) return cached;
    final parsed = trackFromSongId(song);
    if (parsed != null) _tracks[song.id] = parsed;
    return parsed;
  }

  /// 从 [Song.id] 反解插件曲目。
  ///
  /// 曲目映射表只在内存里，重启（以及恢复上次播放列表）后就是空的；
  /// 而 `Song.id` 本身带着 `plugin:<sourceId>:<platformKey>:<songId>`，
  /// 所以这里直接反解。否则恢复出来的插件歌曲会被当成酷狗曲目，
  /// 去请求早已删除的内置接口，直接报「未配置内置接口」。
  static TrackRef? trackFromSongId(Song song) {
    const prefix = 'plugin:';
    if (!song.id.startsWith(prefix)) return null;
    final parts = song.id.split(':');
    if (parts.length < 4) return null;
    final sourceId = parts[1];
    final platform = PlatformKey.tryParse(parts[2]);
    final songId = parts.sublist(3).join(':');
    if (sourceId.isEmpty || platform == null || songId.isEmpty) return null;
    return TrackRef(
      sourceId: sourceId,
      platform: platform,
      songId: songId,
      title: song.title,
      artist: song.artist,
      album: song.albumName,
      coverUrl: song.coverUrl,
      duration: song.duration,
    );
  }

  /// 把插件搜索结果转换成应用内统一的 [Song]。
  ///
  /// `hash` 填平台歌曲 id：插件曲目不再走酷狗 hash 取链，而是由
  /// [SourceRuntime.trackFor] 认出后交给对应插件解析。
  static List<Song> songsFrom(List<TrackRef> tracks) {
    final songs = <Song>[];
    for (final track in tracks) {
      final id =
          'plugin:${track.sourceId}:${track.platform.key}:${track.songId}';
      rememberSong(id, track);
      songs.add(
        Song(
          id: id,
          title: track.title,
          artist: track.artist,
          hash: track.songId,
          albumName: track.album,
          coverUrl: track.coverUrl,
          duration: track.duration,
          // 插件的 MusicItem 用 `_vip` 标记会员曲目：这类曲目插件自身取不到
          // 免费地址，界面上要提前告知，别让用户以为是播放器坏了。
          needsVip: _mfVipFlag(track),
        ),
      );
    }
    return songs;
  }

  static bool _mfVipFlag(TrackRef track) {
    final item = track.extra['mfItem'];
    if (item is! Map) return false;
    return item['_vip'] == true || item['vip'] == true;
  }

  /// 插件侧音质枚举与播放器音质档位的对应关系。
  static Quality qualityFor(AudioQuality quality) => switch (quality) {
    AudioQuality.standard => Quality.q128,
    AudioQuality.high => Quality.q320,
    AudioQuality.lossless => Quality.flac,
  };

  /// 用当前插件搜索，任何失败都抛给调用方决定是否回退其它通道。
  static Future<List<Song>> search(String keyword, {int limit = 30}) async {
    final manager = await ensure();
    final result = await manager.search(
      keyword,
      platforms: PlatformKey.priorityOrder.toSet(),
      limit: limit,
    );
    return songsFrom(result.tracks);
  }

  // ------------------------------------------------------------ 集合类浏览

  /// 指定音源的单曲搜索（搜索页用：选谁看谁）。
  static Future<List<Song>> searchInSource(
    String sourceId,
    String keyword, {
    int page = 1,
    int limit = 30,
  }) async {
    final manager = await ensure();
    final result = await manager.searchInSource(
      sourceId,
      keyword,
      page: page,
      limit: limit,
    );
    return songsFrom(result.tracks);
  }

  /// 指定音源的集合类搜索，统一返回可点的集合条目。
  static Future<List<SourceCollection>> searchCollectionsInSource(
    String sourceId,
    SourceSearchScope scope,
    String keyword, {
    int page = 1,
  }) async {
    final manager = await ensure();
    return manager.searchCollectionsInSource(
      sourceId,
      scope,
      keyword,
      page: page,
    );
  }

  /// 可做搜索的音源（已就绪的插件）。
  static Future<List<MusicSource>> searchableSources() async {
    final manager = await ensure();
    return manager.sources.where((s) => s.isReady).toList(growable: false);
  }

  /// 可浏览集合内容的插件列表（按插件优先级排好）。
  static Future<List<MusicSource>> catalogSources() async {
    final manager = await ensure();
    return manager.catalogSources;
  }

  /// 单个插件的榜单分组。
  static Future<List<SourceCollectionGroup>> topListsOf(
    MusicSource source,
  ) async {
    final manager = await ensure();
    return manager.topListsOfSource(source);
  }

  /// 单个插件的推荐分类分组。
  static Future<List<SourceCollectionGroup>> tagsOf(MusicSource source) async {
    final manager = await ensure();
    return manager.tagsOfSource(source);
  }

  /// 聚合榜单（供榜单/发现页使用）。
  static Future<List<SourceCollectionGroup>> topLists() async {
    final manager = await ensure();
    return manager.topLists();
  }

  /// 推荐分类（每日推荐、曲风等）。
  static Future<List<SourceCollectionGroup>> recommendSheetTags() async {
    final manager = await ensure();
    return manager.recommendSheetTags();
  }

  /// 某个推荐分类下的歌单。
  static Future<List<SourceCollection>> recommendSheets(
    SourceCollection tag,
  ) async {
    final manager = await ensure();
    return manager.recommendSheets(tag);
  }

  /// 取集合详情并转成应用内统一的 [Song] 列表。
  static Future<List<Song>> collectionSongs(
    SourceCollection collection, {
    int page = 1,
  }) async {
    final manager = await ensure();
    final detail = await manager.collectionDetail(collection, page: page);
    if (detail == null) return const <Song>[];
    return songsFrom(detail.tracks);
  }

  // ------------------------------------------------------- 洛雪取链源（LX）

  /// 已导入的 LX 脚本清单（顺序即兜底优先级）。
  static Future<List<LxScriptRecord>> lxScripts() async {
    await ensure();
    final store = _lxStore ??= await LxSourceStore.open();
    return store.load();
  }

  /// 导入一段 LX 脚本内容：导入后立刻生效。
  static Future<LxScriptRecord> importLxScript(
    String script, {
    String? sourceUrl,
  }) async {
    await ensure();
    final store = _lxStore ??= await LxSourceStore.open();
    final record = await store.import(script, sourceUrl: sourceUrl);
    await reload();
    return record;
  }

  static Future<void> removeLxScript(String id) async {
    await ensure();
    final store = _lxStore ??= await LxSourceStore.open();
    await store.remove(id);
    await reload();
  }

  static Future<void> setLxScriptEnabled(String id, bool enabled) async {
    await ensure();
    final store = _lxStore ??= await LxSourceStore.open();
    await store.setEnabled(id, enabled);
    await reload();
  }

  /// 当前真正跑起来、能兜底取链的 LX 源。
  static Future<List<LxSource>> activeLxSources() async {
    final manager = await ensure();
    return manager.lxSources;
  }

  /// 单独起一个实例探测脚本能力（设置页展示「支持哪些平台/音质」用）。
  ///
  /// 不复用运行中的实例：探测跑完就销毁，避免和播放链路抢同一个 isolate。
  static Future<LxSource> probeLxScript(LxScriptRecord record) async {
    await ensure();
    String? root;
    try {
      final support = await getApplicationSupportDirectory();
      root = '${support.path}${Platform.pathSeparator}plugins';
    } catch (_) {
      root = null;
    }
    final lx = LxSource(
      id: record.id,
      script: record.script,
      sourceUrl: record.sourceUrl,
      storagePath: LxSource.defaultStoragePath(
        root ?? Directory.systemTemp.path,
        record.id,
      ),
    );
    await lx.init();
    return lx;
  }

  /// 把音源侧异常翻译成一句能直接给用户看的话。
  static String describeError(Object error) {
    if (error is SourceFailure) {
      final detail = error.message.trim();
      return detail.isEmpty
          ? error.userMessage
          : '${error.userMessage}：$detail';
    }
    return '$error';
  }

  /// 集合详情原样返回（需要标题/封面等元信息时用）。
  static Future<TrackPage?> collectionPage(
    SourceCollection collection, {
    int page = 1,
  }) async {
    final manager = await ensure();
    return manager.collectionDetail(collection, page: page);
  }
}
