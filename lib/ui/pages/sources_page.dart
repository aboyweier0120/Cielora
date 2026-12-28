import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../sources/music_source.dart';
import '../../sources/lx/lx_source.dart';
import '../../sources/lx/lx_store.dart';
import '../../sources/platform_keys.dart';
import '../../sources/plugin_manifest.dart';
import '../../sources/source_manager.dart';
import '../../sources/source_runtime.dart';
import '../../sources/source_settings.dart';
import '../../sources/source_store.dart';
import '../widgets/toast.dart';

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

  bool _busy = false;
  bool _checking = false;
  bool _loading = true;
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
      setState(() {
        _store = store;
        _manager = manager;
        _plugins = store.load();
        _livePlatforms = _collectLivePlatforms(manager);
        _routing = routing;
        _autoUpdate = autoUpdate;
        _lxRecords = lxRecords;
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
    });
  }

  static Map<String, List<PlatformKey>> _collectLivePlatforms(
    SourceManager? manager,
  ) {
    if (manager == null) return const <String, List<PlatformKey>>{};
    final result = <String, List<PlatformKey>>{};
    for (final source in manager.sources) {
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

  Future<({int ok, int failed, String firstError})> _importSubscription(
    String text, {
    String? fromUrl,
  }) async {
    final store = _store;
    if (store == null) return (ok: 0, failed: 0, firstError: '音源存储未就绪');
    final decoded = jsonDecode(text);
    final rawList = decoded is Map ? decoded['plugins'] : decoded;
    final base = decoded is Map ? decoded['baseUrl']?.toString() : null;
    final entries = <Map>[
      for (final item in (rawList as List))
        if (item is Map) item,
    ];
    var ok = 0;
    var failed = 0;
    var firstError = '';
    for (final entry in entries) {
      final url = _entryUrl(entry, fromUrl: fromUrl, base: base);
      if (url == null) continue;
      final label = (entry['name'] ?? entry['platform'])?.toString();
      final version = entry['version']?.toString();
      try {
        final body = (await _downloadText(url)).trim();
        if (body.isEmpty) throw const PluginFormatException('内容为空');
        final looksJson = body.startsWith('{') || body.startsWith('[');
        if (looksJson) {
          await store.importFromText(body);
        } else {
          await store.importManifest(
            _manifestForScript(
              body,
              label: label,
              sourceUrl: url,
              version: version,
              type: SourceType.musicFree,
            ),
          );
        }
        ok++;
      } catch (error) {
        failed++;
        if (firstError.isEmpty) {
          firstError = '${label ?? url}：${_friendlyNetError(error)}';
        }
      }
    }
    return (ok: ok, failed: failed, firstError: firstError);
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
        await _refresh();
        if (!mounted) return;
        final message = summary.failed == 0
            ? '订阅导入完成，共 ${summary.ok} 个音源'
            : '订阅导入：成功 ${summary.ok} 个，失败 ${summary.failed} 个'
                  '（${summary.firstError}）';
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
      final plugin = looksJson && forcedType == null
          ? await store.importFromText(trimmed)
          : await store.importManifest(
              _manifestForScript(
                trimmed,
                label: label,
                sourceUrl: sourceUrl,
                type: type ?? SourceType.musicFree,
              ),
            );
      await _refresh();
      if (!mounted) return;
      final warning = _warningFor(plugin.manifest);
      setState(() {
        _messageFailed = false;
        _message = warning ?? '已导入「${plugin.manifest.name}」';
      });
      Toast.show(
        warning ?? '已导入「${plugin.manifest.name}」',
        type: warning == null ? ToastType.success : ToastType.info,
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
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['js', 'json', 'txt'],
      );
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
      builder: (dialogContext) => AlertDialog(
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

  Future<void> _openRoutingSheet() async {
    final routing = _routing;
    if (routing == null) {
      Toast.show('音源配置还在加载，稍后再试一下');
      return;
    }
    final enabled = _plugins.where((p) => p.enabled).toList(growable: false);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _RoutingDialog(
        routing: routing,
        plugins: enabled,
        labelOf: (plugin) => plugin.manifest.name,
        onChanged: () async {
          _syncRouting();
          if (mounted) setState(() {});
        },
      ),
    );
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
        onImportUrl: (url, type) => _importFromUrl(url, forcedType: type),
        onPickFile: (type) => _pickFile(forcedType: type),
        onDropFile: (bytes, name, type) =>
            _importBytes(bytes, name, forcedType: type),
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
      _toolbar(context),
      const SizedBox(height: 14),
      if (_autoUpdate != null) _autoUpdateBar(context),
      if (_autoUpdate != null) const SizedBox(height: 20),
      _routingSection(context),
      const SizedBox(height: 22),
      _lxSection(context),
      const SizedBox(height: 22),
      _installedSection(context),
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

  Widget _toolbar(BuildContext context) {
    return Row(
      children: <Widget>[
        const Expanded(child: SizedBox.shrink()),
        FilledButton.icon(
          onPressed: _busy ? null : _openAddDialog,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('添加音源'),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
        const SizedBox(width: 10),
        OutlinedButton.icon(
          onPressed: _busy ? null : _refresh,
          icon: const Icon(Icons.refresh_rounded, size: 17),
          label: const Text('重新加载'),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
      ],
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

  Widget _routingSection(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final routing = _routing;
    final assigned = routing == null ? 0 : routing.values.values.toSet().length;
    final summary = routing == null || routing.isEmpty
        ? '默认（自动）'
        : '已指定 $assigned 个音源';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _SectionTitle('播放路由'),
        const SizedBox(height: 4),
        Text(
          '为各平台固定指定优先音源，失败后继续回退到其他可用线路',
          style: TextStyle(
            fontSize: 12.5,
            color: colorScheme.onSurfaceVariant,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 10),
        _HoverTile(
          onTap: _openRoutingSheet,
          child: Row(
            children: <Widget>[
              _IconBox(
                icon: Icons.alt_route_rounded,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '线路首选音源',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '指定 MusicFree 或洛雪脚本的具体音源配置',
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                summary,
                style: TextStyle(
                  fontSize: 12.5,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ],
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
      final parts = <String>[
        for (final item in probed.declared.values)
          '${item.platform.label}'
              '${item.qualities.isEmpty ? '' : '（${item.qualities.map((q) => q.key).join('/')}）'}',
      ];
      if (!mounted) return;
      setState(() => _lxProbe[record.id] = '可用：${parts.join('、')}');
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _lxProbe[record.id] = SourceRuntime.describeError(error),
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
      Toast.show(value ? '已启用「${_lxNameOf(record)}」' : '已停用「${_lxNameOf(record)}」');
    } catch (error) {
      Toast.show('操作失败：$error', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeLx(LxScriptRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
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
    final lx = LxSource(
      id: record.id,
      script: record.script,
      storagePath: '',
    );
    lx.readHeader();
    return lx.name;
  }

  static String _lxMetaOf(LxScriptRecord record) {
    final lx = LxSource(
      id: record.id,
      script: record.script,
      storagePath: '',
    );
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

  Future<void> _openLxImport() async {
    final controller = TextEditingController();
    final submitted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('导入洛雪取链源'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '洛雪脚本只负责「给播放地址」，不提供搜索和榜单。'
                  '粘贴脚本地址，或选本地的 .js 文件；脚本开头要有 '
                  '@name / @version / @author 这几行注释。',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.6,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: controller,
                  minLines: 1,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: '脚本地址，或直接粘贴脚本内容',
                    hintText: 'https://.../lx-source.js',
                    isDense: true,
                  ),
                  onChanged: (value) => setDialogState(() {}),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () async {
                    final picked = await FilePicker.pickFiles(
                      type: FileType.custom,
                      allowedExtensions: const <String>['js', 'txt'],
                    );
                    if (picked.isEmpty) return;
                    final path = picked.first.path;
                    if (path == null) return;
                    final text = await File(path).readAsString();
                    controller.text = text;
                    setDialogState(() {});
                  },
                  icon: const Icon(Icons.file_open_rounded, size: 16),
                  label: const Text('选本地脚本'),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('导入'),
            ),
          ],
        ),
      ),
    );
    final pasted = controller.text.trim();
    controller.dispose();
    if (submitted != true) return;
    if (pasted.isEmpty) {
      Toast.show('先粘贴脚本地址或选一个脚本文件', type: ToastType.error);
      return;
    }
    if ((pasted.startsWith('http://') || pasted.startsWith('https://')) &&
        !pasted.contains('\n')) {
      await _importLxFromUrl(pasted);
      return;
    }
    await _importLxText(pasted);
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
            const Expanded(child: _SectionTitle('取链源（洛雪 LX）')),
            TextButton.icon(
              onPressed: _busy ? null : _openLxImport,
              icon: const Icon(Icons.add_link_rounded, size: 16),
              label: const Text('导入脚本'),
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
              '这时补一个洛雪脚本就能播了。',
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
                      _lxMetaOf(record).isEmpty
                          ? '洛雪自定义源'
                          : _lxMetaOf(record),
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

  Widget _installedSection(BuildContext context) {    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Expanded(child: _SectionTitle('已安装音源')),
            TextButton.icon(
              onPressed: _checking ? null : _checkUpdates,
              icon: const Icon(Icons.sync_rounded, size: 16),
              label: const Text('检查更新'),
            ),
          ],
        ),
        Text(
          'MusicFree 与洛雪脚本统一管理，点卡片查看线路详情和检测状态',
          style: TextStyle(fontSize: 12.5, color: colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        if (_plugins.isEmpty)
          _emptyCard(context)
        else
          for (var i = 0; i < _plugins.length; i++) ...<Widget>[
            _SourceCard(
              plugin: _plugins[i],
              busy: _busy,
              platforms: _platformsOf(_plugins[i]),
              preferredPlatforms: _preferredPlatformsOf(_plugins[i].id),
              hasUpdate: _updates.containsKey(_plugins[i].id),
              canUp: i > 0,
              canDown: i < _plugins.length - 1,
              onOpen: () => _openDetail(_plugins[i]),
              onToggle: (value) => _toggle(_plugins[i], value),
              onUp: () => _move(_plugins[i], -1),
              onDown: () => _move(_plugins[i], 1),
              onPrefer: () => _setPreferredEverywhere(_plugins[i]),
              onClearPrefer: () => _clearPreferred(_plugins[i]),
              onRemove: () => _remove(_plugins[i]),
            ),
            if (i != _plugins.length - 1) const SizedBox(height: 12),
          ],
      ],
    );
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
    required this.onOpen,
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
  final VoidCallback onOpen;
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

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final plugin = widget.plugin;
    final manifest = plugin.manifest;
    final blocked = manifest.isLxScript;
    final isPreferred = widget.preferredPlatforms.isNotEmpty;
    final running = plugin.enabled && !blocked;

    return MouseRegion(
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
                    color: _hover
                        ? colorScheme.primary.withValues(alpha: .06)
                        : colorScheme.surfaceContainerLow.withValues(
                            alpha: .55,
                          ),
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
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _Pill(
                                  text: blocked ? '洛雪' : 'MusicFree',
                                  color: colorScheme.onSurfaceVariant,
                                ),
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
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: running
                                        ? const Color(0xFF22A06B)
                                        : colorScheme.onSurfaceVariant
                                              .withValues(alpha: .5),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    '${running ? '运行中' : (blocked ? '未接入' : '已停用')}'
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
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Switch(
                        value: plugin.enabled,
                        onChanged: widget.busy
                            ? null
                            : (value) => widget.onToggle(value),
                      ),
                      _CardMenu(
                        canUp: widget.canUp,
                        canDown: widget.canDown,
                        isPreferred: isPreferred,
                        onUp: widget.onUp,
                        onDown: widget.onDown,
                        onPrefer: widget.onPrefer,
                        onClearPrefer: widget.onClearPrefer,
                        onRemove: widget.onRemove,
                      ),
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
    );
  }
}

class _CardMenu extends StatelessWidget {
  const _CardMenu({
    required this.canUp,
    required this.canDown,
    required this.isPreferred,
    required this.onUp,
    required this.onDown,
    required this.onPrefer,
    required this.onClearPrefer,
    required this.onRemove,
  });

  final bool canUp;
  final bool canDown;
  final bool isPreferred;
  final VoidCallback onUp;
  final VoidCallback onDown;
  final VoidCallback onPrefer;
  final VoidCallback onClearPrefer;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '更多',
      icon: const Icon(Icons.more_vert_rounded, size: 18),
      onSelected: (value) {
        switch (value) {
          case 'up':
            onUp();
          case 'down':
            onDown();
          case 'prefer':
            onPrefer();
          case 'unprefer':
            onClearPrefer();
          case 'remove':
            onRemove();
        }
      },
      itemBuilder: (context) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'up',
          enabled: canUp,
          child: const Text('提高优先级'),
        ),
        PopupMenuItem<String>(
          value: 'down',
          enabled: canDown,
          child: const Text('降低优先级'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(value: 'prefer', child: const Text('设为各平台首选')),
        if (isPreferred)
          PopupMenuItem<String>(value: 'unprefer', child: const Text('取消首选')),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(value: 'remove', child: Text('删除音源')),
      ],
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
  static const _typeAuto = SourceType.musicFree;
  static const _typeLx = SourceType.lxScript;

  int _typeIndex = 0;
  int _modeIndex = 0;
  final TextEditingController _url = TextEditingController();
  String? _pickedName;
  bool _dragging = false;

  SourceType? get _forcedType => switch (_typeIndex) {
    1 => _typeAuto,
    2 => _typeLx,
    _ => null,
  };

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
                      '导入音源配置',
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
                '支持 MusicFree 插件与洛雪脚本，默认自动识别类型',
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
                  '支持单脚本 .js 地址、插件清单 .json 地址，也可以直接粘贴脚本源码',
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

/// 「线路首选音源」弹窗：逐个平台指定优先插件。
class _RoutingDialog extends StatelessWidget {
  const _RoutingDialog({
    required this.routing,
    required this.plugins,
    required this.labelOf,
    required this.onChanged,
  });

  final SourceRouting routing;
  final List<InstalledPlugin> plugins;
  final String Function(InstalledPlugin) labelOf;
  final Future<void> Function() onChanged;

  static const List<PlatformKey> _platforms = <PlatformKey>[
    PlatformKey.wy,
    PlatformKey.kw,
    PlatformKey.tx,
    PlatformKey.kg,
    PlatformKey.mg,
    PlatformKey.sd,
  ];

  String _nameOf(String? id) {
    if (id == null) return '默认（自动）';
    for (final plugin in plugins) {
      if (plugin.id == id) return labelOf(plugin);
    }
    return '默认（自动）';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      '线路首选音源',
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
                '为每个平台指定优先使用的音源，未指定的按插件顺序自动选择',
                style: TextStyle(
                  fontSize: 12.5,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              for (final platform in _platforms)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _RoutingRow(
                    platform: platform,
                    current: routing.preferredFor(platform.key),
                    currentLabel: _nameOf(routing.preferredFor(platform.key)),
                    plugins: plugins,
                    labelOf: labelOf,
                    onPick: (id) async {
                      await routing.setPreferred(platform.key, id);
                      await onChanged();
                    },
                  ),
                ),
              const SizedBox(height: 6),
              Text(
                '每个平台可分别指定，修改会立即保存',
                style: TextStyle(
                  fontSize: 11.5,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoutingRow extends StatefulWidget {
  const _RoutingRow({
    required this.platform,
    required this.current,
    required this.currentLabel,
    required this.plugins,
    required this.labelOf,
    required this.onPick,
  });

  final PlatformKey platform;
  final String? current;
  final String currentLabel;
  final List<InstalledPlugin> plugins;
  final String Function(InstalledPlugin) labelOf;
  final Future<void> Function(String? id) onPick;

  @override
  State<_RoutingRow> createState() => _RoutingRowState();
}

class _RoutingRowState extends State<_RoutingRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          onTap: _pick,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              color: _hover
                  ? colorScheme.primary.withValues(alpha: .06)
                  : colorScheme.surfaceContainerLow.withValues(alpha: .45),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _hover
                    ? colorScheme.primary.withValues(alpha: .40)
                    : colorScheme.outlineVariant.withValues(alpha: .35),
              ),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    widget.platform.label,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
                Text(
                  widget.currentLabel,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pick() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text('${widget.platform.label} · 首选音源'),
        children: <Widget>[
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogContext).pop(''),
            child: const Text('默认（自动）'),
          ),
          for (final plugin in widget.plugins)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(plugin.id),
              child: Text(widget.labelOf(plugin)),
            ),
        ],
      ),
    );
    if (picked == null) return;
    await widget.onPick(picked.isEmpty ? null : picked);
    if (mounted) setState(() {});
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
