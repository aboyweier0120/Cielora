/// MusicFree 插件音源：把 MusicFree 协议映射到 Cielora 的 [MusicSource]。
///
/// 协议侧只需要实现 `search` / `getMediaSource` / `getLyric` 三个方法就能播放，
/// 榜单、歌单、歌手页（`getTopLists` / `getTopListDetail` / `getPlaylistInfo` /
/// `getArtistWorks`）在 M1-4 接着接，这里先把主干跑通。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../music_source.dart';
import '../platform_keys.dart';
import '../plugin_host/plugin_host.dart';
import '../plugin_manifest.dart';
import '../source_collection.dart';
import '../track_ref.dart';
import 'musicfree_models.dart';

class MusicFreeSource extends MusicSource {
  MusicFreeSource({
    required this.manifest,
    required String script,
    this.scriptUrl,
    required String storageRoot,
    this.onLog,
    this.timeout = const Duration(seconds: 20),
  }) : _script = script,
       _storageRoot = storageRoot;

  final PluginManifest manifest;

  /// 插件源码。为空时按 [scriptUrl] 现场下载。
  String _script;

  final String? scriptUrl;

  /// 插件私有存储的根目录（每个插件一个 JSON 文件）。
  final String _storageRoot;

  final void Function(String level, String message)? onLog;

  /// 单次调用的超时；超时即 kill 该插件的 isolate。
  final Duration timeout;

  PluginWorkerHandle? _handle;
  bool _ready = false;

  /// 跑起来之后从插件里读到的信息。
  String _name = '';
  String _version = '';
  String _author = '';
  String _platformRaw = '';
  Set<PlatformKey> _platforms = const <PlatformKey>{};
  Set<Quality> _qualities = const <Quality>{};

  /// 插件实际导出的函数名集合（决定榜单/推荐/歌手这些能力开关）。
  Set<String> _exported = const <String>{};

  /// 最近一次初始化失败的原因，供界面提示。
  String? lastError;

  @override
  String get id => manifest.id;

  @override
  String get name => _name.isNotEmpty ? _name : manifest.name;

  @override
  String get version => _version.isNotEmpty ? _version : manifest.version;

  @override
  String get author => _author.isNotEmpty ? _author : manifest.author;

  @override
  String get description => manifest.description;

  @override
  SourceType get type => SourceType.musicFree;

  @override
  Set<PlatformKey> get platforms => _platforms;

  @override
  Set<Quality> get qualities => _qualities;

  @override
  bool get isReady => _ready;

  /// 插件自报的原始平台串（bilibili 这类枚举装不下的值会在这里看到）。
  String get platformRaw => _platformRaw;

  @override
  Future<void> init() async {
    if (_ready) return;
    if (_script.trim().isEmpty) {
      final url = scriptUrl;
      if (url == null || url.trim().isEmpty) {
        throw SourceFailure(
          SourceFailureKind.notReady,
          '音源缺少脚本内容',
          sourceId: id,
        );
      }
      _script = await _downloadScript(url.trim());
    }
    final dir = Directory(
      '$_storageRoot${Platform.pathSeparator}plugin_storage',
    );
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final handle = PluginWorkerHandle(
      pluginId: id,
      source: _script,
      storagePath: PluginWorkerHandle.defaultStoragePath(_storageRoot, id),
      onLog: onLog,
    );
    _handle = handle;
    try {
      await handle.ensureStarted(timeout: timeout);
      final meta = await _readMetadata(handle);
      _name = (meta['name'] as String?)?.trim().isNotEmpty == true
          ? (meta['name'] as String).trim()
          : manifest.name;
      _version = (meta['version'] as String?) ?? manifest.version;
      _author = (meta['author'] as String?) ?? manifest.author;
      _platformRaw = (meta['platform'] as String?)?.trim() ?? '';
      final platform = platformForMf(_platformRaw);
      _platforms = <PlatformKey>{platform};
      _qualities = manifest.qualities.isNotEmpty
          ? manifest.qualities
          : const <Quality>{
              Quality.q128,
              Quality.q320,
              Quality.flac,
              Quality.flac24bit,
            };
      _ready = true;
      // 能力开关按「插件实际导出了哪些函数」判定：MusicFree 插件没实现
      // getTopLists 是常态（酷我听书就没有），协议层面声明支持不等于真有内容。
      try {
        _exported = (await probeExports()).toSet();
      } catch (_) {
        _exported = const <String>{};
      }
    } catch (error) {
      lastError = '$error';
      _ready = false;
      await handle.dispose();
      _handle = null;
      throw SourceFailure(
        SourceFailureKind.scriptError,
        '音源初始化失败：$lastError',
        sourceId: id,
      );
    }
  }

  Future<Map<String, dynamic>> _readMetadata(PluginWorkerHandle handle) async {
    const code =
        'JSON.stringify((function(){'
        'var e = globalThis.__pluginExports || {};'
        'return {'
        'name: e.name || "",'
        'platform: e.platform || "",'
        'version: e.version || "",'
        'author: e.author || "",'
        'srcUrl: e.srcUrl || ""'
        '};'
        '})())';
    try {
      final text = await handle.evalText(code);
      if (text == null || text.isEmpty) return const <String, dynamic>{};
      final decoded = jsonDecode(text);
      return decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : const <String, dynamic>{};
    } catch (_) {
      // 自述信息拿不到不影响播放，走清单兜底
      return const <String, dynamic>{};
    }
  }

  /// 调试专用：列出插件导出的方法名（真实插件探针用，不在 UI 路径上）。
  Future<List<String>> probeExports() async {
    final text = await _worker.evalText(
      'JSON.stringify(Object.keys(globalThis.__pluginExports || {}))',
    );
    if (text == null || text.isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(text);
      if (decoded is List) return decoded.map((e) => '$e').toList();
    } catch (_) {}
    return const <String>[];
  }

  /// 调试专用：在插件运行时里直接执行一段 JS 并把结果当字符串取回。
  Future<String> evalProbe(String code) async {
    final text = await _worker.evalText(code);
    return text ?? '';
  }

  /// 调试专用：跑一段可含 await 的 async 函数体（写在 body 里，用 return 返回），
  /// 由宿主轮询 __probeDone 取值。真实插件探针用它去试榜单/歌单/歌手接口。
  Future<String> evalProbeAsync(
    String body, {
    Duration wait = const Duration(seconds: 25),
  }) async {
    final handle = _worker;
    await handle.evalText('globalThis.__probeRun(${jsonEncode(body)})');
    final deadline = DateTime.now().add(wait);
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final done = await handle.evalText('String(globalThis.__probeDone)');
      if (done == 'true') {
        return await handle.evalText('globalThis.__probeValue') ?? '';
      }
    }
    return 'TIMEOUT';
  }

  /// 从 URL 下载插件源码（仅 init 时兜底用，正常路径是导入时就把源码存进清单）。
  Future<String> _downloadScript(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw SourceFailure(
        SourceFailureKind.network,
        '脚本地址必须是 http/https：$url',
        sourceId: id,
      );
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Cielora/0.1 (+https://github.com/aboyweier0120/cielora)',
      );
      final response = await request.close().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw SourceFailure(
          SourceFailureKind.network,
          '脚本下载失败：HTTP ${response.statusCode}',
          sourceId: id,
        );
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        builder.add(chunk);
        if (builder.length > 8 * 1024 * 1024) {
          throw SourceFailure(
            SourceFailureKind.network,
            '脚本超过 8MB，已中断',
            sourceId: id,
          );
        }
      }
      return utf8.decode(builder.takeBytes(), allowMalformed: true);
    } on SourceFailure {
      rethrow;
    } catch (error) {
      throw SourceFailure(
        SourceFailureKind.network,
        '脚本下载失败：$error',
        sourceId: id,
      );
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> dispose() async {
    _ready = false;
    await _handle?.dispose();
    _handle = null;
  }

  PluginWorkerHandle get _worker {
    final handle = _handle;
    if (handle == null || !_ready) {
      throw SourceFailure(SourceFailureKind.notReady, '音源尚未就绪', sourceId: id);
    }
    return handle;
  }

  /// 插件调用必须排队执行。
  ///
  /// 插件 isolate 同一时刻只跟踪一个调用 token：并发发两个请求，先进去的
  /// 那个回调回来时 token 已经被覆盖，结果被丢弃、Future 永远不完成
  /// （表现为界面一直转圈）。榜单页要同时取榜单和推荐分类，必须串行。
  Future<void> _callQueue = Future<void>.value();

  Future<Object?> _mfCall(
    String method, {
    List<Object?> args = const <Object?>[],
    Duration? timeout,
  }) {
    final task = _callQueue.then(
      (_) => _worker.call(method, args: args, timeout: timeout ?? this.timeout),
    );
    _callQueue = task.then<void>((_) {}, onError: (Object _) {});
    return task;
  }

  // ---------------------------------------------------------------- 搜索

  @override
  Future<SearchResult> search(
    PlatformKey platform,
    String keyword, {
    int page = 1,
    int limit = 30,
    SourceSearchScope scope = SourceSearchScope.song,
  }) async {
    // 集合类范围请走 searchCollections，这里只负责单曲。
    if (scope.isCollective) {
      return SearchResult(
        platform: platform,
        tracks: const <TrackRef>[],
        hasMore: false,
      );
    }
    try {
      final raw = await _mfCall(
        'search',
        args: <Object?>[keyword, page, scope.protocolType],
        timeout: timeout,
      );
      final parsed = parseMfSearchResult(
        raw,
        sourceId: id,
        fallbackQualities: _qualities,
        fallbackPlatform: _platformRaw,
      );
      return SearchResult(
        platform: platform,
        tracks: parsed.tracks,
        hasMore: parsed.hasMore,
      );
    } catch (error) {
      throw _asFailure(error, 'search');
    }
  }

  @override
  Future<List<SourceCollection>> searchCollections(
    SourceSearchScope scope,
    String keyword, {
    int page = 1,
  }) async {
    if (!scope.isCollective) return const <SourceCollection>[];
    try {
      final raw = await _mfCall(
        'search',
        args: <Object?>[keyword, page, scope.protocolType],
        timeout: timeout,
      );
      return parseMfCollections(
        raw,
        sourceId: id,
        kind: switch (scope) {
          SourceSearchScope.album => SourceCollectionKind.album,
          SourceSearchScope.artist => SourceCollectionKind.artist,
          _ => SourceCollectionKind.sheet,
        },
      );
    } catch (error) {
      throw _asFailure(error, 'search');
    }
  }

  // ---------------------------------------------------------------- 取链

  @override
  Future<ResolvedUrl> resolve(
    PlatformKey platform,
    TrackRef track,
    Quality quality,
  ) async {
    final item = mfItemFromTrack(track);
    try {
      final raw = await _mfCall(
        'getMediaSource',
        args: <Object?>[item, mfQualityFor(quality)],
        timeout: timeout,
      );
      final resolved = parseMfMediaSource(raw, quality);
      if (resolved == null) {
        throw SourceFailure(
          SourceFailureKind.noCopyright,
          '音源没有返回播放地址',
          sourceId: id,
        );
      }
      return resolved;
    } catch (error) {
      throw _asFailure(error, 'getMediaSource');
    }
  }

  // ---------------------------------------------------------------- 歌词

  @override
  Future<LyricPayload?> lyric(PlatformKey platform, TrackRef track) async {
    final item = mfItemFromTrack(track);
    try {
      final raw = await _mfCall(
        'getLyric',
        args: <Object?>[item, mfQualityFor(qualityForTrack(track))],
        timeout: timeout,
      );
      return parseMfLyric(raw);
    } catch (error) {
      // 歌词拿不到不该影响播放，安静返回 null 让上层换源
      if (error is SourceFailure) rethrow;
      return null;
    }
  }

  Quality qualityForTrack(TrackRef track) => track.bestQuality ?? Quality.q320;

  // ------------------------------------------------------------ 集合类能力

  @override
  bool get supportsTopLists =>
      _exported.contains('getTopLists') &&
      _exported.contains('getTopListDetail');

  @override
  bool get supportsRecommendSheets =>
      _exported.contains('getRecommendSheetTags') &&
      _exported.contains('getRecommendSheetsByTag');

  @override
  bool get supportsSheetInfo =>
      _exported.contains('getMusicSheetInfo') ||
      _exported.contains('getPlaylistInfo');

  @override
  bool get supportsArtistWorks => _exported.contains('getArtistWorks');

  @override
  bool get supportsAlbumInfo => _exported.contains('getAlbumInfo');

  @override
  Future<List<SourceCollectionGroup>> topLists() async {
    final raw = await _mfCall(
      'getTopLists',
      args: const <Object?>[],
      timeout: timeout,
    );
    return parseMfCollectionGroups(
      raw,
      sourceId: id,
      kind: SourceCollectionKind.topList,
    );
  }

  @override
  Future<TrackPage?> topListDetail(
    SourceCollection collection, {
    int page = 1,
  }) async {
    final raw = await _mfCall(
      'getTopListDetail',
      args: <Object?>[collection.raw, page],
      timeout: timeout,
    );
    return parseMfTrackPage(
      raw,
      sourceId: id,
      fallbackQualities: _qualities,
      fallbackPlatform: _platformRaw,
    );
  }

  @override
  Future<List<SourceCollectionGroup>> recommendSheetTags() async {
    final raw = await _mfCall(
      'getRecommendSheetTags',
      args: const <Object?>[],
      timeout: timeout,
    );
    final groups = parseMfCollectionGroups(
      raw,
      sourceId: id,
      kind: SourceCollectionKind.tag,
    );
    // pinned（每日推荐等）单独作为第一组，方便 UI 直接摆到最前面
    if (raw is Map) {
      final pinned = parseMfCollections(
        raw['pinned'],
        sourceId: id,
        kind: SourceCollectionKind.tag,
      );
      if (pinned.isNotEmpty) {
        return <SourceCollectionGroup>[
          SourceCollectionGroup(title: '置顶', items: pinned),
          ...groups,
        ];
      }
    }
    return groups;
  }

  @override
  Future<List<SourceCollection>> recommendSheets(
    SourceCollection? tag, {
    int page = 1,
  }) async {
    // 分类对象必须原样回传：酷我这类插件把自家的分类编号放在 `digest` 里，
    // 只发 {id, title} 会让插件认不出分类，直接返回空列表。
    final tagPayload = tag == null
        ? const <String, dynamic>{}
        : (tag.raw.isNotEmpty
              ? tag.raw
              : <String, dynamic>{'id': tag.id, 'title': tag.title});
    final raw = await _mfCall(
      'getRecommendSheetsByTag',
      args: <Object?>[tagPayload, page],
      timeout: timeout,
    );
    return parseMfCollections(
      raw,
      sourceId: id,
      kind: SourceCollectionKind.sheet,
    );
  }

  @override
  Future<TrackPage?> sheetInfo(
    SourceCollection collection, {
    int page = 1,
  }) async {
    Object? raw;
    try {
      raw = await _mfCall(
        'getMusicSheetInfo',
        args: <Object?>[collection.raw, page],
        timeout: timeout,
      );
    } catch (error) {
      // 有些插件只实现旧名字 getPlaylistInfo
      if (error is PluginHostException &&
          (error.message.contains('未实现方法') ||
              error.message.contains('is not a function'))) {
        raw = await _mfCall(
          'getPlaylistInfo',
          args: <Object?>[collection.raw, page],
          timeout: timeout,
        );
      } else {
        rethrow;
      }
    }
    return parseMfTrackPage(
      raw,
      sourceId: id,
      fallbackQualities: _qualities,
      fallbackPlatform: _platformRaw,
    );
  }

  @override
  Future<TrackPage?> artistWorks(
    SourceCollection artist, {
    String type = 'music',
    int page = 1,
  }) async {
    final raw = await _mfCall(
      'getArtistWorks',
      args: <Object?>[artist.raw, type, page],
      timeout: timeout,
    );
    return parseMfTrackPage(
      raw,
      sourceId: id,
      fallbackQualities: _qualities,
      fallbackPlatform: _platformRaw,
    );
  }

  @override
  Future<TrackPage?> albumInfo(SourceCollection album) async {
    final raw = await _mfCall(
      'getAlbumInfo',
      args: <Object?>[album.raw],
      timeout: timeout,
    );
    return parseMfTrackPage(
      raw,
      sourceId: id,
      fallbackQualities: _qualities,
      fallbackPlatform: _platformRaw,
    );
  }

  SourceFailure _asFailure(Object error, String method) {
    if (error is SourceFailure) return error;
    if (error is PluginHostException) {
      if (error.timedOut) {
        return SourceFailure(
          SourceFailureKind.timeout,
          error.message,
          sourceId: id,
        );
      }
      final message = error.message;
      if (message.contains('未实现方法') || message.contains('is not a function')) {
        return mfUnsupported(method, sourceId: id);
      }
      return SourceFailure(
        SourceFailureKind.scriptError,
        message,
        sourceId: id,
      );
    }
    if (error is TimeoutException) {
      return SourceFailure(SourceFailureKind.timeout, '音源响应超时', sourceId: id);
    }
    return SourceFailure(SourceFailureKind.unknown, '$error', sourceId: id);
  }
}
