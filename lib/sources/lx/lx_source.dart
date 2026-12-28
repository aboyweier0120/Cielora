import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../music_source.dart';
import '../platform_keys.dart';
import '../plugin_host/plugin_host.dart';
import '../track_ref.dart';

/// 洛雪（LX Music）自定义源的一个声明能力。
///
/// LX 脚本在 `send(EVENT_NAMES.inited, ...)` 里按平台上报：
/// `{ kw: { name, type: 'music', actions: ['musicUrl'], qualitys: [...] } }`。
/// 官方约定非 local 源只允许 `musicUrl` —— 也就是说它只负责「给地址」，
/// 不负责找歌，所以我们只把 `musicUrl` 当能力。
class LxDeclaredSource {
  LxDeclaredSource({
    required this.platform,
    required this.name,
    required this.qualities,
    required this.actions,
  });

  final PlatformKey platform;
  final String name;
  final Set<Quality> qualities;
  final Set<String> actions;

  bool get canResolveUrl => actions.contains('musicUrl');
}

/// 一个 LX 自定义源脚本的运行实例。
///
/// 与 [MusicSource] 的区别：LX 源不参与搜索、榜单、歌词，只做取址兜底，
/// 所以这里刻意不实现 [MusicSource] 那一整套接口，避免上层误把它当内容源。
class LxSource {
  LxSource({
    required this.id,
    required this.script,
    required this.storagePath,
    this.enabled = true,
    this.sourceUrl,
    this.onLog,
  });

  /// 稳定 id（`lx_` + 脚本地址或内容摘要，导入时算好）。
  final String id;

  /// 脚本原文。
  final String script;

  /// 脚本来源（用户粘贴的 URL，或本地文件名）。
  final String? sourceUrl;

  final String storagePath;
  final bool enabled;
  final void Function(String level, String message)? onLog;

  // ---- 从脚本头注释读到的自述信息（LX 脚本必须有这几行） ----
  String name = 'LX 音源';
  String version = '';
  String author = '';
  String homepage = '';
  String description = '';

  final Map<PlatformKey, LxDeclaredSource> declared =
      <PlatformKey, LxDeclaredSource>{};

  PluginWorkerHandle? _host;
  String? _initError;

  bool get isReady => _host != null && _host!.isRunning && declared.isNotEmpty;

  String? get initError => _initError;

  Set<PlatformKey> get platforms => declared.keys.toSet();

  /// 声明里所有平台音质的并集。
  Set<Quality> get qualities {
    final result = <Quality>{};
    for (final item in declared.values) {
      result.addAll(item.qualities);
    }
    return result;
  }

  /// 解析脚本头部的 `@name / @version / @author / @homepage / @description`。
  void readHeader() {
    for (final line in const LineSplitter().convert(script).take(40)) {
      final text = line.trim();
      if (!text.startsWith('*') && !text.startsWith('//')) {
        // 头注释一般是块注释，形如 ` * @name xxx`
        if (!text.startsWith('/*') &&
            text.isNotEmpty &&
            !text.startsWith('@')) {
          if (!text.contains('@name') &&
              !text.contains('@version') &&
              !text.contains('@author')) {
            break;
          }
        }
      }
      final name = _headerValue(text, 'name');
      if (name != null) this.name = name;
      final version = _headerValue(text, 'version');
      if (version != null) this.version = version;
      final author = _headerValue(text, 'author');
      if (author != null) this.author = author;
      final homepage = _headerValue(text, 'homepage');
      if (homepage != null) this.homepage = homepage;
      final description = _headerValue(text, 'description');
      if (description != null) this.description = description;
    }
  }

  static String? _headerValue(String line, String key) {
    final index = line.indexOf('@$key');
    if (index < 0) return null;
    var value = line.substring(index + key.length + 1).trim();
    if (value.startsWith(':')) value = value.substring(1).trim();
    return value.isEmpty ? null : value;
  }

  Future<void> init() async {
    readHeader();
    final host = PluginWorkerHandle(
      pluginId: id,
      source: script,
      storagePath: storagePath,
      mode: 'lx',
      onLog: onLog,
    );
    _host = host;
    try {
      await host.ensureStarted();
    } on PluginHostException catch (error) {
      _initError = error.message;
      _host = null;
      throw SourceFailure(
        SourceFailureKind.notReady,
        '这个 LX 脚本没跑起来：${error.message}',
        sourceId: id,
      );
    }
    final raw = host.lxInfo;
    if (raw != null) _parseInited(raw);
    if (declared.isEmpty) {
      _initError = '脚本没有声明任何可用平台';
      throw SourceFailure(
        SourceFailureKind.notReady,
        '这个 LX 脚本没有声明可用平台（sources 为空）',
        sourceId: id,
      );
    }
  }

  void _parseInited(String raw) {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final sources = decoded['sources'];
    if (sources is! Map) return;
    declared.clear();
    for (final entry in sources.entries) {
      final platform = PlatformKey.tryParse(entry.key);
      final value = entry.value;
      if (platform == null || value is! Map) continue;
      final actionsRaw = value['actions'];
      final actions = <String>{
        if (actionsRaw is Iterable)
          for (final item in actionsRaw) item.toString(),
      };
      declared[platform] = LxDeclaredSource(
        platform: platform,
        name: value['name']?.toString() ?? platform.label,
        qualities: Quality.parseAll(value['qualitys'] ?? value['qualities']),
        actions: actions,
      );
    }
  }

  /// 取播放地址。只支持 `action = musicUrl`。
  Future<ResolvedUrl> resolve(
    PlatformKey platform,
    TrackRef track,
    Quality quality,
  ) async {
    final host = _host;
    final target = declared[platform];
    if (host == null || !host.isRunning) {
      throw SourceFailure(
        SourceFailureKind.notReady,
        'LX 音源没有启动',
        sourceId: id,
      );
    }
    if (target == null) {
      throw SourceFailure(
        SourceFailureKind.unsupportedPlatform,
        '这个 LX 音源没有声明 ${platform.label}',
        sourceId: id,
      );
    }
    if (!target.canResolveUrl) {
      throw SourceFailure(
        SourceFailureKind.unsupportedPlatform,
        '这个 LX 音源不支持取播放地址',
        sourceId: id,
      );
    }
    final effective = target.qualities.isEmpty
        ? quality
        : (target.qualities.any((q) => q.rank >= quality.rank)
              ? quality
              : target.qualities.reduce((a, b) => a.rank >= b.rank ? a : b));

    Object? result;
    try {
      result = await host.callLx(
        platform.key,
        'musicUrl',
        _musicInfo(platform, track, effective),
        timeout: const Duration(seconds: 15),
      );
    } on PluginHostException catch (error) {
      throw SourceFailure(
        SourceFailureKind.scriptError,
        error.message,
        sourceId: id,
      );
    }

    final url = _urlOf(result);
    if (url == null || url.isEmpty) {
      throw SourceFailure(
        SourceFailureKind.noCopyright,
        'LX 音源没有返回播放地址${_reasonSuffix(result)}',
        sourceId: id,
      );
    }
    if (!url.startsWith('http')) {
      throw SourceFailure(
        SourceFailureKind.scriptError,
        'LX 音源返回的不是可播地址：$url',
        sourceId: id,
      );
    }
    return ResolvedUrl(url: url, quality: effective);
  }

  static String _reasonSuffix(Object? result) {
    if (result is Map) {
      final reason = result['msg'] ?? result['message'] ?? result['error'];
      if (reason != null && '$reason'.trim().isNotEmpty) return '（$reason）';
    }
    return '';
  }

  /// LX 返回值两种形态：`{type:'url', url}` 或直接一个地址字符串。
  static String? _urlOf(Object? result) {
    if (result is String) return result.trim();
    if (result is Map) {
      final url = result['url'];
      if (url is String && url.trim().isNotEmpty) return url.trim();
    }
    return null;
  }

  /// 把我们的曲目翻译成各平台 LX 脚本认识的那份 `musicInfo`。
  ///
  /// 各平台认的 id 字段不一样（酷我是 songmid、酷狗是 hash、网易云是 id），
  /// 脚本里还会按需读歌名/歌手/时长，所以这里给一份「超集」：
  /// 多余字段脚本会忽略，缺字段会导致取址失败。
  Map<String, Object?> _musicInfo(
    PlatformKey platform,
    TrackRef track,
    Quality quality,
  ) {
    final id = track.songId;
    final seconds = (track.duration?.inSeconds ?? 0).toString();
    final base = <String, Object?>{
      'name': track.title,
      'singer': track.artist,
      'albumName': track.album ?? '',
      'interval': seconds,
      'quality': quality.key,
      'source': platform.key,
    };
    switch (platform) {
      case PlatformKey.kw:
        return <String, Object?>{
          ...base,
          'songmid': id,
          'musicId': id,
          'copyrightId': '',
          'albumId': '',
        };
      case PlatformKey.kg:
        return <String, Object?>{
          ...base,
          'hash': id,
          'songmid': id,
          'albumId': '',
          'albumAudioId': '',
        };
      case PlatformKey.tx:
        return <String, Object?>{...base, 'songmid': id, 'musicId': id};
      case PlatformKey.wy:
        return <String, Object?>{
          ...base,
          'id': int.tryParse(id) ?? id,
          'musicId': id,
        };
      case PlatformKey.mg:
        return <String, Object?>{
          ...base,
          'copyrightId': id,
          'songId': id,
          'id': id,
          'musicId': id,
        };
      case PlatformKey.sd:
        return <String, Object?>{...base, 'songId': id, 'musicId': id};
      case PlatformKey.local:
      case PlatformKey.other:
        return <String, Object?>{...base, 'id': id};
    }
  }

  Future<void> dispose() async {
    final host = _host;
    _host = null;
    if (host != null) await host.dispose();
  }

  static String defaultStoragePath(String cacheRoot, String scriptId) {
    final sep = Platform.pathSeparator;
    final safe = scriptId.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    return '$cacheRoot${sep}plugin_storage$sep$safe.json';
  }
}
