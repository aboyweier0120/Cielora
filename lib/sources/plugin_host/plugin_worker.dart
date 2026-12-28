/// 插件 isolate 的入口与内部实现。
///
/// 一个插件 = 一个 isolate = 一个 QuickJS 运行时。好处：
/// - 插件里的死循环只能卡死它自己的 isolate，主 isolate 可以直接 kill 掉重建，
///   不会把整个应用拖死（native 的 timeout 参数实测无法中断纯 JS 死循环）；
/// - 插件之间没有共享内存，天然隔离；
/// - isolate 内的 dart:io 可直接用（网络、文件都在这里做，不依赖主 isolate 的插件通道）。
///
/// 与主 isolate 的协议见 [plugin_host.dart] 顶部的注释。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:quickjs_engine/quickjs_engine.dart';

import 'js_crypto.dart';
import 'js_lx_shim.dart';
import 'js_prelude.dart';

/// 调试开关：设置 SONORA_DEBUG_HTTP=1 后会把每次插件请求的 URL 与响应摘要打到日志里。
final bool _debugHttp = Platform.environment['SONORA_DEBUG_HTTP'] == '1';

const String _kUserAgent =
    'Cielora/0.1 (+https://github.com/aboyweier0120/cielora)';

const int _kMaxResponseBytes = 4 * 1024 * 1024;

/// isolate 入口（必须是顶层函数）。
void pluginWorkerEntry(List<Object?> boot) {
  final reply = boot[0] as SendPort;
  final inbox = ReceivePort();
  reply.send(<String, Object?>{'t': 'port', 'port': inbox.sendPort});
  _PluginWorker(reply).listen(inbox);
}

class _PluginWorker {
  _PluginWorker(this._reply);

  final SendPort _reply;
  QuickJsRuntime2? _rt;
  String? _storagePath;
  final Map<String, Object?> _storage = <String, Object?>{};
  Map<String, Object?> _mock = <String, Object?>{};

  void listen(ReceivePort inbox) {
    inbox.listen((dynamic raw) async {
      if (raw is! Map) return;
      final type = raw['t'] as String?;
      switch (type) {
        case 'init':
          await _init(raw);
          break;
        case 'call':
          await _call(raw);
          break;
        case 'lxc':
          _lxCall(raw);
          break;
        case 'eval':
          _evalCommand(raw);
          break;
        case 'dispose':
          _dispose();
          inbox.close();
          break;
      }
    });
  }

  // ---------------------------------------------------------------- 初始化

  Future<void> _init(Map<Object?, Object?> msg) async {
    try {
      final source = msg['source'] as String? ?? '';
      _storagePath = msg['storagePath'] as String?;
      final mock = msg['mock'];
      if (mock is Map) {
        _mock = mock.map((key, value) => MapEntry('$key', value));
      }
      _storage
        ..clear()
        ..addAll(_loadStorage());

      final rt = QuickJsRuntime2(
        stackSize: 2 * 1024 * 1024,
        memoryLimit: 128 * 1024 * 1024,
        hostPromiseRejectionHandler: (reason) {
          _log('warn', '未捕获的 Promise 异常: $reason');
        },
      );
      _rt = rt;

      rt.onMessage('__cielora_host', (dynamic args) {
        _handleHostMessage(args);
      });
      rt.onMessage('__cielora_log', (dynamic args) {
        if (args is Map) {
          _log('${args['level'] ?? 'info'}', '${args['message'] ?? ''}');
        }
      });
      rt.onMessage('__cielora_done', (dynamic args) {
        _handleDone(args);
      });
      // LX 脚本 `send(inited, ...)` 会上报能力清单：先接住，初始化时直接用，
      // 不靠轮询（脚本可能在 setTimeout 里才上报）。
      rt.onMessage('__cielora_lx_inited', (dynamic args) {
        if (args is String && args.trim().isNotEmpty) _lxInited = args;
      });

      _eval(kJsPrelude, '<cielora-prelude>');
      _installSyncHelpers(rt);
      _startTimerPump();

      if (msg['mode'] == 'lx') {
        await _initLx(source);
        return;
      }

      // 用函数包住插件源码，得到 CommonJS 的 module / exports / require 环境。
      final wrapped = StringBuffer()
        ..writeln('(function () {')
        ..writeln('  var module = { exports: {} };')
        ..writeln('  var exports = module.exports;')
        ..writeln('  var __ok = true;')
        ..writeln('  try {')
        ..writeln('    (function (module, exports, require, console) {')
        ..writeln(source)
        ..writeln(
          '    })(module, exports, globalThis.__cieloraRequire, console);',
        )
        ..writeln('  } catch (e) {')
        ..writeln('    __ok = false;')
        ..writeln(
          '    globalThis.__cieloraInitError = ((e && e.message) ? String(e.message) : String(e))'
          ' + (e && e.stack ? "\\n" + String(e.stack) : "");',
        )
        ..writeln('  }')
        ..writeln(
          '  globalThis.__pluginExports = __ok ? module.exports : null;',
        )
        ..writeln('})();');

      final result = _eval(wrapped.toString(), '<cielora-plugin>');
      if (result != null && result.isError) {
        _sendInitError('插件源码执行失败: ${result.stringResult}');
        return;
      }
      final initError = _eval(
        'String(globalThis.__cieloraInitError || "")',
        '<probe>',
      );
      final initErrorText = initError?.stringResult ?? '';
      if (initErrorText.isNotEmpty && initErrorText != 'undefined') {
        _sendInitError(initErrorText);
        return;
      }
      final exportsType = _eval('typeof globalThis.__pluginExports', '<probe>');
      if ((exportsType?.stringResult ?? '') != 'object') {
        _sendInitError(
          '插件没有通过 module.exports 导出对象（实际类型: ${exportsType?.stringResult}）',
        );
        return;
      }
      _reply.send(<String, Object?>{'t': 'ready'});
    } catch (e, st) {
      _sendInitError('$e\n$st');
    }
  }

  /// LX 模式：铺好 `globalThis.lx` 垫片，原样执行脚本，等它 `send(inited, ...)`。
  ///
  /// 有的脚本会在 `setTimeout` 里才上报能力，所以这里给最多 3 秒（60 拍）
  /// 的宽限；超时没上报就按初始化失败处理，界面能明确告诉用户是这个脚本的问题。
  Future<void> _initLx(String source) async {
    final shim = _eval(kJsLxShim, '<cielora-lx-shim>');
    if (shim != null && shim.isError) {
      _sendInitError('LX 宿主垫片注入失败: ${shim.stringResult}');
      return;
    }
    final result = _eval(source, '<cielora-lx-script>');
    if (result != null && result.isError) {
      _sendInitError('LX 脚本执行失败: ${result.stringResult}');
      return;
    }
    String info = _lxInited ?? '';
    for (var i = 0; i < 60; i++) {
      if (info.isNotEmpty) break;
      final probe = _eval(
        'String(globalThis.__lxInitedJson || "")',
        '<lx-probe>',
      );
      final text = probe?.stringResult ?? '';
      if (text.isNotEmpty && text != 'null' && text != 'undefined') {
        info = text;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      _eval('globalThis.__cieloraRunTimers();', '<cielora-timers>');
      _rt?.dispatch();
      info = _lxInited ?? '';
    }
    if (info.isEmpty) {
      _sendInitError('LX 脚本没有上报音源能力（没有调用 send(inited, ...)）');
      return;
    }
    _reply.send(<String, Object?>{'t': 'ready', 'info': info});
  }

  /// 把 Dart 的纯计算能力以同步函数注入 JS 全局。
  ///
  /// 只放纯函数（无 IO、无回调），在 JS 执行栈里直接返回，不会引起重入。
  void _installSyncHelpers(QuickJsRuntime2 rt) {
    final setToGlobal = rt.localContext['setToGlobalObject'];
    if (setToGlobal is! JSInvokable) return;
    void expose(String name, Object? Function(List<Object?> args) body) {
      setToGlobal.invoke(<Object?>[
        name,
        (Object? a, [Object? b, Object? c, Object? d, Object? e]) {
          try {
            return body(<Object?>[a, b, c, d, e]);
          } catch (_) {
            return '';
          }
        },
      ]);
    }

    expose('__cieloraDigest', (args) {
      final isHex = args[2] == true || '${args[2]}' == 'true';
      return JsCrypto.digest('${args[0]}', args[1], isHex: isHex);
    });
    expose('__cieloraHmac', (args) {
      return JsCrypto.hmac('${args[0]}', args[1], args[2]);
    });
    expose('__cieloraHmacHex', (args) {
      return JsCrypto.hmac('${args[0]}', args[1], args[2], isHex: true);
    });
    expose('__cieloraUtf8ToHex', (args) => JsCrypto.utf8ToHex(args[0]));
    expose('__cieloraHexToUtf8', (args) => JsCrypto.hexToUtf8(args[0]));
    expose('__cieloraHexToBase64', (args) => JsCrypto.hexToBase64(args[0]));
    expose('__cieloraBase64ToHex', (args) => JsCrypto.base64ToHex(args[0]));
    expose('__cieloraAes', (args) {
      final decrypt = args[4] == true || '${args[4]}' == 'true';
      return JsCrypto.aes(
        mode: '${args[0] ?? 'ECB'}',
        keyHex: '${args[1] ?? ''}',
        ivHex: '${args[2] ?? ''}',
        dataHex: '${args[3] ?? ''}',
        decrypt: decrypt,
      );
    });
  }

  void _sendInitError(String message) {
    _reply.send(<String, Object?>{'t': 'initError', 'message': message});
  }

  /// 插件里的 setTimeout/setInterval 靠这个泵推进：到期的回调由 JS 侧
  /// __cieloraRunTimers 取出执行，执行完再 dispatch 一次把微任务也带走。
  void _startTimerPump() {
    _timerPump?.cancel();
    _timerPump = Timer.periodic(const Duration(milliseconds: 25), (_) {
      final rt = _rt;
      if (rt == null) return;
      try {
        rt.evaluate(
          'globalThis.__cieloraRunTimers();',
          name: '<cielora-timers>',
        );
        rt.dispatch();
      } catch (_) {
        // 泵本身不该把插件搞挂，出错就等下一拍
      }
    });
  }

  Timer? _timerPump;

  // ------------------------------------------------------------------ 调用

  Future<void> _call(Map<Object?, Object?> msg) async {
    final id = msg['id'];
    final method = msg['method'] as String? ?? '';
    final args = msg['args'];
    final rt = _rt;
    if (rt == null) {
      _reply.send(<String, Object?>{
        't': 'result',
        'id': id,
        'ok': false,
        'error': '插件运行时未初始化',
      });
      return;
    }
    _currentCallId = id;
    final token = 'c${id}_${DateTime.now().microsecondsSinceEpoch}';
    _currentToken = token;

    final argsJson = jsonEncode(args ?? const <Object?>[]);
    final code =
        'globalThis.__cieloraInvoke(${jsonEncode(token)}, ${jsonEncode(method)}, $argsJson);';
    final r = _eval(code, '<cielora-call>');
    if (r != null && r.isError) {
      _reply.send(<String, Object?>{
        't': 'result',
        'id': id,
        'ok': false,
        'error': r.stringResult,
      });
    }
  }

  void _lxCall(Map<Object?, Object?> msg) {
    final id = msg['id'];
    final rt = _rt;
    if (rt == null) {
      _reply.send(<String, Object?>{
        't': 'result',
        'id': id,
        'ok': false,
        'error': 'LX 运行时未初始化',
      });
      return;
    }
    final token = msg['token'] as String? ?? '';
    _currentCallId = id;
    _currentToken = token;
    final info = msg['info'];
    final infoJson = jsonEncode(info is Map ? info : const <String, Object?>{});
    final code =
        'globalThis.__cieloraLxInvoke(${jsonEncode(token)}, '
        '${jsonEncode(msg['source'] ?? '')}, ${jsonEncode(msg['action'] ?? '')}, $infoJson);';
    final r = _eval(code, '<cielora-lx-call>');
    if (r != null && r.isError) {
      _reply.send(<String, Object?>{
        't': 'result',
        'id': id,
        'ok': false,
        'error': r.stringResult,
      });
    }
  }

  Object? _currentCallId;
  String? _currentToken;

  /// LX 脚本上报的能力清单（JSON 原文）。
  String? _lxInited;

  /// 直接执行一段 JS 并回传字符串结果，用于读取插件自述信息（platform/version 等）。
  void _evalCommand(Map<Object?, Object?> msg) {
    final id = msg['id'];
    final code = msg['code'] as String? ?? '';
    final result = _eval(code, '<cielora-eval>');
    final ok = result != null && !result.isError;
    _reply.send(<String, Object?>{
      't': 'evalResult',
      'id': id,
      'ok': ok,
      'text': ok ? result.stringResult : null,
      'error': ok ? null : (result?.stringResult ?? 'JS 执行失败'),
    });
  }

  void _handleDone(dynamic args) {
    if (args is! Map) return;
    final token = args['token'] as String?;
    if (token == null || token != _currentToken) return;
    final ok = args['ok'] == true;
    _reply.send(<String, Object?>{
      't': 'result',
      'id': _currentCallId,
      'ok': ok,
      'data': ok ? args['data'] : null,
      'error': ok ? null : (args['error'] as String? ?? '插件调用失败'),
    });
    _currentToken = null;
  }

  // ------------------------------------------------------------- 宿主能力

  Future<void> _handleHostMessage(dynamic args) async {
    if (args is! Map) return;
    final rid = args['rid'];
    final method = args['method'] as String? ?? '';
    final params = args['params'];
    final map = params is Map
        ? params.map((k, v) => MapEntry('$k', v))
        : <String, Object?>{};
    String payload;
    try {
      final data = await _hostCall(method, map);
      payload = jsonEncode(<String, Object?>{
        'rid': rid,
        'ok': true,
        'data': data,
      });
    } catch (e) {
      payload = jsonEncode(<String, Object?>{
        'rid': rid,
        'ok': false,
        'error': '$e',
      });
    }
    _eval(
      'globalThis.__cieloraHostResolve(${jsonEncode(payload)});',
      '<cielora-host>',
    );
  }

  Future<Object?> _hostCall(String method, Map<String, Object?> params) async {
    switch (method) {
      case 'request':
        return _httpRequest(params);
      case 'storage.get':
        return _storage[params['key'] as String? ?? ''];
      case 'storage.set':
        _storage[params['key'] as String? ?? ''] = params['value'];
        _persistStorage();
        return true;
      case 'storage.remove':
        _storage.remove(params['key'] as String? ?? '');
        _persistStorage();
        return true;
      case 'storage.keys':
        return _storage.keys.toList(growable: false);
      case 'log':
        _log('${params['level'] ?? 'info'}', '${params['message'] ?? ''}');
        return true;
      default:
        throw UnsupportedError('未知宿主能力: $method');
    }
  }

  Future<Map<String, Object?>> _httpRequest(Map<String, Object?> params) async {
    final url = params['url'] as String? ?? '';
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      throw ArgumentError('只允许 http/https 请求: $url');
    }
    final method = (params['method'] as String? ?? 'GET').toUpperCase();
    final timeoutMs = (params['timeout'] as num?)?.toInt() ?? 15000;

    // 测试/离线模式下由宿主直接返回预设响应，避免测试依赖真实网络。
    // 先按完整 URL 命中，再按前缀命中（axios 会往 query 里拼 params，测试不想被它绑住）。
    Map<String, Object?>? mocked;
    final exact = _mock[url];
    if (exact is Map) {
      mocked = exact.map((k, v) => MapEntry('$k', v));
    } else {
      for (final entry in _mock.entries) {
        final value = entry.value;
        if (value is Map && url.startsWith(entry.key)) {
          mocked = value.map((k, v) => MapEntry('$k', v));
          break;
        }
      }
    }
    if (mocked != null) return mocked;

    final client = HttpClient()
      ..connectionTimeout = Duration(milliseconds: timeoutMs);
    client.maxConnectionsPerHost = 6;
    try {
      final req = await client
          .openUrl(method, uri)
          .timeout(Duration(milliseconds: timeoutMs));
      req.followRedirects = true;
      req.maxRedirects = 5;
      req.headers.set(HttpHeaders.userAgentHeader, _kUserAgent);
      final headers = params['headers'];
      if (headers is Map) {
        headers.forEach((key, value) {
          if (value == null) return;
          try {
            req.headers.set('$key', '$value');
          } catch (_) {
            // 非法请求头直接忽略，别让一个头把整次请求搞挂
          }
        });
      }
      final body = params['data'] as String?;
      if (body != null && body.isNotEmpty) {
        final bytes = utf8.encode(body);
        req.headers.contentLength = bytes.length;
        req.add(bytes);
      }
      final resp = await req.close().timeout(Duration(milliseconds: timeoutMs));
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(
        Duration(milliseconds: timeoutMs),
      )) {
        builder.add(chunk);
        if (builder.length > _kMaxResponseBytes) {
          throw StateError('响应体超过 ${_kMaxResponseBytes ~/ 1024} KB 上限，已中断');
        }
      }
      final respHeaders = <String, String>{};
      resp.headers.forEach((name, values) {
        respHeaders[name] = values.join(',');
      });
      final bodyText = utf8.decode(builder.takeBytes(), allowMalformed: true);
      if (_debugHttp) {
        final preview = bodyText.length > 400
            ? bodyText.substring(0, 400)
            : bodyText;
        _log(
          'debug',
          'HTTP $method $url -> ${resp.statusCode} ${bodyText.length}B\n$preview',
        );
        if (body != null && body.isNotEmpty && body.length < 600) {
          _log('debug', 'HTTP 请求体: $body');
        }
      }
      return <String, Object?>{
        'status': resp.statusCode,
        'statusText': resp.reasonPhrase,
        'headers': respHeaders,
        'body': bodyText,
        'url': uri.toString(),
      };
    } finally {
      client.close(force: true);
    }
  }

  // ------------------------------------------------------------------ 存储

  Map<String, Object?> _loadStorage() {
    final path = _storagePath;
    if (path == null || path.isEmpty) return const <String, Object?>{};
    try {
      final file = File(path);
      if (!file.existsSync()) return const <String, Object?>{};
      final text = file.readAsStringSync();
      if (text.trim().isEmpty) return const <String, Object?>{};
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry('$k', v));
      }
    } catch (e) {
      _log('warn', '读取插件存储失败: $e');
    }
    return const <String, Object?>{};
  }

  void _persistStorage() {
    final path = _storagePath;
    if (path == null || path.isEmpty) return;
    try {
      final file = File(path);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(_storage));
    } catch (e) {
      _log('warn', '写入插件存储失败: $e');
    }
  }

  // ------------------------------------------------------------------ 杂项

  JsEvalResult? _eval(String code, String name) {
    final rt = _rt;
    if (rt == null) return null;
    try {
      final result = rt.evaluate(code, name: name);
      // 把 Promise 的微任务泵出去，异步链才会往下走
      rt.dispatch();
      return result;
    } catch (e) {
      _log('error', 'JS 执行异常($name): $e');
      return null;
    }
  }

  void _log(String level, String message) {
    _reply.send(<String, Object?>{
      't': 'log',
      'level': level,
      'message': message,
    });
  }

  void _dispose() {
    _timerPump?.cancel();
    _timerPump = null;
    try {
      _rt?.dispose();
    } catch (_) {}
    _rt = null;
  }
}
