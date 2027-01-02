import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/log_service.dart';
import '../../sources/music_source.dart';
import '../../sources/lx/lx_source.dart';
import '../../sources/lx/lx_store.dart';
import '../../sources/platform_keys.dart';
import '../../sources/plugin_manifest.dart';
import '../../sources/source_flavor.dart';
import '../../sources/source_group.dart';
import '../../sources/source_kind_guess.dart';
import '../../sources/source_manager.dart';
import '../../sources/source_probe.dart';
import '../../sources/source_runtime.dart';
import '../../sources/source_settings.dart';
import '../../sources/source_store.dart';
import '../adaptive_layout.dart';
import '../widgets/card_menu.dart';
import '../widgets/choice_dialog.dart';
import '../widgets/toast.dart';
import 'source_group_dialog.dart';

/// 音源配置页。
///
/// 应用本身不带任何音源：导入的插件（MusicFree 脚本 / 洛雪脚本 / 清单）才是
/// 搜索、榜单、歌单的实际内容来源。这个页面只负责「装、管、排、指定线路」。
class SourcesPage extends StatefulWidget {
  const SourcesPage({
    super.key,
    this.store,
    this.manager,
    this.embedded = false,
  });

  /// 测试时可注入，正常路径走 [SourceStore.open]。
  final SourceStore? store;
  final SourceManager? manager;

  /// 直接嵌在设置页右栏里：不套 Scaffold，也不自己滚动。
  final bool embedded;

  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> {
  SourceStore? _store;
  SourceManager? _manager;
  List<InstalledPlugin> _plugins = const <InstalledPlugin>[];
  SourceRouting? _routing;
  SourceAutoUpdate? _autoUpdate;

  /// 可更新的插件：id → 新版脚本文本。
  final Map<String, String> _updates = <String, String>{};

  /// 插件实际跑起来后自报的平台（比清单里的准）。
  Map<String, List<PlatformKey>> _livePlatforms =
      const <String, List<PlatformKey>>{};

  /// 已导入的洛雪（LX）取链脚本。
  List<LxScriptRecord> _lxRecords = const <LxScriptRecord>[];

  /// LX 脚本探测结果：id → 一句能力说明或失败原因。
  final Map<String, String> _lxProbe = <String, String>{};
  final Set<String> _lxProbing = <String>{};

  /// LX 脚本探测出的平台能力：id → 平台 key → 音质串（如 flac/320k/128k）。
  /// 取链顺序表用它回答「这个平台洛雪到底能不能兜住」。
  final Map<String, Map<String, String>> _lxPlatforms =
      <String, Map<String, String>>{};

  /// MusicFree 插件检测结果：pluginId → 一句「搜索 + 取链」结论。
  final Map<String, String> _mfProbe = <String, String>{};
  final Set<String> _mfProbing = <String>{};

  /// 状态灯：sourceId → 最近一次检测结论（持久化，重启还在）。
  Map<String, SourceProbe> _probes = <String, SourceProbe>{};
  SourceProbeStore? _probeStore;

  /// 聚合分组：一次导入多个源时只占一张卡，卡内二级展开。
  List<SourceGroup> _groups = <SourceGroup>[];
  SourceGroupStore? _groupStore;

  /// 触屏端当前左滑打开的那张聚合卡（同一时间只允许一行是开的）。
  String? _swipeOpenId;

  /// 「逐个看」模式：只看非音乐源，方便一条条决定关还是留。
  bool _nonMusicOnly = false;

  bool _busy = false;
  bool _checking = false;
  bool _loading = true;

  /// 找歌源很多（订阅一次导入几十个）时默认折叠，免得取链源和顺序表被挤到最下面。
  bool _showAllPlugins = false;
  String? _message;
  bool _messageFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_boot());
  }

  @override
  void dispose() {
    // 注入的 manager 由调用方持有；共用运行时不能在这里释放。
    if (widget.manager != null) unawaited(_manager?.disposeAll());
    super.dispose();
  }

  Future<void> _boot() async {
    try {
      final store = widget.store ?? await SourceStore.open();
      final manager = widget.manager ?? await SourceRuntime.ensure();
      if (widget.manager != null) await manager.reload();
      final routing = await SourceRouting.open();
      final autoUpdate = await SourceAutoUpdate.open();
      List<LxScriptRecord> lxRecords = const <LxScriptRecord>[];
      try {
        lxRecords = await SourceRuntime.lxScripts();
      } catch (_) {
        // 读不到就当没导入过，音源页其余功能不受影响
      }
      if (!mounted) return;
      final groupStore = await SourceGroupStore.open();
      final probeStore = await SourceProbeStore.open();
      await SourceFlavorClassifier.load();
      if (!mounted) return;
      setState(() {
        _store = store;
        _manager = manager;
        _plugins = store.load();
        _livePlatforms = _collectLivePlatforms(manager);
        _routing = routing;
        _autoUpdate = autoUpdate;
        _lxRecords = lxRecords;
        _groupStore = groupStore;
        _probeStore = probeStore;
        _groups = groupStore.load();
        _probes = probeStore.load();
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _messageFailed = true;
        _message = '音源仓库初始化失败：$error';
      });
    }
  }

  Future<void> _refresh() async {
    if (widget.manager != null) {
      await widget.manager!.reload();
    } else {
      await SourceRuntime.reload();
    }
    if (!mounted) return;
    setState(() {
      _plugins = _store?.load() ?? <InstalledPlugin>[];
      _livePlatforms = _collectLivePlatforms(_manager ?? SourceRuntime.manager);
      _groups = _groupStore?.load() ?? _groups;
    });
  }

  /// 某个插件属于哪个聚合组（没有就返回 null）。
  SourceGroup? _groupOf(String sourceId) {
    for (final group in _groups) {
      if (group.sourceIds.contains(sourceId)) return group;
    }
    return null;
  }

  SourceFlavorInfo _flavorOf(InstalledPlugin plugin) =>
      SourceFlavorClassifier.of(plugin.manifest);

  /// 聚合卡的名字：优先用导入地址的域名，用户一眼能认出从哪来的。
  String _groupNameFor(String? url, int count) {
    final uri = url == null ? null : Uri.tryParse(url);
    final host = uri?.host ?? '';
    if (host.isNotEmpty) return '$host 聚合（$count 个）';
    return '聚合音源（$count 个）';
  }

  /// 改判一个源的音乐属性（手动覆盖自动判定），立刻生效。
  Future<void> _setFlavor(InstalledPlugin plugin, SourceFlavor? flavor) async {
    await SourceFlavorClassifier.setOverride(plugin.id, flavor);
    await _refresh();
    if (!mounted) return;
    final name = plugin.manifest.name;
    final text = flavor == null
        ? '已恢复「$name」的自动判定'
        : '已把「$name」标为${flavor == SourceFlavor.music ? '音乐源' : '非音乐源'}';
    setState(() => _message = text);
    Toast.show(text, type: ToastType.info);
  }

  /// 写状态灯并落盘。
  Future<void> _recordProbe(String sourceId, SourceProbe probe) async {
    if (!mounted) return;
    setState(
      () => _probes = <String, SourceProbe>{..._probes, sourceId: probe},
    );
    await _probeStore?.set(sourceId, probe);
  }

  static Map<String, List<PlatformKey>> _collectLivePlatforms(
    SourceManager? manager,
  ) {
    if (manager == null) return const <String, List<PlatformKey>>{};
    final result = <String, List<PlatformKey>>{};
    for (final source in manager.allSources) {
      if (source.platforms.isEmpty) continue;
      result[source.id] = source.platforms.toList(growable: false);
    }
    return result;
  }

  // ------------------------------------------------------------ 平台推断

  static const Map<String, PlatformKey> _platformKeywords =
      <String, PlatformKey>{
        '酷我': PlatformKey.kw,
        '酷狗': PlatformKey.kg,
        'qq': PlatformKey.tx,
        '网易': PlatformKey.wy,
        '汽水': PlatformKey.sd,
        'qishui': PlatformKey.sd,
        '抖音': PlatformKey.sd,
        '咪咕': PlatformKey.mg,
      };

  static PlatformKey? _matchPlatformKeyword(String text) {
    final lower = text.toLowerCase();
    for (final entry in _platformKeywords.entries) {
      if (lower.contains(entry.key)) return entry.value;
    }
    return null;
  }

  /// MusicFree 插件的 `platform` 是自由字符串（常常就是中文名，如
  /// 「酷我(念心音源)」），这里做一次关键词反查，让卡片上的平台标签有意义。
  static List<PlatformKey> _guessPlatforms(Object? rawScript, String name) {
    if (rawScript is String && rawScript.isNotEmpty) {
      final head = rawScript.length > 60000
          ? rawScript.substring(0, 60000)
          : rawScript;
      final match = RegExp(
        '''platform\\s*[:=]\\s*['"]([^'"]{1,40})['"]''',
      ).firstMatch(head);
      final value = match?.group(1);
      if (value != null && value.isNotEmpty) {
        final hit = _matchPlatformKeyword(value);
        if (hit != null) return <PlatformKey>[hit];
      }
    }
    final byName = _matchPlatformKeyword(name);
    return byName == null ? const <PlatformKey>[] : <PlatformKey>[byName];
  }

  List<PlatformKey> _platformsOf(InstalledPlugin plugin) {
    final live = _livePlatforms[plugin.id];
    // 只报 other 等于没报（MusicFree 自由字符串的兜底），继续往下猜。
    if (live != null &&
        live.isNotEmpty &&
        !(live.length == 1 && live.first == PlatformKey.other)) {
      return live;
    }
    if (plugin.manifest.platforms.isNotEmpty) {
      return plugin.manifest.platforms.toList(growable: false);
    }
    return _guessPlatforms(
      plugin.manifest.config['script'],
      plugin.manifest.name,
    );
  }

  List<PlatformKey> _preferredPlatformsOf(String pluginId) {
    final routing = _routing;
    if (routing == null) return const <PlatformKey>[];
    return <PlatformKey>[
      for (final entry in routing.values.entries)
        if (entry.value == pluginId)
          if (PlatformKey.tryParse(entry.key) case final key?) key,
    ];
  }

  // ------------------------------------------------------------ 导入

  PluginManifest _manifestForScript(
    String script, {
    String? label,
    String? sourceUrl,
    String? version,
    SourceType type = SourceType.musicFree,
  }) {
    final digest = md5.convert(utf8.encode(script)).toString();
    final rawName = (label ?? '').trim();
    final name = rawName.isEmpty
        ? 'MusicFree 音源 ${digest.substring(0, 4)}'
        : rawName;
    final rawVersion = (version ?? '').trim();
    if (type == SourceType.lxScript) {
      return PluginManifest(
        id: 'lx_${digest.substring(0, 12)}',
        name: name,
        version: rawVersion.isEmpty ? '0.0.0' : rawVersion,
        type: SourceType.lxScript,
        platforms: const <PlatformKey>{},
        qualities: const <Quality>{Quality.q128, Quality.q320, Quality.flac},
        config: <String, dynamic>{
          'script': script,
          if (sourceUrl != null) 'scriptUrl': sourceUrl,
        },
      );
    }
    return PluginManifest.forMusicFreeScript(
      id: 'mf_${digest.substring(0, 12)}',
      name: name,
      script: script,
      sourceUrl: sourceUrl,
      version: rawVersion.isEmpty ? '0.0.0' : rawVersion,
    );
  }

  /// 已导入但当前跑不起来的插件，直接告诉用户原因，避免「导了没反应」。
  String? _warningFor(PluginManifest manifest) {
    if (manifest.isLxScript) {
      return '「${manifest.name}」是洛雪脚本，已保存备用；洛雪运行时还没接上，'
          '它不提供搜索/榜单/推荐，也不参与播放取址。想搜歌请导入 MusicFree 插件';
    }
    return null;
  }

  /// 订阅索引（MusicFree 生态常见的 `index.json`）：一次导入里面的全部插件。
  ///
  /// 结构大致是 `{ "name": "...", "baseUrl": "...", "plugins": [ { "url": ... } ] }`。
  /// 单插件清单本身不会带 `plugins` 数组，所以这里能安全区分。
  bool _looksLikeSubscription(String text) {
    if (!text.startsWith('{') && !text.startsWith('[')) return false;
    try {
      final decoded = jsonDecode(text);
      final list = decoded is Map ? decoded['plugins'] : decoded;
      if (list is! List || list.isEmpty) return false;
      return list.any(
        (item) => item is Map && (item['url'] != null || item['file'] != null),
      );
    } catch (_) {
      return false;
    }
  }

  String? _entryUrl(Map entry, {String? fromUrl, String? base}) {
    final raw = (entry['url'] ?? entry['srcUrl'])?.toString().trim();
    if (raw != null && raw.isNotEmpty) {
      if (raw.startsWith('http')) return raw;
      final origin = Uri.tryParse(base ?? fromUrl ?? '');
      if (origin != null && origin.hasScheme) {
        return origin.resolve(raw).toString();
      }
      return null;
    }
    final file = entry['file']?.toString().trim();
    if (file == null || file.isEmpty) return null;
    final prefix = (base == null || base.isEmpty) ? (fromUrl ?? '') : base;
    final origin = Uri.tryParse(prefix);
    if (origin == null || !origin.hasScheme) return null;
    var dir = origin;
    if (!prefix.endsWith('/')) {
      dir = origin.replace(
        pathSegments: origin.pathSegments
            .take(origin.pathSegments.length - 1)
            .toList(),
      );
    }
    return dir.resolve(file).toString();
  }

  Future<
    ({
      int ok,
      int failed,
      String firstError,
      int nonMusic,
      List<InstalledPlugin> imported,
    })
  >
  _importSubscription(String text, {String? fromUrl}) async {
    final store = _store;
    if (store == null) {
      return (
        ok: 0,
        failed: 0,
        firstError: '音源存储未就绪',
        nonMusic: 0,
        imported: const <InstalledPlugin>[],
      );
    }
    final decoded = jsonDecode(text);
    final rawList = decoded is Map ? decoded['plugins'] : decoded;
    final base = decoded is Map ? decoded['baseUrl']?.toString() : null;
    final entries = <Map>[
      for (final item in (rawList as List))
        if (item is Map) item,
    ];
    var ok = 0;
    var failed = 0;
    var nonMusic = 0;
    var firstError = '';
    final imported = <InstalledPlugin>[];
    for (final entry in entries) {
      final url = _entryUrl(entry, fromUrl: fromUrl, base: base);
      if (url == null) continue;
      final label = (entry['name'] ?? entry['platform'])?.toString();
      final version = entry['version']?.toString();
      try {
        final body = (await _downloadText(url)).trim();
        if (body.isEmpty) throw const PluginFormatException('内容为空');
        final looksJson = body.startsWith('{') || body.startsWith('[');
        final manifest = looksJson
            ? PluginManifest.parse(body)
            : _manifestForScript(
                body,
                label: label,
                sourceUrl: url,
                version: version,
                type: SourceType.musicFree,
              );
        // 非音乐源（DJ / 电台 / 听书）首次导入就关掉，只关不删。
        final isMusic =
            SourceFlavorClassifier.of(manifest).flavor == SourceFlavor.music;
        final plugin = await store.importManifest(manifest, enabled: isMusic);
        if (!isMusic) nonMusic++;
        imported.add(plugin);
        ok++;
      } catch (error) {
        failed++;
        if (firstError.isEmpty) {
          firstError = '${label ?? url}：${_friendlyNetError(error)}';
        }
      }
    }
    return (
      ok: ok,
      failed: failed,
      firstError: firstError,
      nonMusic: nonMusic,
      imported: imported,
    );
  }

  /// 下载失败的原始异常对普通用户太生硬，翻译成能照做的提示。
  String _friendlyNetError(Object error) {
    final text = error.toString();
    if (text.contains('HandshakeException') ||
        text.contains('Connection terminated') ||
        text.contains('Connection reset')) {
      return '网络握手被中断，多为代理未覆盖或线路被墙，换国内镜像或开全局代理再试';
    }
    if (text.contains('SocketException')) {
      return '连不上这个地址，检查网络或换一个镜像地址';
    }
    return text;
  }

  Future<void> _importText(
    String text, {
    String? label,
    String? sourceUrl,
    SourceType? forcedType,
  }) async {
    final store = _store;
    if (store == null || _busy) return;
    setState(() => _busy = true);
    try {
      final trimmed = text.trim();
      if (trimmed.isEmpty) {
        throw const PluginFormatException('内容是空的');
      }
      // 订阅索引：一次把里面所有插件都导进来，省得一个个贴地址。
      if (_looksLikeSubscription(trimmed)) {
        final summary = await _importSubscription(trimmed, fromUrl: sourceUrl);
        // 一次带进来多个源时合成一张聚合卡，卡内二级展开。
        if (summary.imported.length >= 2) {
          await _groupStore?.add(
            name: _groupNameFor(sourceUrl, summary.imported.length),
            sourceIds: summary.imported
                .map((p) => p.id)
                .toList(growable: false),
            url: sourceUrl,
          );
        }
        await _refresh();
        if (!mounted) return;
        final nonMusicNote = summary.nonMusic > 0
            ? '，其中 ${summary.nonMusic} 个非音乐源已默认关闭'
            : '';
        final message = summary.failed == 0
            ? '订阅导入完成，共 ${summary.ok} 个音源$nonMusicNote'
            : '订阅导入：成功 ${summary.ok} 个，失败 ${summary.failed} 个'
                  '（${summary.firstError}）$nonMusicNote';
        setState(() {
          _messageFailed = summary.ok == 0;
          _message = message;
        });
        Toast.show(
          message,
          type: summary.ok == 0
              ? ToastType.error
              : (summary.failed == 0 ? ToastType.success : ToastType.info),
        );
        return;
      }
      final bool looksJson = trimmed.startsWith('{') || trimmed.startsWith('[');
      final type = forcedType ?? (looksJson ? null : SourceType.musicFree);
      final manifest = looksJson && forcedType == null
          ? PluginManifest.parse(trimmed)
          : _manifestForScript(
              trimmed,
              label: label,
              sourceUrl: sourceUrl,
              type: type ?? SourceType.musicFree,
            );
      final flavor = SourceFlavorClassifier.of(manifest);
      final isMusic = flavor.flavor == SourceFlavor.music;
      final plugin = await store.importManifest(manifest, enabled: isMusic);
      await _refresh();
      if (!mounted) return;
      final warning = _warningFor(plugin.manifest);
      final nonMusicNote = isMusic
          ? null
          : '已导入「${plugin.manifest.name}」，${flavor.reason}，先按非音乐源关着'
                '（需要就当普通源用可以打开开关）';
      setState(() {
        _messageFailed = false;
        _message = warning ?? nonMusicNote ?? '已导入「${plugin.manifest.name}」';
      });
      Toast.show(
        warning ?? nonMusicNote ?? '已导入「${plugin.manifest.name}」',
        type: warning == null && isMusic ? ToastType.success : ToastType.info,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _messageFailed = true;
        _message = '导入失败：$error';
      });
      Toast.show('导入失败：$error', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importBytes(
    List<int> bytes,
    String name, {
    SourceType? forcedType,
  }) async {
    if (bytes.isEmpty) {
      Toast.show('文件是空的', type: ToastType.error);
      return;
    }
    final label = name.toLowerCase().endsWith('.js')
        ? name.replaceAll(RegExp(r'\.js$', caseSensitive: false), '')
        : null;
    await _importText(
      utf8.decode(bytes, allowMalformed: true),
      label: label,
      forcedType: forcedType,
    );
  }

  Future<bool> _pickFile({SourceType? forcedType}) async {
    try {
      // file_picker 11.x 返回 FilePickerResult?，摊平成文件列表再用。
      final picked = (await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['js', 'json', 'txt'],
      ))
              ?.files ??
          const <PlatformFile>[];
      if (picked.isEmpty) return false;
      final file = picked.first;
      if (file.path == null) {
        Toast.show('读不到这个文件', type: ToastType.error);
        return false;
      }
      final bytes = await File(file.path!).readAsBytes();
      await _importBytes(bytes, file.name, forcedType: forcedType);
      return true;
    } catch (error) {
      Toast.show('选择文件失败：$error', type: ToastType.error);
      return false;
    }
  }

  /// GitHub / jsDelivr 在国内常被掐，主地址失败时换镜像再试一次。
  static List<String> _mirrorCandidates(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return const <String>[];
    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments;
    final out = <String>[];
    if (host == 'raw.githubusercontent.com' && segments.length >= 4) {
      final owner = segments[0];
      final repo = segments[1];
      final branch = segments[2];
      final rest = segments.skip(3).join('/');
      out.add('https://cdn.jsdelivr.net/gh/$owner/$repo@$branch/$rest');
      out.add('https://ghfast.top/$url');
      out.add('https://gh-proxy.com/$url');
    } else if (host == 'cdn.jsdelivr.net' &&
        segments.length >= 4 &&
        segments[0] == 'gh') {
      final owner = segments[1];
      final repoBranch = segments[2];
      final at = repoBranch.indexOf('@');
      if (at > 0) {
        final repo = repoBranch.substring(0, at);
        final branch = repoBranch.substring(at + 1);
        final rest = segments.skip(3).join('/');
        final raw =
            'https://raw.githubusercontent.com/$owner/$repo/$branch/$rest';
        out.add(raw);
        out.add('https://ghfast.top/$raw');
        out.add('https://gh-proxy.com/$raw');
      }
    } else if (host == 'github.com' &&
        segments.length >= 5 &&
        segments[2] == 'raw') {
      final owner = segments[0];
      final repo = segments[1];
      final branch = segments[3];
      final rest = segments.skip(4).join('/');
      out.add('https://cdn.jsdelivr.net/gh/$owner/$repo@$branch/$rest');
      out.add('https://raw.githubusercontent.com/$owner/$repo/$branch/$rest');
    }
    return out;
  }

  static Dio _newDio({int connectSeconds = 20, int receiveSeconds = 40}) {
    return Dio(
      BaseOptions(
        connectTimeout: Duration(seconds: connectSeconds),
        receiveTimeout: Duration(seconds: receiveSeconds),
        responseType: ResponseType.plain,
        followRedirects: true,
        headers: <String, dynamic>{
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36',
        },
      ),
    );
  }

  Future<String> _downloadOnce(String url, {int connectSeconds = 20}) async {
    final dio = _newDio(connectSeconds: connectSeconds);
    final response = await dio.get<String>(url);
    final body = response.data;
    if (body == null || body.trim().isEmpty) {
      throw const PluginFormatException('地址返回了空内容');
    }
    return body;
  }

  Future<String> _downloadText(String url) async {
    final candidates = <String>[url, ..._mirrorCandidates(url)];
    Object? lastError;
    for (var i = 0; i < candidates.length; i++) {
      try {
        return await _downloadOnce(
          candidates[i],
          connectSeconds: i == 0 ? 20 : 10,
        );
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ?? const PluginFormatException('下载失败');
  }

  String? _labelFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final last = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    if (last.isEmpty) return null;
    return last.replaceAll(RegExp(r'\.(js|json)$', caseSensitive: false), '');
  }

  /// 猜一猜这段内容是 MusicFree 插件还是洛雪取链脚本（实现见源层）。
  static SourceType _guessType(String text) => guessSourceType(text);

  /// 「自动识别」：先下载再看内容决定走哪条导入链路。
  Future<void> _importAutoFromUrl(String url) async {
    setState(() => _busy = true);
    try {
      final text = await _downloadText(url);
      if (!mounted) return;
      setState(() => _busy = false);
      if (_guessType(text) == SourceType.lxScript) {
        await _importLxText(text, sourceUrl: url);
      } else {
        await _importText(
          text,
          label: _labelFromUrl(url),
          sourceUrl: url,
          forcedType: SourceType.musicFree,
        );
      }
    } catch (error) {
      if (!mounted) return;
      final reason = _friendlyNetError(error);
      setState(() {
        _busy = false;
        _messageFailed = true;
        _message = '下载音源失败：$reason';
      });
      Toast.show('下载音源失败：$reason', type: ToastType.error);
    }
  }

  /// 「自动识别」：本地文件或粘贴内容，同样先判断再分流。
  Future<void> _importAutoBytes(List<int> bytes, String name) async {
    if (bytes.isEmpty) {
      Toast.show('文件是空的', type: ToastType.error);
      return;
    }
    final text = utf8.decode(bytes, allowMalformed: true);
    if (_guessType(text) == SourceType.lxScript) {
      await _importLxText(text, sourceUrl: name);
      return;
    }
    await _importBytes(bytes, name, forcedType: SourceType.musicFree);
  }

  Future<bool> _pickAutoFile() async {
    try {
      final picked = (await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['js', 'json', 'txt'],
      ))
              ?.files ??
          const <PlatformFile>[];
      if (picked.isEmpty) return false;
      final file = picked.first;
      if (file.path == null) {
        Toast.show('读不到这个文件', type: ToastType.error);
        return false;
      }
      final bytes = await File(file.path!).readAsBytes();
      await _importAutoBytes(bytes, file.name);
      return true;
    } catch (error) {
      Toast.show('读取文件失败：$error', type: ToastType.error);
      return false;
    }
  }

  Future<void> _importFromUrl(String url, {SourceType? forcedType}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final text = await _downloadText(url);
      if (!mounted) return;
      setState(() => _busy = false);
      await _importText(
        text,
        label: _labelFromUrl(url),
        sourceUrl: url,
        forcedType: forcedType,
      );
    } catch (error) {
      if (!mounted) return;
      final reason = _friendlyNetError(error);
      setState(() {
        _busy = false;
        _messageFailed = true;
        _message = '下载音源失败：$reason';
      });
      Toast.show('下载音源失败：$reason', type: ToastType.error);
    }
  }

  // ------------------------------------------------------------ 增删启停

  Future<void> _toggle(InstalledPlugin plugin, bool value) async {
    final store = _store;
    if (store == null || _busy) return;
    setState(() => _busy = true);
    try {
      await store.setEnabled(plugin.id, value);
      await _refresh();
      Toast.show(
        value ? '已启用「${plugin.manifest.name}」' : '已停用「${plugin.manifest.name}」',
      );
    } catch (error) {
      Toast.show('操作失败：$error', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _move(InstalledPlugin plugin, int delta) async {
    final store = _store;
    if (store == null || _busy) return;
    final ids = _plugins.map((p) => p.id).toList(growable: true);
    final index = ids.indexOf(plugin.id);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= ids.length) return;
    setState(() => _busy = true);
    try {
      final moved = ids.removeAt(index);
      ids.insert(target, moved);
      await store.setOrder(ids);
      await _refresh();
    } catch (error) {
      Toast.show('调整顺序失败：$error', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(InstalledPlugin plugin) async {
    final store = _store;
    if (store == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => GlassAlertDialog(
        title: const Text('删除音源'),
        content: Text('确定删除「${plugin.manifest.name}」吗？删除后需要重新导入才能继续使用。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await store.remove(plugin.id);
      await _groupStore?.removeMember(plugin.id);
      await _probeStore?.clear(plugin.id);
      await _routing?.forget(plugin.id);
      _syncRouting();
      await _refresh();
      Toast.show('已删除「${plugin.manifest.name}」');
    } catch (error) {
      Toast.show('删除失败：$error', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------ 播放路由

  void _syncRouting() {
    final routing = _routing;
    if (routing == null) return;
    if (widget.manager != null) {
      widget.manager!.applyRouting(routing);
    } else {
      SourceRuntime.manager?.applyRouting(routing);
    }
  }

  List<PlatformKey> _targetPlatformsOf(InstalledPlugin plugin) {
    final platforms = _platformsOf(plugin);
    if (platforms.isNotEmpty) return platforms;
    return <PlatformKey>[
      PlatformKey.wy,
      PlatformKey.tx,
      PlatformKey.sd,
      PlatformKey.kg,
      PlatformKey.kw,
      PlatformKey.mg,
    ];
  }

  Future<void> _setPreferredEverywhere(InstalledPlugin plugin) async {
    final routing = _routing;
    if (routing == null) return;
    for (final platform in _targetPlatformsOf(plugin)) {
      await routing.setPreferred(platform.key, plugin.id);
    }
    _syncRouting();
    if (!mounted) return;
    setState(() {});
    Toast.show('已把「${plugin.manifest.name}」设为各平台首选');
  }

  Future<void> _clearPreferred(InstalledPlugin plugin) async {
    final routing = _routing;
    if (routing == null) return;
    await routing.forget(plugin.id);
    _syncRouting();
    if (!mounted) return;
    setState(() {});
    Toast.show('已取消首选');
  }

  Future<void> _resetRouting() async {
    final routing = _routing;
    if (routing == null) return;
    final keys = routing.values.keys.toList(growable: false);
    if (keys.isEmpty) return;
    setState(() => _busy = true);
    try {
      for (final key in keys) {
        await routing.setPreferred(key, null);
      }
      _syncRouting();
      if (!mounted) return;
      setState(() {});
      Toast.show('已恢复默认：各平台按导入顺序取链');
    } catch (error) {
      Toast.show('恢复默认失败：$error', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------ 检查更新

  static String _formatTime(DateTime time) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${time.year}/${two(time.month)}/${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }

  Future<void> _checkUpdates() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final found = <String, String>{};
      for (final plugin in _plugins) {
        final manifest = plugin.manifest;
        final url = (manifest.config['scriptUrl'] ?? '').toString();
        if (url.isEmpty) continue;
        try {
          final fresh = await _downloadText(url);
          final current = (manifest.config['script'] ?? '').toString();
          if (md5.convert(utf8.encode(fresh)).toString() !=
              md5.convert(utf8.encode(current)).toString()) {
            found[plugin.id] = fresh;
          }
        } catch (_) {
          // 单个插件的更新地址不通不影响其它插件
        }
      }
      if (!mounted) return;
      setState(
        () => _updates
          ..clear()
          ..addAll(found),
      );
      final now = DateTime.now();
      await _autoUpdate?.markChecked(now);
      if (!mounted) return;
      setState(() {});
      Toast.show(
        found.isEmpty ? '所有音源都是最新的' : '发现 ${found.length} 个音源有更新',
        type: found.isEmpty ? ToastType.info : ToastType.success,
      );
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _applyUpdates() async {
    final store = _store;
    if (store == null || _updates.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final next = <InstalledPlugin>[];
      for (final plugin in _plugins) {
        final fresh = _updates[plugin.id];
        if (fresh == null) {
          next.add(plugin);
          continue;
        }
        final manifest = plugin.manifest.copyWith(
          config: <String, dynamic>{...plugin.manifest.config, 'script': fresh},
        );
        next.add(plugin.copyWith(manifest: manifest));
      }
      await store.save(next);
      _updates.clear();
      await _refresh();
      if (!mounted) return;
      Toast.show('音源已更新', type: ToastType.success);
    } catch (error) {
      Toast.show('应用更新失败：$error', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------ 弹窗

  Future<void> _openAddDialog() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _AddSourceDialog(
        busy: _busy,
        onImportUrl: (url, type) async {
          if (type == SourceType.lxScript) {
            await _importLxFromUrl(url);
            return;
          }
          if (type == SourceType.musicFree) {
            await _importFromUrl(url, forcedType: type);
            return;
          }
          await _importAutoFromUrl(url);
        },
        onPickFile: (type) async {
          if (type == SourceType.lxScript) {
            await _pickLxFile();
            return true;
          }
          if (type == SourceType.musicFree) {
            return _pickFile(forcedType: type);
          }
          return _pickAutoFile();
        },
        onDropFile: (bytes, name, type) async {
          if (type == SourceType.lxScript) {
            await _importLxText(utf8.decode(bytes, allowMalformed: true));
            return;
          }
          if (type == SourceType.musicFree) {
            await _importBytes(bytes, name, forcedType: type);
            return;
          }
          await _importAutoBytes(bytes, name);
        },
      ),
    );
  }

  Future<void> _openDetail(InstalledPlugin plugin) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _DetailDialog(
        plugin: plugin,
        platforms: _platformsOf(plugin),
        preferred: _preferredPlatformsOf(plugin.id),
        onToggle: (value) async {
          await _toggle(plugin, value);
          if (dialogContext.mounted) Navigator.of(dialogContext).pop();
        },
        onPrefer: () async {
          await _setPreferredEverywhere(plugin);
          if (dialogContext.mounted) Navigator.of(dialogContext).pop();
        },
      ),
    );
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[
      _statusBar(context),
      const SizedBox(height: 20),
      _installedSection(context),
      const SizedBox(height: 26),
      _lxSection(context),
      const SizedBox(height: 26),
      _orderSection(context),
      if (_message != null) ...<Widget>[
        const SizedBox(height: 14),
        _messageRow(context),
      ],
      const SizedBox(height: 18),
      _notes(context),
    ];

    if (widget.embedded) {
      if (_loading) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('音源配置')),
      body: _loading
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: children,
            ),
    );
  }

  /// 状态条：一行汇总两类源的数量，右边是唯一的两个全局动作。
  Widget _statusBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final lxEnabled = _lxRecords.where((r) => r.enabled).length;
    final mfEnabled = _plugins.where((p) => p.enabled).length;
    final nonMusic = _plugins
        .where((p) => _flavorOf(p).flavor == SourceFlavor.nonMusic)
        .length;
    return Container(
      height: 48,
      padding: const EdgeInsets.only(left: 16, right: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: .35),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.hub_rounded,
            size: 17,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '找歌源 ${_plugins.length} 个（启用 $mfEnabled · 音乐 ${_plugins.length - nonMusic}'
              ' · 非音乐 $nonMusic）'
              ' · 取链源 ${_lxRecords.length} 个（启用 $lxEnabled）',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const Spacer(),
          TextButton.icon(
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('重新加载'),
          ),
          const SizedBox(width: 4),
          FilledButton.icon(
            onPressed: _busy ? null : _openAddDialog,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('添加音源'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _autoUpdateBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final settings = _autoUpdate!;
    final last = settings.lastCheckAt;
    final lastLabel = last == null ? '最近检查：尚未检查' : '最近检查：${_formatTime(last)}';
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: .35),
        ),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 6,
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () async {
              await settings.saveEnabled(!settings.enabled);
              if (mounted) setState(() {});
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    settings.enabled
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    size: 18,
                    color: settings.enabled
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '自动检查插件更新',
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: settings.intervalHours,
              isDense: true,
              borderRadius: BorderRadius.circular(10),
              style: TextStyle(fontSize: 13, color: colorScheme.onSurface),
              items: <DropdownMenuItem<int>>[
                for (final hours in SourceAutoUpdate.intervals)
                  DropdownMenuItem<int>(
                    value: hours,
                    child: Text(SourceAutoUpdate.labelFor(hours)),
                  ),
              ],
              onChanged: (value) async {
                if (value == null) return;
                await settings.saveInterval(value);
                if (mounted) setState(() {});
              },
            ),
          ),
          const SizedBox(width: 8),
          Text(
            lastLabel,
            style: TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
          ),
          TextButton(
            onPressed: _checking ? null : _checkUpdates,
            child: Text(_checking ? '检查中…' : '立即检查'),
          ),
          if (_updates.isNotEmpty)
            TextButton(
              onPressed: _busy ? null : _applyUpdates,
              child: Text('应用 ${_updates.length} 项更新'),
            ),
        ],
      ),
    );
  }

  /// 取链顺序表固定展示这六个音乐平台（不含本地与其他）。
  static const List<PlatformKey> _orderPlatforms = <PlatformKey>[
    PlatformKey.wy,
    PlatformKey.tx,
    PlatformKey.kg,
    PlatformKey.kw,
    PlatformKey.mg,
    PlatformKey.sd,
  ];

  /// 取链顺序：同一平台先试谁。只读表 + 恢复默认（后续再加拖动排序）。
  ///
  /// 平台是固定六行，不随插件上报情况增减——否则没跑过运行时的插件不会上报
  /// 平台，表格会忽长忽短，看起来像漏了。
  Widget _orderSection(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final routing = _routing;
    final enabled = _plugins.where((p) => p.enabled).toList(growable: false);
    final lxEnabled = _lxRecords.any((r) => r.enabled);
    final lxProbed = _lxRecords.any(
      (r) => r.enabled && _lxPlatforms.containsKey(r.id),
    );

    final rows =
        <
          ({PlatformKey platform, String first, String lx, SourceProbe? light})
        >[];
    for (final platform in _orderPlatforms) {
      final covering = <InstalledPlugin>[
        for (final plugin in enabled)
          if (_platformsOf(plugin).contains(platform)) plugin,
      ];
      final preferredId = routing?.preferredFor(platform.key);
      String? preferredName;
      if (preferredId != null) {
        for (final plugin in covering) {
          if (plugin.id == preferredId) {
            preferredName = plugin.manifest.name;
            break;
          }
        }
      }
      rows.add((
        platform: platform,
        first: covering.isEmpty
            ? '—'
            : (preferredName ?? '自动 · ${covering.first.manifest.name}'),
        lx: _lxCellFor(platform, lxEnabled: lxEnabled, probed: lxProbed),
        light: _lxLightFor(platform),
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Expanded(child: _SectionTitle('取链顺序')),
            TextButton(
              onPressed: routing == null || routing.isEmpty || _busy
                  ? null
                  : _resetRouting,
              child: const Text('恢复默认'),
            ),
          ],
        ),
        Text(
          '同一平台的歌，按这个顺序找播放地址，失败自动往下一格；'
          '「-」表示当前没有插件认领这个平台，取链源那一列来自脚本自己的检测结果。',
          style: TextStyle(
            fontSize: 12.5,
            height: 1.6,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: .4),
            ),
          ),
          child: Column(
            children: <Widget>[
              _orderRow(
                context,
                first: '平台',
                second: '第 1 顺位',
                third: '洛雪兜底',
                header: true,
              ),
              for (final row in rows)
                _orderRow(
                  context,
                  first: row.platform.label,
                  second: row.first,
                  third: row.lx,
                  light: row.light,
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 某个平台的洛雪兜底情况：优先用脚本检测到的音质，没检测就如实说没检测。
  String _lxCellFor(
    PlatformKey platform, {
    required bool lxEnabled,
    required bool probed,
  }) {
    if (!lxEnabled) return '未启用';
    for (final record in _lxRecords) {
      if (!record.enabled) continue;
      final qualities = _lxPlatforms[record.id]?[platform.key];
      if (qualities != null && qualities.isNotEmpty) return 'LX $qualities';
    }
    return probed ? '—' : '待检测';
  }

  /// 取链侧的灯：绿=有启用中的洛雪脚本检测到能兜住这个平台；
  /// 红=检测过但都兜不住；灰=没检测过。
  SourceProbe? _lxLightFor(PlatformKey platform) {
    SourceProbe? red;
    for (final record in _lxRecords) {
      if (!record.enabled) continue;
      final probe = _probes['lx:${record.id}'];
      if (probe == null) continue;
      if (probe.light == SourceLight.green &&
          probe.platforms.contains(platform.key)) {
        return probe;
      }
      if (probe.light == SourceLight.red) red ??= probe;
    }
    return red;
  }

  Widget _orderRow(
    BuildContext context, {
    required String first,
    required String second,
    required String third,
    SourceProbe? light,
    bool header = false,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final style = TextStyle(
      fontSize: header ? 12 : 12.5,
      fontWeight: header ? FontWeight.w600 : FontWeight.w400,
      color: header ? colorScheme.onSurfaceVariant : colorScheme.onSurface,
    );
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        border: header
            ? Border(
                bottom: BorderSide(
                  color: colorScheme.outlineVariant.withValues(alpha: .45),
                ),
              )
            : null,
      ),
      child: Row(
        children: <Widget>[
          SizedBox(width: 88, child: Text(first, style: style)),
          Expanded(
            child: Text(
              second,
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(
            width: 132,
            child: Row(
              children: <Widget>[
                if (!header) ...<Widget>[
                  _LightDot(probe: light, size: 6),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(
                    third,
                    style: style,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------- 洛雪（LX）取链源

  Future<void> _reloadLx() async {
    try {
      final records = await SourceRuntime.lxScripts();
      if (!mounted) return;
      setState(() => _lxRecords = records);
    } catch (error) {
      if (!mounted) return;
      Toast.show('读取 LX 脚本失败：$error', type: ToastType.error);
    }
  }

  /// 探测一个 LX 脚本声明了哪些平台和音质（跑一个临时实例）。
  Future<void> _probeLx(LxScriptRecord record) async {
    if (_lxProbing.contains(record.id)) return;
    setState(() => _lxProbing.add(record.id));
    LxSource? probed;
    try {
      probed = await SourceRuntime.probeLxScript(record);
      final parts = <String>[];
      final byPlatform = <String, String>{};
      for (final item in probed.declared.values) {
        final qualities = item.qualities.map((q) => q.key).join('/');
        if (qualities.isNotEmpty) byPlatform[item.platform.key] = qualities;
        parts.add(
          '${item.platform.label}'
          '${qualities.isEmpty ? '' : '（$qualities）'}',
        );
      }
      if (!mounted) return;
      setState(() {
        _lxProbe[record.id] = '可用：${parts.join('、')}';
        _lxPlatforms[record.id] = byPlatform;
      });
      await _recordProbe(
        'lx:${record.id}',
        SourceProbe(
          light: SourceLight.green,
          reason: parts.isEmpty ? '脚本没有声明任何平台' : '可用：${parts.join('、')}',
          at: DateTime.now(),
          platforms: byPlatform.keys.toList(growable: false),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      final reason = SourceRuntime.describeError(error);
      setState(() {
        _lxProbe[record.id] = reason;
        _lxPlatforms.remove(record.id);
      });
      await _recordProbe(
        'lx:${record.id}',
        SourceProbe(light: SourceLight.red, reason: reason, at: DateTime.now()),
      );
    } finally {
      await probed?.dispose();
      if (mounted) setState(() => _lxProbing.remove(record.id));
    }
  }

  Future<void> _toggleLx(LxScriptRecord record, bool value) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await SourceRuntime.setLxScriptEnabled(record.id, value);
      await _reloadLx();
      Toast.show(
        value ? '已启用「${_lxNameOf(record)}」' : '已停用「${_lxNameOf(record)}」',
      );
    } catch (error) {
      Toast.show('操作失败：$error', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeLx(LxScriptRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => GlassAlertDialog(
        title: const Text('删除这个取链源？'),
        content: Text('「${_lxNameOf(record)}」会从列表移除，之后取不到地址时不再用它兜底。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await SourceRuntime.removeLxScript(record.id);
      _lxProbe.remove(record.id);
      _lxPlatforms.remove(record.id);
      await _probeStore?.clear('lx:${record.id}');
      await _reloadLx();
      Toast.show('已删除');
    } catch (error) {
      Toast.show('删除失败：$error', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 只读脚本头注释拿名字，不必启动运行时。
  static String _lxNameOf(LxScriptRecord record) {
    final lx = LxSource(id: record.id, script: record.script, storagePath: '');
    lx.readHeader();
    return lx.name;
  }

  static String _lxMetaOf(LxScriptRecord record) {
    final lx = LxSource(id: record.id, script: record.script, storagePath: '');
    lx.readHeader();
    final bits = <String>[
      if (lx.version.isNotEmpty) 'v${lx.version}',
      if (lx.author.isNotEmpty) '作者 ${lx.author}',
    ];
    return bits.join(' · ');
  }

  Future<void> _importLxText(String text, {String? sourceUrl}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      Toast.show('脚本内容是空的', type: ToastType.error);
      return;
    }
    setState(() => _busy = true);
    try {
      final record = await SourceRuntime.importLxScript(
        trimmed,
        sourceUrl: sourceUrl,
      );
      await _reloadLx();
      if (!mounted) return;
      final name = _lxNameOf(record);
      setState(() {
        _messageFailed = false;
        _message = sourceUrl == null
            ? '已导入 LX 取链源「$name」'
            : '已从地址导入 LX 取链源「$name」';
      });
      Toast.show('已导入「$name」，点「检测」看它能取哪些平台');
      await _probeLx(record);
    } catch (error) {
      if (!mounted) return;
      final reason = SourceRuntime.describeError(error);
      setState(() {
        _messageFailed = true;
        _message = '导入 LX 脚本失败：$reason';
      });
      Toast.show('导入失败：$reason', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 选一个本地的洛雪脚本文件并导入。
  Future<void> _pickLxFile() async {
    try {
      final picked = (await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['js', 'txt'],
      ))
              ?.files ??
          const <PlatformFile>[];
      if (picked.isEmpty) return;
      final path = picked.first.path;
      if (path == null) {
        Toast.show('读不到这个文件', type: ToastType.error);
        return;
      }
      final text = await File(path).readAsString();
      await _importLxText(text, sourceUrl: path);
    } catch (error) {
      Toast.show('读取脚本失败：$error', type: ToastType.error);
    }
  }

  Future<void> _importLxFromUrl(String url) async {
    setState(() => _busy = true);
    try {
      final text = await _downloadText(url);
      setState(() => _busy = false);
      await _importLxText(text, sourceUrl: url);
    } catch (error) {
      if (!mounted) return;
      final reason = _friendlyNetError(error);
      setState(() {
        _busy = false;
        _messageFailed = true;
        _message = '下载 LX 脚本失败：$reason';
      });
      Toast.show('下载 LX 脚本失败：$reason', type: ToastType.error);
    }
  }

  Widget _lxSection(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const _SectionTitle('取链源（洛雪 LX）'),
            const SizedBox(width: 8),
            Text(
              '${_lxRecords.length} 个 · 启用 ${_lxRecords.where((r) => r.enabled).length}',
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        Text(
          '洛雪脚本只补最后一步：MusicFree 插件找不到播放地址时，用它按平台曲目 id 出一个地址。'
          '它不参与搜索、榜单与歌单。',
          style: TextStyle(
            fontSize: 12.5,
            height: 1.6,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        if (_lxRecords.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow.withValues(alpha: .55),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: colorScheme.outlineVariant.withValues(alpha: .4),
              ),
            ),
            child: Text(
              '还没有取链源。很多 MusicFree 插件能搜到歌却拿不到地址（平台接口要签名或被限流），'
              '这时补一个洛雪脚本就能播了 —— 点上方「添加音源」，选「洛雪取链脚本」。',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.6,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          )
        else
          for (var i = 0; i < _lxRecords.length; i++) ...<Widget>[
            _lxCard(context, _lxRecords[i]),
            if (i != _lxRecords.length - 1) const SizedBox(height: 10),
          ],
      ],
    );
  }

  Widget _lxCard(BuildContext context, LxScriptRecord record) {
    final colorScheme = Theme.of(context).colorScheme;
    final probing = _lxProbing.contains(record.id);
    final probe = _lxProbe[record.id];
    final failed = probe != null && !probe.startsWith('可用');
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow.withValues(alpha: .6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: .45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              _IconBox(
                icon: Icons.link_rounded,
                color: record.enabled
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _lxNameOf(record),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _lxMetaOf(record).isEmpty ? '洛雪自定义源' : _lxMetaOf(record),
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: probing ? null : () => _probeLx(record),
                child: Text(probing ? '检测中…' : '检测'),
              ),
              Switch(
                value: record.enabled,
                onChanged: _busy ? null : (value) => _toggleLx(record, value),
              ),
              IconButton(
                tooltip: '删除',
                onPressed: _busy ? null : () => _removeLx(record),
                icon: const Icon(Icons.delete_outline_rounded, size: 19),
              ),
            ],
          ),
          if (probe != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              probe,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: failed ? colorScheme.error : colorScheme.primary,
              ),
            ),
          ],
          if (record.sourceUrl != null) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              record.sourceUrl!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: colorScheme.onSurfaceVariant.withValues(alpha: .8),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _installedSection(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final enabledCount = _plugins.where((p) => p.enabled).length;
    final nonMusic = _plugins
        .where((p) => _flavorOf(p).flavor == SourceFlavor.nonMusic)
        .toList(growable: false);
    final musicCount = _plugins.length - nonMusic.length;
    final visible = _nonMusicOnly ? nonMusic : _plugins;
    final items = _buildSourceItems(visible);
    final limit = _showAllPlugins || _nonMusicOnly
        ? items.length
        : math.min(6, items.length);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const _SectionTitle('找歌源（MusicFree 插件）'),
            const SizedBox(width: 8),
            Text(
              _nonMusicOnly
                  ? '只看非音乐 ${nonMusic.length} 个'
                        ' · 启用 ${nonMusic.where((p) => p.enabled).length}'
                        ' · 聚合卡内只显示这几条'
                  : '${_plugins.length} 个 · 启用 $enabledCount'
                        ' · 音乐 $musicCount · 非音乐 ${nonMusic.length}',
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: _checking ? null : _checkUpdates,
              icon: const Icon(Icons.sync_rounded, size: 16),
              label: const Text('检查更新'),
            ),
          ],
        ),
        Text(
          '负责搜索、榜单、歌单；它拿不到播放地址时，由下面的取链源补上。'
          '标为非音乐的源不进搜索、不进发现页，只关不删。',
          style: TextStyle(fontSize: 12.5, color: colorScheme.onSurfaceVariant),
        ),
        if (nonMusic.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          _nonMusicBanner(context, nonMusic),
        ],
        if (_autoUpdate != null) ...<Widget>[
          const SizedBox(height: 10),
          _autoUpdateBar(context),
        ],
        const SizedBox(height: 12),
        if (visible.isEmpty)
          _emptyCard(context)
        else
          for (var i = 0; i < limit; i++) ...<Widget>[
            if (items[i] case final InstalledPlugin plugin)
              _sourceCard(plugin, items.length, i)
            else if (items[i] case (
              final SourceGroup group,
              final List<InstalledPlugin> members,
            ))
              _groupCard(group, members),
            if (i != limit - 1) const SizedBox(height: 12),
          ],
        if (items.length > 6 && !_nonMusicOnly)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () =>
                  setState(() => _showAllPlugins = !_showAllPlugins),
              child: Text(
                _showAllPlugins ? '收起，只看前 6 个' : '展开全部 ${items.length} 个',
              ),
            ),
          ),
      ],
    );
  }

  Widget _sourceCard(InstalledPlugin plugin, int total, int index) {
    final flavor = _flavorOf(plugin);
    final manual = flavor.manual;
    return _SourceCard(
      plugin: plugin,
      busy: _busy,
      platforms: _platformsOf(plugin),
      preferredPlatforms: _preferredPlatformsOf(plugin.id),
      hasUpdate: _updates.containsKey(plugin.id),
      canUp: index > 0,
      canDown: index < total - 1,
      probing: _mfProbing.contains(plugin.id),
      probe: _mfProbe[plugin.id],
      light: _probes[plugin.id],
      flavor: flavor,
      isManualFlavor: manual,
      onSetFlavor: (value) => _setFlavor(plugin, value),
      onOpen: () => _manageSingle(plugin),
      onDetail: () => _openDetail(plugin),
      onProbe: () => _probePlugin(plugin),
      onToggle: (value) => _toggle(plugin, value),
      onUp: () => _move(plugin, -1),
      onDown: () => _move(plugin, 1),
      onPrefer: () => _setPreferredEverywhere(plugin),
      onClearPrefer: () => _clearPreferred(plugin),
      onRemove: () => _remove(plugin),
    );
  }

  /// 把「插件顺序」合并成「插件或聚合卡」的条目顺序。
  List<Object> _buildSourceItems(List<InstalledPlugin> plugins) {
    final byId = <String, InstalledPlugin>{
      for (final plugin in _plugins) plugin.id: plugin,
    };
    final items = <Object>[];
    final addedGroups = <String>{};
    for (final plugin in plugins) {
      final group = _groupOf(plugin.id);
      if (group == null) {
        items.add(plugin);
        continue;
      }
      if (!addedGroups.add(group.id)) continue;
      final members = <InstalledPlugin>[
        for (final id in group.sourceIds)
          if (byId[id] != null && plugins.contains(byId[id])) byId[id]!,
      ];
      if (members.isEmpty) {
        items.add(plugin);
        continue;
      }
      items.add((group, members));
    }
    return items;
  }

  /// 非音乐源的黄条：说明影响、给一键关掉、给逐个看。
  Widget _nonMusicBanner(BuildContext context, List<InstalledPlugin> nonMusic) {
    final colorScheme = Theme.of(context).colorScheme;
    final enabled = nonMusic.where((p) => p.enabled).toList(growable: false);
    const amber = Color(0xFFB07A00);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: amber.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: amber.withValues(alpha: .28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(Icons.info_outline_rounded, size: 16, color: amber),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _nonMusicOnly
                  ? '当前只显示这 ${nonMusic.length} 个非音乐源'
                        '（其中 ${enabled.length} 个还开着）。'
                        '聚合卡里也只列这几条，点「回到全部源」看全部。'
                  : enabled.isEmpty
                  ? '检测到 ${nonMusic.length} 个非音乐源（DJ / 电台 / 听书一类），已全部关闭。'
                        '它们不进搜索，需要时随时可以打开。'
                  : '检测到 ${nonMusic.length} 个非音乐源（DJ / 电台 / 听书一类），'
                        '其中 ${enabled.length} 个还开着。它们搜不到歌、基本取不到地址，'
                        '关掉能让搜索和取链更快。',
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: colorScheme.onSurface.withValues(alpha: .82),
              ),
            ),
          ),
          if (enabled.isNotEmpty)
            TextButton(
              onPressed: _busy ? null : () => _disableAll(nonMusic),
              child: const Text('全部关掉'),
            ),
          TextButton(
            onPressed: () => setState(() => _nonMusicOnly = !_nonMusicOnly),
            child: Text(_nonMusicOnly ? '回到全部源' : '逐个看'),
          ),
        ],
      ),
    );
  }

  Future<void> _disableAll(List<InstalledPlugin> nonMusic) async {
    final store = _store;
    if (store == null) return;
    for (final plugin in nonMusic) {
      if (plugin.enabled) await store.setEnabled(plugin.id, false);
    }
    await _refresh();
    if (!mounted) return;
    setState(() => _message = '已关掉 ${nonMusic.length} 个非音乐源');
  }

  Widget _groupCard(SourceGroup group, List<InstalledPlugin> members) {
    final card = _GroupCard(
      group: group,
      members: members,
      busy: _busy,
      probes: _probes,
      probing: _mfProbing,
      flavors: <String, SourceFlavorInfo>{
        for (final plugin in members) plugin.id: _flavorOf(plugin),
      },
      onManage: () => _manageGroup(group, members),
      onToggle: (plugin, value) => _toggle(plugin, value),
      onProbe: _probePlugin,
      onDisableNonMusic: _disableAll,
      onDelete: () => _deleteGroup(group, members),
      onGroupToggle: (value) => _setGroupEnabled(group, members, value),
      onContextMenu: (position) => _groupCardMenu(group, members, position),
    );
    // 触屏端（手机/平板）额外给一条滑动手势：从右向左拖出「删除」块。
    // 桌面端不启用——鼠标拖拽会和「点卡身进二级」抢手势，桌面有常驻垃圾桶。
    if (AdaptiveLayout.isDesktop) return card;
    return _SwipeToDelete(
      rowId: group.id,
      openRowId: _swipeOpenId,
      onOpenChanged: (id, open) =>
          setState(() => _swipeOpenId = open ? id : null),
      onDelete: () => _deleteGroup(group, members),
      child: card,
    );
  }

  /// 整组开关：批量一次写盘，先翻列表给反馈、再重建运行时，
  /// 与整组删除同一套收尾顺序，避免「点了开关界面一动不动」的观感。
  Future<void> _setGroupEnabled(
    SourceGroup group,
    List<InstalledPlugin> members,
    bool value,
  ) async {
    final store = _store;
    if (store == null || _busy || members.isEmpty) return;
    final ids = members.map((plugin) => plugin.id).toList(growable: false);
    final wantEnabled = value ? ids.length : 0;
    if (members.where((plugin) => plugin.enabled).length == wantEnabled) return;
    final watch = Stopwatch()..start();
    setState(() {
      _busy = true;
      _plugins = <InstalledPlugin>[
        for (final plugin in _plugins)
          if (ids.contains(plugin.id)) plugin.copyWith(enabled: value) else plugin,
      ];
    });
    Toast.show(
      value ? '已启用这 ${ids.length} 个源' : '已停用这 ${ids.length} 个源',
    );
    try {
      await store.setEnabledMany(ids, value);
      LogService.instance.record(
        '整组开关：${group.name} · ${value ? '启用' : '停用'} ${ids.length} 个'
        '（写表 ${watch.elapsedMilliseconds}ms）',
        tag: 'source',
      );
      await WidgetsBinding.instance.endOfFrame;
      await _refresh();
    } catch (error) {
      LogService.instance.record(
        '整组开关失败：$error',
        level: LogLevel.error,
        tag: 'source',
      );
      Toast.show('整组开关失败：$error', type: ToastType.error);
      await _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 聚合卡右键菜单：打开面板 / 整组开关 / 一键检测 / 复制地址 / 上下移 / 删除。
  Future<void> _groupCardMenu(
    SourceGroup group,
    List<InstalledPlugin> members,
    Offset position,
  ) async {
    if (_busy || members.isEmpty) return;
    final enabled = members.where((p) => p.enabled).length;
    final allOn = enabled == members.length;
    final blockIds = group.sourceIds.toSet();
    final order = _plugins.map((plugin) => plugin.id).toList(growable: false);
    final firstIndex = order.indexWhere(blockIds.contains);
    final prevCount = firstIndex < 0
        ? 0
        : order.take(firstIndex).where((id) => !blockIds.contains(id)).length;
    final laterCount = firstIndex < 0
        ? 0
        : order.skip(firstIndex).where((id) => !blockIds.contains(id)).length;
    final canMoveUp = prevCount > 0;
    final canMoveDown = laterCount > 0;
    final value = await showCardContextMenu(
      context,
      globalPosition: position,
      items: <CardMenuItem?>[
        const CardMenuItem(id: 'manage', label: '打开管理面板'),
        CardMenuItem(
          id: 'toggle',
          label: allOn
              ? '停用整组 ${members.length} 个'
              : '启用整组 ${members.length} 个',
          trailing: '开关',
        ),
        const CardMenuItem(id: 'probe', label: '一键检测整组', trailing: '⚡'),
        CardMenuItem(
          id: 'copy',
          label: '复制聚合地址',
          enabled: group.url != null && group.url!.isNotEmpty,
        ),
        null,
        CardMenuItem(
          id: 'up',
          label: '上移',
          enabled: canMoveUp,
          trailing: '↑',
        ),
        CardMenuItem(
          id: 'down',
          label: '下移',
          enabled: canMoveDown,
          trailing: '↓',
        ),
        null,
        CardMenuItem(
          id: 'delete',
          label: '删除整组 ${members.length} 个…',
          tone: CardMenuTone.danger,
        ),
      ],
    );
    if (value == null || !mounted) return;
    switch (value) {
      case 'manage':
        await _manageGroup(group, members);
      case 'toggle':
        await _setGroupEnabled(group, members, !allOn);
      case 'probe':
        await _manageGroup(group, members, autoProbe: true);
      case 'copy':
        final url = group.url;
        if (url == null || url.isEmpty) return;
        await Clipboard.setData(ClipboardData(text: url));
        if (mounted) Toast.show('已复制聚合地址');
      case 'up':
        await _moveGroup(group, -1);
      case 'down':
        await _moveGroup(group, 1);
      case 'delete':
        await _deleteGroup(group, members);
    }
  }

  /// 聚合卡上移 / 下移：卡片顺序由顺序表里第一个成员的位置决定，
  /// 所以这里要移动「整组」在优先级顺序表里的位置，而不是组本身的顺序。
  Future<void> _moveGroup(SourceGroup group, int delta) async {
    final store = _store;
    if (store == null || _busy) return;
    final ids = _plugins.map((plugin) => plugin.id).toList(growable: true);
    final memberSet = <String>{
      for (final id in group.sourceIds)
        if (ids.contains(id)) id,
    };
    final firstIndex = ids.indexWhere(memberSet.contains);
    if (firstIndex < 0) return;
    final members = <String>[
      for (final id in ids)
        if (memberSet.contains(id)) id,
    ];
    final seq = <String>[
      for (final id in ids)
        if (!memberSet.contains(id)) id,
    ];
    var pos = 0;
    for (var i = 0; i < firstIndex; i++) {
      if (!memberSet.contains(ids[i])) pos += 1;
    }
    final next = delta < 0 ? pos - 1 : pos + 1;
    if (next < 0 || next > seq.length) return;
    final order = <String>[
      ...seq.sublist(0, next),
      ...members,
      ...seq.sublist(next),
    ];
    setState(() => _busy = true);
    try {
      await store.setOrder(order);
      await _refresh();
    } catch (error) {
      Toast.show('调整聚合卡顺序失败：$error', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 删掉一整组聚合音源：组内每个源、检测记录、各平台首选一起清掉，
  /// 最后删组本身。二次确认走设置页统一的模态对话框（桌面居中 / 窄屏底部面板）。
  Future<void> _deleteGroup(
    SourceGroup group,
    List<InstalledPlugin> members,
  ) async {
    final store = _store;
    if (store == null || _busy) return;
    final count = group.sourceIds.length;
    final clearedPlatforms = <PlatformKey>{
      for (final id in group.sourceIds) ..._preferredPlatformsOf(id),
    };
    final confirmed = await showAdaptiveChoice<bool>(
      context: context,
      title: '删除整组音源',
      maxWidth: 460,
      showCancel: false,
      builder: (dialogContext, close) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              '「${group.name}」里的 $count 个源会一起从本机移除，'
              '想找回要重新从${group.url == null ? '原地址' : _hostOf(group.url!)}导入。',
              style: TextStyle(
                fontSize: 13,
                height: 1.6,
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (clearedPlatforms.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                '另外会清掉 ${clearedPlatforms.length} 个平台指向它的首选设置。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                TextButton(
                  onPressed: () => close(false),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  ),
                  onPressed: () => close(true),
                  child: Text('删除整组 $count 个'),
                ),
              ],
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    // 整组删除是重活，分段打点：卡死时能一眼看出卡在哪一步。
    final watch = Stopwatch()..start();
    LogService.instance.record(
      '删除整组开始：${group.name} · $count 个源',
      tag: 'source',
    );
    try {
      // 批量一次写盘：逐个 remove 会把整份插件表反复解码/编码，几十次就卡死。
      await store.removeMany(group.sourceIds);
      LogService.instance.record(
        '删除整组：插件表已写入（${watch.elapsedMilliseconds}ms）',
        tag: 'source',
      );
      await _probeStore?.clearMany(group.sourceIds);
      await _routing?.forgetMany(group.sourceIds);
      await _groupStore?.remove(group.id);
      LogService.instance.record(
        '删除整组：检测记录/首选/分组已清理（${watch.elapsedMilliseconds}ms）',
        tag: 'source',
      );
      _syncRouting();
      // 先让卡片立刻消失、把结果告诉用户，再去重建运行时（QuickJS 初始化较慢，
      // 放在后面等待，避免「点了确认之后界面一动不动」的卡死观感）。
      if (mounted) {
        setState(() {
          _swipeOpenId = null;
          _plugins = store.load();
          _groups = _groupStore?.load() ?? _groups;
        });
        Toast.show('已删除「${group.name}」整组 $count 个源');
      }
      // 等这一帧真的画出来，再进入较慢的运行时重建。
      await WidgetsBinding.instance.endOfFrame;
      await _refresh();
      LogService.instance.record(
        '删除整组完成：${group.name} · ${watch.elapsedMilliseconds}ms',
        tag: 'source',
      );
    } catch (error) {
      LogService.instance.record(
        '删除整组失败：$error',
        level: LogLevel.error,
        tag: 'source',
      );
      Toast.show('删除失败：$error', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _hostOf(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    return host.isEmpty ? url : host;
  }

  /// 二级视图：一组源浮在模态对话框里，不占版面、不推走下面的分组。
  Future<void> _manageGroup(
    SourceGroup group,
    List<InstalledPlugin> members, {
    bool autoProbe = false,
  }) async {
    await showSourceGroupDialog(
      context,
      title: group.name,
      members: members,
      flavors: <String, SourceFlavorInfo>{
        for (final plugin in members) plugin.id: _flavorOf(plugin),
      },
      probes: _probes,
      probing: _mfProbing,
      busy: _busy,
      onToggle: _toggle,
      onProbe: _probePlugin,
      onDisableNonMusic: _disableAll,
      autoProbe: autoProbe,
    );
    if (mounted) setState(() {});
  }

  /// 单源卡也走同一个对话框：只有一个源时不出筛选行，只留一行 + 完成。
  Future<void> _manageSingle(InstalledPlugin plugin) async {
    await showSourceGroupDialog(
      context,
      title: plugin.manifest.name,
      subtitle:
          '${plugin.manifest.isLxScript ? '洛雪' : 'MusicFree'} · v${plugin.manifest.version} · ${plugin.id}',
      members: <InstalledPlugin>[plugin],
      flavors: <String, SourceFlavorInfo>{plugin.id: _flavorOf(plugin)},
      probes: _probes,
      probing: _mfProbing,
      busy: _busy,
      onToggle: _toggle,
      onProbe: _probePlugin,
      onDisableNonMusic: _disableAll,
    );
    if (mounted) setState(() {});
  }

  /// 检测一个 MusicFree 插件：搜一首 → 取一次链，告诉用户它到底能不能听。
  ///
  /// 灯的口径（用户拍板）：绿灯只看「能不能搜到歌」。取链大多靠洛雪兜底，
  /// 把它算进 MF 的灯会把能用的找歌源误判成坏的。
  ///
  /// 返回这次写下的结论，供二级面板自己刷灯（面板不随页面 setState 重建）。
  Future<SourceProbe?> _probePlugin(InstalledPlugin plugin) async {
    if (_mfProbing.contains(plugin.id)) return null;
    setState(() => _mfProbing.add(plugin.id));
    try {
      final songs = await SourceRuntime.searchInSource(
        plugin.id,
        '周杰伦',
        limit: 3,
      );
      if (songs.isEmpty) {
        const reason = '搜不到结果，可能已失效或只支持特定内容';
        final probe = SourceProbe(
          light: SourceLight.red,
          reason: reason,
          at: DateTime.now(),
        );
        if (!mounted) return probe;
        setState(() => _mfProbe[plugin.id] = '搜索没有结果，这个插件可能已失效或只支持特定内容');
        await _recordProbe(plugin.id, probe);
        return probe;
      }
      final track =
          SourceRuntime.trackFor(songs.first) ??
          SourceRuntime.trackFromSongId(songs.first);
      if (track == null) {
        const reason = '搜到结果但曲目信息不完整';
        final probe = SourceProbe(
          light: SourceLight.green,
          reason: reason,
          at: DateTime.now(),
          hits: songs.length,
        );
        if (!mounted) return probe;
        setState(
          () => _mfProbe[plugin.id] = '搜到 ${songs.length} 首，但曲目信息不完整，取不了地址',
        );
        await _recordProbe(plugin.id, probe);
        return probe;
      }
      try {
        final resolved = await SourceRuntime.ensure().then(
          (manager) => manager.resolve(
            track,
            quality: Quality.q128,
            allowCrossSource: true,
          ),
        );
        final probe = SourceProbe(
          light: SourceLight.green,
          reason: '搜到 ${songs.length} 首，取链成功（${resolved.quality.key}）',
          at: DateTime.now(),
          hits: songs.length,
        );
        if (!mounted) return probe;
        setState(() {
          _mfProbe[plugin.id] =
              '搜索 ✓ ${songs.length} 首 · 取链 ✓ ${resolved.quality.key}';
        });
        await _recordProbe(plugin.id, probe);
        return probe;
      } on SourceFailure catch (failure) {
        final probe = SourceProbe(
          light: SourceLight.green,
          reason: '搜到 ${songs.length} 首，地址取不到：${failure.message}',
          at: DateTime.now(),
          hits: songs.length,
        );
        if (!mounted) return probe;
        setState(
          () => _mfProbe[plugin.id] =
              '搜索 ✓ ${songs.length} 首 · 取链 ✗ ${failure.message}',
        );
        await _recordProbe(plugin.id, probe);
        return probe;
      }
    } catch (error) {
      final reason = '检测失败：${SourceRuntime.describeError(error)}';
      final probe = SourceProbe(
        light: SourceLight.red,
        reason: reason,
        at: DateTime.now(),
      );
      if (!mounted) return probe;
      setState(() => _mfProbe[plugin.id] = reason);
      await _recordProbe(plugin.id, probe);
      return probe;
    } finally {
      if (mounted) setState(() => _mfProbing.remove(plugin.id));
    }
  }

  Widget _emptyCard(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow.withValues(alpha: .55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: .4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '还没有安装任何音源',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '应用本身不带内容。点右上角「添加音源」，粘贴你自己的插件地址或选本地脚本文件，'
            '才能搜索、看榜单、听歌。',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.6,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _messageRow(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final color = _messageFailed
        ? colorScheme.error
        : colorScheme.onSurfaceVariant;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(
          _messageFailed
              ? Icons.error_outline_rounded
              : Icons.check_circle_outline,
          size: 16,
          color: color,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            _message!,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }

  Widget _notes(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    const lines = <String>[
      '列表顺序就是同名歌曲的优先顺序，靠上的插件先被尝试。',
      '音源失效多半是接口换了或需要登录态，换插件比重装软件管用。',
      '支持 MusicFree 插件协议；洛雪式 .js 脚本只用于取播放地址兜底。',
      '本软件不提供、不推荐任何音源，内容由你自己导入，请遵守当地法律与平台条款。',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '· $line',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.6,
                color: colorScheme.onSurfaceVariant.withValues(alpha: .9),
              ),
            ),
          ),
      ],
    );
  }
}

// ============================================================== 组件

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 14.5,
        fontWeight: FontWeight.w700,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
  }
}

class _IconBox extends StatelessWidget {
  const _IconBox({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(icon, size: 18, color: color),
    );
  }
}

/// 可点的横向条目：悬停时整条泛浅色 + 描边，鼠标移开恢复。
class _HoverTile extends StatefulWidget {
  const _HoverTile({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<_HoverTile> createState() => _HoverTileState();
}

class _HoverTileState extends State<_HoverTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: widget.onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            decoration: BoxDecoration(
              color: _hover
                  ? colorScheme.primary.withValues(alpha: .07)
                  : colorScheme.surfaceContainerLow.withValues(alpha: .55),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: _hover
                    ? colorScheme.primary.withValues(alpha: .45)
                    : colorScheme.outlineVariant.withValues(alpha: .40),
              ),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// 已安装音源卡片：悬停抬起 + 阴影 + 左侧亮条。
class _SourceCard extends StatefulWidget {
  const _SourceCard({
    required this.plugin,
    required this.busy,
    required this.platforms,
    required this.preferredPlatforms,
    required this.hasUpdate,
    required this.canUp,
    required this.canDown,
    required this.probing,
    required this.probe,
    required this.light,
    required this.flavor,
    required this.isManualFlavor,
    required this.onSetFlavor,
    required this.onOpen,
    required this.onDetail,
    required this.onProbe,
    required this.onToggle,
    required this.onUp,
    required this.onDown,
    required this.onPrefer,
    required this.onClearPrefer,
    required this.onRemove,
  });

  final InstalledPlugin plugin;
  final bool busy;
  final List<PlatformKey> platforms;
  final List<PlatformKey> preferredPlatforms;
  final bool hasUpdate;
  final bool canUp;
  final bool canDown;
  final bool probing;
  final String? probe;
  final SourceProbe? light;
  final SourceFlavorInfo flavor;
  final bool isManualFlavor;
  final ValueChanged<SourceFlavor?> onSetFlavor;
  final VoidCallback onOpen;
  final VoidCallback onDetail;
  final VoidCallback onProbe;
  final ValueChanged<bool> onToggle;
  final VoidCallback onUp;
  final VoidCallback onDown;
  final VoidCallback onPrefer;
  final VoidCallback onClearPrefer;
  final VoidCallback onRemove;

  @override
  State<_SourceCard> createState() => _SourceCardState();
}

class _SourceCardState extends State<_SourceCard> {
  bool _hover = false;

  /// 卡片副标题下的一句话：为什么被判成非音乐 / 上次检测为什么红。
  String? get _flavorNote {
    final flavor = widget.flavor;
    if (flavor.flavor == SourceFlavor.nonMusic || flavor.manual) {
      return flavor.reason;
    }
    final light = widget.light;
    if (light != null && light.light == SourceLight.red) return light.reason;
    return null;
  }

  /// 「⋯」与右键共用的菜单动作（同一份定义，避免两边功能不一致）。
  _SourceMenuActions _actionsFor({required bool isPreferred}) =>
      _SourceMenuActions(
        canUp: widget.canUp,
        canDown: widget.canDown,
        isPreferred: isPreferred,
        isNonMusic: widget.flavor.flavor == SourceFlavor.nonMusic,
        isManualFlavor: widget.isManualFlavor,
        onSetFlavor: widget.onSetFlavor,
        onUp: widget.onUp,
        onDown: widget.onDown,
        onPrefer: widget.onPrefer,
        onClearPrefer: widget.onClearPrefer,
        onDetail: widget.onDetail,
        onRemove: widget.onRemove,
      );

  /// 右键在鼠标位置弹同一套菜单。
  Future<void> _openContextMenu(Offset position) async {
    if (widget.busy) return;
    final actions = _actionsFor(
      isPreferred: widget.preferredPlatforms.isNotEmpty,
    );
    final value = await showCardContextMenu(
      context,
      globalPosition: position,
      items: actions.items(),
    );
    if (value != null) actions.handle(value);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final plugin = widget.plugin;
    final manifest = plugin.manifest;
    final blocked = manifest.isLxScript;
    final isPreferred = widget.preferredPlatforms.isNotEmpty;
    final running = plugin.enabled && !blocked;
    final actions = _actionsFor(isPreferred: isPreferred);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: (details) => _openContextMenu(details.globalPosition),
      child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        transform: Matrix4.translationValues(0, _hover ? -2 : 0, 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          boxShadow: _hover
              ? <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .10),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ]
              : const <BoxShadow>[],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            hoverColor: Colors.transparent,
            onTap: widget.busy ? null : widget.onOpen,
            child: Stack(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
                  decoration: BoxDecoration(
                    color: !plugin.enabled
                        ? colorScheme.surfaceContainerLow.withValues(alpha: .28)
                        : (_hover
                              ? colorScheme.primary.withValues(alpha: .06)
                              : colorScheme.surfaceContainerLow.withValues(
                                  alpha: .55,
                                )),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _hover
                          ? colorScheme.primary.withValues(alpha: .40)
                          : colorScheme.outlineVariant.withValues(alpha: .40),
                    ),
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 38,
                        height: 38,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: colorScheme.onSurface.withValues(
                            alpha: _hover ? .10 : .06,
                          ),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.music_note_rounded,
                          size: 20,
                          color: colorScheme.onSurface.withValues(alpha: .75),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Flexible(
                                  child: Text(
                                    manifest.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: plugin.enabled
                                          ? colorScheme.onSurface
                                          : colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _Pill(
                                  text: blocked ? '洛雪' : 'MusicFree',
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                if (widget.flavor.flavor ==
                                    SourceFlavor.nonMusic) ...<Widget>[
                                  const SizedBox(width: 6),
                                  const _Pill(
                                    text: '非音乐',
                                    color: Color(0xFF9A6B00),
                                  ),
                                ],
                                if (isPreferred) ...<Widget>[
                                  const SizedBox(width: 6),
                                  _Pill(text: '优先', color: colorScheme.primary),
                                ],
                                if (widget.hasUpdate) ...<Widget>[
                                  const SizedBox(width: 6),
                                  _Pill(
                                    text: '有新版本',
                                    color: const Color(0xFFE0A100),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: <Widget>[
                                _LightDot(probe: widget.light),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    '${running ? '运行中' : (blocked ? '未接入' : '已关闭')}'
                                    ' · v${manifest.version}'
                                    ' · ${manifest.qualities.length} 档音质',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (_flavorNote != null) ...<Widget>[
                              const SizedBox(height: 4),
                              Text(
                                _flavorNote!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color:
                                      widget.flavor.flavor ==
                                          SourceFlavor.nonMusic
                                      ? const Color(0xFF9A6B00)
                                      : colorScheme.onSurfaceVariant.withValues(
                                          alpha: .8,
                                        ),
                                ),
                              ),
                            ],
                            if (widget.platforms.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 10,
                                runSpacing: 4,
                                children: <Widget>[
                                  for (final platform in widget.platforms)
                                    _PlatformDot(label: platform.label),
                                ],
                              ),
                            ],
                            if (widget.probe != null) ...<Widget>[
                              const SizedBox(height: 8),
                              Text(
                                widget.probe!,
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.5,
                                  color: widget.probe!.contains('✗')
                                      ? colorScheme.error
                                      : colorScheme.primary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: widget.busy || widget.probing
                            ? null
                            : widget.onProbe,
                        child: Text(widget.probing ? '检测中…' : '检测'),
                      ),
                      Switch(
                        value: plugin.enabled,
                        onChanged: widget.busy
                            ? null
                            : (value) => widget.onToggle(value),
                      ),
                      _CardMenu(actions: actions),
                    ],
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 14,
                  bottom: 14,
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: running
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant.withValues(alpha: .25),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// 状态灯小圆点：绿=最近检测成功，红=失败，灰=没检测过。
/// 灰色只表示「没测过」，关闭态由开关 + 「已关闭」文字表达，免得两种含义混一起。
class _LightDot extends StatelessWidget {
  const _LightDot({required this.probe, this.size = 7});

  final SourceProbe? probe;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final probe = this.probe;
    final color = switch (probe?.light) {
      SourceLight.green => const Color(0xFF22A06B),
      SourceLight.red => colorScheme.error,
      _ => colorScheme.onSurfaceVariant.withValues(alpha: .45),
    };
    final at = probe?.at;
    final message = probe == null
        ? '还没检测过，点「检测」跑一次'
        : '${at == null ? '' : '${at.month}/${at.day} '
                        '${at.hour.toString().padLeft(2, '0')}:'
                        '${at.minute.toString().padLeft(2, '0')} · '}'
              '${probe.reason}';
    return Tooltip(
      message: message,
      waitDuration: const Duration(milliseconds: 350),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      ),
    );
  }
}

/// 聚合卡：一次导入的一批源只占一张卡，最多三行高。
///
/// 二级逐源清单不再内联展开（那会把下面的分组全推走、要滚很久），
/// 改成点「管理 N 个源」浮成模态对话框，卡片本身高度固定。
class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.group,
    required this.members,
    required this.busy,
    required this.probes,
    required this.probing,
    required this.flavors,
    required this.onManage,
    required this.onToggle,
    required this.onProbe,
    required this.onDisableNonMusic,
    required this.onDelete,
    required this.onGroupToggle,
    this.onContextMenu,
  });

  final SourceGroup group;
  final List<InstalledPlugin> members;
  final bool busy;
  final Map<String, SourceProbe> probes;
  final Set<String> probing;
  final Map<String, SourceFlavorInfo> flavors;
  final VoidCallback onManage;
  final void Function(InstalledPlugin plugin, bool value) onToggle;
  final ValueChanged<InstalledPlugin> onProbe;
  final void Function(List<InstalledPlugin> nonMusic) onDisableNonMusic;

  /// 整组删除。桌面上是卡右侧那枚垃圾桶，触屏端是左滑露出的删除块。
  final VoidCallback onDelete;

  /// 整组开关：半态/全关点一下 = 全开，全开点一下 = 全关。
  final ValueChanged<bool> onGroupToggle;

  /// 右键菜单（全局坐标），菜单项由页面统一弹。
  final ValueChanged<Offset>? onContextMenu;

  /// 卡面标题：组名里那对「（N 个）」按当前实际成员数改写，
  /// 免得「逐个看」只剩 4 个源时标题还写着 18 个。
  String get _title {
    final count = members.length;
    final patched = group.name.replaceFirstMapped(
      RegExp(r'（\s*\d+\s*个\s*）'),
      (_) => '（$count 个）',
    );
    return patched == group.name ? '${group.name}（$count 个）' : patched;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final music = members
        .where((p) => flavors[p.id]?.flavor != SourceFlavor.nonMusic)
        .length;
    final green = members
        .where((p) => probes[p.id]?.light == SourceLight.green)
        .length;
    final red = members
        .where((p) => probes[p.id]?.light == SourceLight.red)
        .length;
    final untested = members.length - green - red;
    final enabled = members.where((p) => p.enabled).length;

    return LayoutBuilder(
      builder: (context, constraints) {
        // 窄屏（手机 / 小平板）空间不够：撤掉「N 源」文字按钮，
        // 卡身点击照样进二级；开关与垃圾桶保留在最右。
        final narrow = constraints.maxWidth < 560;
        final card = Container(
          height: 84,
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow.withValues(alpha: .55),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: .40),
            ),
          ),
          // 卡身（图标 + 文字）点击进二级；右侧按钮各自独立命中，
          // 不再让整卡的 InkWell 盖住垃圾桶——Windows 上嵌套 InkWell
          // 会把点击让给外层，删不动的观感就是这么来的。
          child: Row(
            children: <Widget>[
              Expanded(
                child: InkWell(
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(12),
                  ),
                  splashColor: Colors.transparent,
                  highlightColor: Colors.transparent,
                  onTap: onManage,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 38,
                          height: 38,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: colorScheme.onSurface.withValues(alpha: .06),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.layers_rounded,
                            size: 20,
                            color: colorScheme.onSurface.withValues(alpha: .75),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Flexible(
                                    child: Text(
                                      _title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  const _Pill(
                                    text: '聚合',
                                    color: Color(0xFF4A6B8A),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '音乐 $music · 非音乐 ${members.length - music}'
                                ' · 启用 $enabled',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 3),
                              _lightStats(
                                context,
                                green: green,
                                untested: untested,
                                red: red,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (!narrow)
                TextButton(
                  onPressed: onManage,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 32),
                    textStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  child: Text('${members.length} 源'),
                ),
              const SizedBox(width: 8),
              _GroupSwitch(
                enabled: enabled,
                total: members.length,
                disabled: busy,
                onChanged: onGroupToggle,
              ),
              const SizedBox(width: 4),
              _GroupDeleteButton(disabled: busy, onTap: onDelete),
              const SizedBox(width: 12),
            ],
          ),
        );
        if (onContextMenu == null) return card;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onSecondaryTapDown: (details) => onContextMenu!(details.globalPosition),
          child: card,
        );
      },
    );
  }

  /// 卡面健康统计：灯口径与逐源行一致，只做计数不占第二张卡。
  Widget _lightStats(
    BuildContext context, {
    required int green,
    required int untested,
    required int red,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    Widget dot(Color color) => Container(
      width: 5,
      height: 5,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
    Widget piece(Color color, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        dot(color),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(fontSize: 11, color: colorScheme.onSurfaceVariant),
        ),
      ],
    );
    final grey = colorScheme.onSurfaceVariant.withValues(alpha: .45);
    return Row(
      children: <Widget>[
        piece(const Color(0xFF22A06B), '$green 有结果'),
        const SizedBox(width: 10),
        piece(grey, '$untested 没测'),
        if (red > 0) ...[
          const SizedBox(width: 10),
          piece(colorScheme.error, '$red 失败'),
        ],
      ],
    );
  }
}

/// 聚合卡的整组启用/停用开关（三态）。
///
/// 口径（用户拍板）：全开=实心、全关=空、部分=半态（中间横条）；
/// 点半态或全关 = 全开，点全开 = 全关。命中区 52×32，
/// 轨道 44×24、圆点 20，跟前后的「N 源」「垃圾桶」同一行不打架。
class _GroupSwitch extends StatefulWidget {
  const _GroupSwitch({
    required this.enabled,
    required this.total,
    required this.disabled,
    required this.onChanged,
  });

  final int enabled;
  final int total;
  final bool disabled;
  final ValueChanged<bool> onChanged;

  @override
  State<_GroupSwitch> createState() => _GroupSwitchState();
}

class _GroupSwitchState extends State<_GroupSwitch> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = widget.total;
    final enabled = widget.enabled;
    final allOn = total > 0 && enabled == total;
    final allOff = enabled == 0;
    final mixed = !allOn && !allOff;

    final accent = scheme.primary;
    final trackColor = allOn
        ? accent
        : mixed
        ? accent.withValues(alpha: .16)
        : Colors.transparent;
    final borderColor = allOn
        ? Colors.transparent
        : mixed
        ? accent.withValues(alpha: .42)
        : scheme.onSurface.withValues(alpha: _hover ? .45 : .28);
    final knobColor = allOn
        ? scheme.onPrimary
        : allOff
        ? scheme.onSurface.withValues(alpha: _hover ? .55 : .38)
        : accent;
    final barColor = accent;
    final alignment = allOn
        ? Alignment.centerRight
        : allOff
        ? Alignment.centerLeft
        : Alignment.center;

    final message = allOn
        ? '整组 $total 个已全部启用，点一下全关'
        : allOff
        ? '整组 $total 个已全部停用，点一下全开'
        : '组内 $enabled/$total 个启用，点一下全开';

    return Tooltip(
      message: message,
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: widget.disabled
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.disabled ? null : () => widget.onChanged(!allOn),
          child: SizedBox(
            width: 52,
            height: 32,
            child: Center(
              child: Container(
                width: 44,
                height: 24,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: trackColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: borderColor,
                    width: widget.disabled ? 1 : 1.2,
                  ),
                ),
                child: AnimatedAlign(
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOut,
                  alignment: alignment,
                  child: mixed
                      ? Container(
                          width: 10,
                          height: 2.5,
                          decoration: BoxDecoration(
                            color: barColor,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        )
                      : Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: knobColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 聚合卡的整组删除按钮。
///
/// 用 `GestureDetector(behavior: opaque)` 而不是 IconButton：这颗按钮嵌在
/// 一张本身可点击的卡里，Windows 上嵌套的 InkWell 有时收不到点击、会
/// 穿透给卡身（实测点它会打开二级对话框）。命中区 48×48、图标 19，
/// 与洛雪卡那枚删除按钮同一尺寸。
class _GroupDeleteButton extends StatefulWidget {
  const _GroupDeleteButton({required this.disabled, required this.onTap});

  final bool disabled;
  final VoidCallback onTap;

  @override
  State<_GroupDeleteButton> createState() => _GroupDeleteButtonState();
}

class _GroupDeleteButtonState extends State<_GroupDeleteButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = widget.disabled
        ? scheme.onSurface.withValues(alpha: .28)
        : (_hover ? scheme.error : scheme.onSurface.withValues(alpha: .55));
    return Tooltip(
      message: '删除整组',
      child: MouseRegion(
        cursor: widget.disabled
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.disabled ? null : widget.onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _hover && !widget.disabled
                      ? scheme.error.withValues(alpha: .10)
                      : Colors.transparent,
                ),
                child: Icon(
                  Icons.delete_forever_rounded,
                  size: 19,
                  color: color,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 触屏端的「从右向左滑出删除块」。
///
/// 只在手机 / 平板上包住聚合卡（桌面端有常驻垃圾桶，鼠标拖拽会和
/// 「点卡身进二级」抢手势）。露出宽 88，拖过一半或速度超 300 就停在
/// 全开位，否则回弹；打开状态下点卡身先收起，不进二级。
class _SwipeToDelete extends StatefulWidget {
  const _SwipeToDelete({
    required this.rowId,
    required this.openRowId,
    required this.onOpenChanged,
    required this.onDelete,
    required this.child,
  });

  final String rowId;

  /// 父级记录的唯一「打开中」行，保证同一时间只有一行是开的。
  final String? openRowId;
  final void Function(String rowId, bool open) onOpenChanged;
  final VoidCallback onDelete;
  final Widget child;

  @override
  State<_SwipeToDelete> createState() => _SwipeToDeleteState();
}

class _SwipeToDeleteState extends State<_SwipeToDelete> {
  static const double _actionWidth = 88;
  static const double _velocityThreshold = 300;

  double _offset = 0;
  bool _dragging = false;

  bool get _shouldOpen => widget.openRowId == widget.rowId;

  @override
  void initState() {
    super.initState();
    if (_shouldOpen) _offset = -_actionWidth;
  }

  @override
  void didUpdateWidget(covariant _SwipeToDelete oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.openRowId != widget.openRowId) {
      _offset = _shouldOpen ? -_actionWidth : 0;
    }
  }

  void _update(DragUpdateDetails details) {
    final delta = details.primaryDelta ?? 0;
    setState(() {
      _dragging = true;
      _offset = (_offset + delta).clamp(-_actionWidth, 0).toDouble();
    });
  }

  void _end(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final open = _offset < -_actionWidth / 2 || velocity < -_velocityThreshold;
    setState(() {
      _dragging = false;
      _offset = open ? -_actionWidth : 0;
    });
    widget.onOpenChanged(widget.rowId, open);
  }

  void _reset() {
    setState(() {
      _dragging = false;
      _offset = 0;
    });
    widget.onOpenChanged(widget.rowId, false);
  }

  void _close() {
    setState(() => _offset = 0);
    widget.onOpenChanged(widget.rowId, false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final open = _offset < 0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: GestureDetector(
        behavior: HitTestBehavior.deferToChild,
        onHorizontalDragUpdate: _update,
        onHorizontalDragEnd: _end,
        onHorizontalDragCancel: _reset,
        child: Stack(
          children: <Widget>[
            if (open)
              Positioned.fill(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Material(
                    color: scheme.error,
                    child: InkWell(
                      onTap: widget.onDelete,
                      child: SizedBox(
                        width: _actionWidth,
                        height: double.infinity,
                        child: Center(
                          child: Text(
                            '删除',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: scheme.onError,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            AnimatedContainer(
              duration: _dragging
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              transform: Matrix4.translationValues(_offset, 0, 0),
              child: Stack(
                fit: StackFit.passthrough,
                children: <Widget>[
                  widget.child,
                  if (open)
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _close,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 单源卡的菜单内容与动作。
///
/// 「⋯」按钮与右键共用这一份：右键不再另做一套，免得两边功能走形。
class _SourceMenuActions {
  const _SourceMenuActions({
    required this.canUp,
    required this.canDown,
    required this.isPreferred,
    required this.onUp,
    required this.onDown,
    required this.onPrefer,
    required this.onClearPrefer,
    required this.onRemove,
    this.isNonMusic = false,
    this.isManualFlavor = false,
    this.onSetFlavor,
    this.onDetail,
  });

  final bool canUp;
  final bool canDown;
  final bool isPreferred;
  final VoidCallback onUp;
  final VoidCallback onDown;
  final VoidCallback onPrefer;
  final VoidCallback onClearPrefer;
  final VoidCallback onRemove;
  final bool isNonMusic;
  final bool isManualFlavor;
  final ValueChanged<SourceFlavor?>? onSetFlavor;
  final VoidCallback? onDetail;

  void handle(String value) {
    switch (value) {
      case 'detail':
        onDetail?.call();
      case 'up':
        onUp();
      case 'down':
        onDown();
      case 'prefer':
        onPrefer();
      case 'unprefer':
        onClearPrefer();
      case 'music':
        onSetFlavor?.call(SourceFlavor.music);
      case 'nonMusic':
        onSetFlavor?.call(SourceFlavor.nonMusic);
      case 'autoFlavor':
        onSetFlavor?.call(null);
      case 'remove':
        onRemove();
    }
  }

  List<CardMenuItem?> items() => <CardMenuItem?>[
    if (onDetail != null)
      const CardMenuItem(id: 'detail', label: '音源详情'),
    if (onDetail != null) null,
    CardMenuItem(id: 'up', label: '提高优先级', enabled: canUp, trailing: '↑'),
    CardMenuItem(id: 'down', label: '降低优先级', enabled: canDown, trailing: '↓'),
    null,
    const CardMenuItem(id: 'prefer', label: '设为各平台首选'),
    if (isPreferred) const CardMenuItem(id: 'unprefer', label: '取消首选'),
    null,
    if (!isNonMusic)
      const CardMenuItem(id: 'nonMusic', label: '标为非音乐源（不进搜索）'),
    if (isNonMusic) const CardMenuItem(id: 'music', label: '标为音乐源（进搜索）'),
    if (isManualFlavor)
      const CardMenuItem(id: 'autoFlavor', label: '恢复自动判定'),
    null,
    const CardMenuItem(
      id: 'remove',
      label: '删除音源…',
      tone: CardMenuTone.danger,
    ),
  ];
}

class _CardMenu extends StatelessWidget {
  const _CardMenu({required this.actions});

  final _SourceMenuActions actions;

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (inner) => Tooltip(
        message: '更多',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () async {
              final box = inner.findRenderObject() as RenderBox?;
              final origin = box?.localToGlobal(Offset.zero) ?? Offset.zero;
              final anchor = box == null
                  ? origin
                  : origin + Offset(0, box.size.height);
              final value = await showCardContextMenu(
                context,
                globalPosition: anchor,
                items: actions.items(),
              );
              if (value != null) actions.handle(value);
            },
            child: const SizedBox(
              width: 36,
              height: 36,
              child: Center(
                child: Icon(Icons.more_vert_rounded, size: 18),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color.withValues(alpha: .25)),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 10.5, height: 1.2, color: color),
      ),
    );
  }
}

class _PlatformDot extends StatelessWidget {
  const _PlatformDot({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 5,
          height: 5,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colorScheme.onSurfaceVariant.withValues(alpha: .45),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(fontSize: 11.5, color: colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// 通用分段控件。
class _Segmented<T> extends StatelessWidget {
  const _Segmented({
    required this.items,
    required this.value,
    required this.onChanged,
  });

  final List<(T, String)> items;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHigh.withValues(alpha: .65),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: <Widget>[
          for (final item in items)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(item.$1),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: item.$1 == value
                        ? colorScheme.surface
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                    boxShadow: item.$1 == value
                        ? <BoxShadow>[
                            BoxShadow(
                              color: Colors.black.withValues(alpha: .06),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ]
                        : const <BoxShadow>[],
                  ),
                  child: Text(
                    item.$2,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: item.$1 == value
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: item.$1 == value
                          ? colorScheme.onSurface
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 「导入音源配置」弹窗。
class _AddSourceDialog extends StatefulWidget {
  const _AddSourceDialog({
    required this.busy,
    required this.onImportUrl,
    required this.onPickFile,
    required this.onDropFile,
  });

  final bool busy;
  final Future<void> Function(String url, SourceType? type) onImportUrl;
  final Future<bool> Function(SourceType? type) onPickFile;
  final Future<void> Function(List<int> bytes, String name, SourceType? type)
  onDropFile;

  @override
  State<_AddSourceDialog> createState() => _AddSourceDialogState();
}

class _AddSourceDialogState extends State<_AddSourceDialog> {
  int _typeIndex = 0;
  int _modeIndex = 0;
  final TextEditingController _url = TextEditingController();
  String? _pickedName;
  bool _dragging = false;

  bool get _isAuto => _typeIndex == 0;
  bool get _isLx => _typeIndex == 2;

  SourceType? get _forcedType =>
      _isAuto ? null : (_isLx ? SourceType.lxScript : SourceType.musicFree);

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      '添加音源',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
              Text(
                '两类源分工不同：找歌源负责搜索、榜单、歌单；取链源只在找不到播放地址时补一个地址。',
                style: TextStyle(
                  fontSize: 12.5,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 18),
              const _FieldLabel('音源类型'),
              const SizedBox(height: 8),
              _Segmented<int>(
                value: _typeIndex,
                items: const <(int, String)>[
                  (0, '自动识别'),
                  (1, 'MusicFree'),
                  (2, '洛雪脚本'),
                ],
                onChanged: (value) => setState(() => _typeIndex = value),
              ),
              const SizedBox(height: 18),
              const _FieldLabel('导入方式'),
              const SizedBox(height: 8),
              _Segmented<int>(
                value: _modeIndex,
                items: const <(int, String)>[(0, '在线导入'), (1, '本地导入')],
                onChanged: (value) => setState(() => _modeIndex = value),
              ),
              const SizedBox(height: 18),
              if (_modeIndex == 0) ...<Widget>[
                const _FieldLabel('音源地址'),
                const SizedBox(height: 8),
                TextField(
                  controller: _url,
                  decoration: InputDecoration(
                    hintText: 'https://…/xxx.js',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _isAuto
                      ? '自动判断是 MusicFree 插件还是洛雪脚本；支持 .js/.json 地址，也可以直接粘贴内容'
                      : (_isLx
                            ? '洛雪脚本只出播放地址，不参与搜索与榜单；支持 .js 地址，也可以直接粘贴脚本源码'
                            : '支持单脚本 .js 地址、插件清单 .json 地址，也可以直接粘贴脚本源码'),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ] else ...<Widget>[
                DropTarget(
                  onDragEntered: (_) => setState(() => _dragging = true),
                  onDragExited: (_) => setState(() => _dragging = false),
                  onDragDone: (detail) async {
                    setState(() => _dragging = false);
                    if (detail.files.isEmpty) return;
                    final file = detail.files.first;
                    try {
                      final bytes = await File(file.path).readAsBytes();
                      if (!context.mounted) return;
                      setState(() => _pickedName = file.name);
                      await widget.onDropFile(bytes, file.name, _forcedType);
                      if (context.mounted) Navigator.of(context).pop();
                    } catch (error) {
                      Toast.show('读取拖入的文件失败：$error', type: ToastType.error);
                    }
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onPickFile(_forcedType),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 26),
                      decoration: BoxDecoration(
                        color: _dragging
                            ? colorScheme.primary.withValues(alpha: .07)
                            : colorScheme.surfaceContainerLow.withValues(
                                alpha: .5,
                              ),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _dragging
                              ? colorScheme.primary.withValues(alpha: .55)
                              : colorScheme.outlineVariant,
                          width: _dragging ? 1.4 : 1,
                        ),
                      ),
                      child: Column(
                        children: <Widget>[
                          Icon(
                            Icons.folder_open_rounded,
                            size: 26,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _pickedName ?? '选择本地音源文件',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '支持 .js、.json，也可以直接把文件拖到这里',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '已选择文件时点击「确定导入」即可开始识别和导入。',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: <Widget>[
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: widget.busy ? null : _submit,
                    child: const Text('确定导入'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_modeIndex == 0) {
      final text = _url.text.trim();
      if (text.isEmpty) {
        Toast.show('先填一下音源地址');
        return;
      }
      // 直接粘脚本源码的情况：不以 http(s) 开头就当文本导入。
      if (!text.startsWith('http://') && !text.startsWith('https://')) {
        Navigator.of(context).pop();
        await _handlePastedScript(text);
        return;
      }
      Navigator.of(context).pop();
      await widget.onImportUrl(text, _forcedType);
      return;
    }
    final imported = await widget.onPickFile(_forcedType);
    if (imported && mounted) Navigator.of(context).pop();
  }

  Future<void> _handlePastedScript(String text) async {
    final bytes = utf8.encode(text);
    await widget.onDropFile(bytes, 'pasted.js', _forcedType);
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
  }
}

/// 音源详情弹窗：清单信息 + 启停 + 设为首选。
class _DetailDialog extends StatelessWidget {
  const _DetailDialog({
    required this.plugin,
    required this.platforms,
    required this.preferred,
    required this.onToggle,
    required this.onPrefer,
  });

  final InstalledPlugin plugin;
  final List<PlatformKey> platforms;
  final List<PlatformKey> preferred;
  final ValueChanged<bool> onToggle;
  final VoidCallback onPrefer;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final manifest = plugin.manifest;
    final script = (manifest.config['script'] ?? '').toString();
    final scriptUrl = (manifest.config['scriptUrl'] ?? '').toString();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      manifest.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
              Text(
                '${manifest.isLxScript ? '洛雪脚本' : 'MusicFree'}'
                ' · v${manifest.version} · ${manifest.id}',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              _kv(context, '状态', plugin.enabled ? '已启用' : '已停用'),
              if (platforms.isNotEmpty)
                _kv(context, '平台', platforms.map((p) => p.label).join('、')),
              _kv(
                context,
                '音质',
                manifest.qualities.map((q) => q.key).join(' / '),
              ),
              if (preferred.isNotEmpty)
                _kv(context, '首选平台', preferred.map((p) => p.label).join('、')),
              if (scriptUrl.isNotEmpty) _kv(context, '更新地址', scriptUrl),
              if (manifest.author.isNotEmpty)
                _kv(context, '作者', manifest.author),
              _kv(
                context,
                '脚本大小',
                '${(script.length / 1024).toStringAsFixed(1)} KB',
              ),
              if (manifest.description.isNotEmpty)
                _kv(context, '说明', manifest.description),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  OutlinedButton(
                    onPressed: () => onToggle(!plugin.enabled),
                    child: Text(plugin.enabled ? '停用' : '启用'),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: onPrefer,
                    child: const Text('设为各平台首选'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('关闭'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kv(BuildContext context, String key, String value) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 68,
            child: Text(
              key,
              style: TextStyle(
                fontSize: 12.5,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.5,
                color: colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
