/// 插件运行时宿主（主 isolate 侧）。
///
/// 一个插件对应一个后台 isolate + 一个 QuickJS 运行时，见 `plugin_worker.dart`。
///
/// 主 isolate ↔ 插件 isolate 的消息协议（Map，key 为 `t`）：
/// - 主 → 子：`{t: init, source, storagePath, mock}` / `{t: call, id, method, args}` / `{t: dispose}`
/// - 子 → 主：`{t: port, port}` / `{t: ready}` / `{t: initError, message}` /
///            `{t: result, id, ok, data, error}` / `{t: log, level, message}`
///
/// 熔断策略：连续超时/崩溃 2 次进入 degraded（继续可用但标记异常），3 次进入 disabled
/// （不再自动启动，需用户手动重置）。计数只统计「超时/崩溃」这类运行时故障，
/// 插件自己抛的业务错误不计入。
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'plugin_worker.dart';

/// 插件运行时状态。
enum PluginRuntimeState {
  /// 尚未启动。
  idle,

  /// 正常。
  ready,

  /// 连续 2 次故障，已降级（仍可调用，界面可以提示）。
  degraded,

  /// 连续 3 次故障，已停用，需手动恢复。
  disabled,
}

/// 插件运行时异常。
class PluginHostException implements Exception {
  PluginHostException(
    this.pluginId,
    this.message, {
    this.timedOut = false,
    this.crash = false,
  });

  final String pluginId;
  final String message;
  final bool timedOut;
  final bool crash;

  @override
  String toString() => 'PluginHostException($pluginId): $message';
}

/// 单个插件的运行时句柄。
class PluginWorkerHandle {
  PluginWorkerHandle({
    required this.pluginId,
    required this.source,
    required this.storagePath,
    this.mode = 'musicfree',
    this.mockResponses = const <String, Object?>{},
    this.maxConcurrent = 3,
    this.onLog,
  });

  final String pluginId;
  final String source;

  /// `musicfree`（CommonJS 模块）或 `lx`（洛雪自定义源脚本）。
  final String mode;

  /// LX 脚本执行 `send(inited, ...)` 报上来的能力清单（JSON 原文）。
  String? lxInfo;

  /// 插件私有存储文件（JSON）的绝对路径，按 plugin id 隔离。
  final String storagePath;

  /// 仅供测试：URL → 预设响应，命中后不发真实网络请求。
  final Map<String, Object?> mockResponses;

  final int maxConcurrent;

  /// 插件 console / cielora.log 的输出回调。
  final void Function(String level, String message)? onLog;

  Isolate? _isolate;
  SendPort? _toWorker;
  ReceivePort? _fromWorker;
  Future<void>? _starting;
  int _seq = 0;
  final Map<int, Completer<Object?>> _inflight = <int, Completer<Object?>>{};
  final Map<int, Completer<String?>> _evalWaiters = <int, Completer<String?>>{};
  final List<Completer<void>> _waiters = <Completer<void>>[];
  int _active = 0;

  PluginRuntimeState _state = PluginRuntimeState.idle;
  int _consecutiveFailures = 0;
  String? _lastError;

  PluginRuntimeState get state => _state;
  String? get lastError => _lastError;
  bool get isRunning => _isolate != null;

  /// 重置熔断状态，允许再次启动。
  void resetCircuit() {
    _consecutiveFailures = 0;
    _lastError = null;
    if (_state == PluginRuntimeState.degraded ||
        _state == PluginRuntimeState.disabled) {
      _state = isRunning ? PluginRuntimeState.ready : PluginRuntimeState.idle;
    }
  }

  /// 启动运行时（幂等）。
  Future<void> ensureStarted({Duration timeout = const Duration(seconds: 20)}) {
    if (_isolate != null && _toWorker != null) return Future<void>.value();
    if (_state == PluginRuntimeState.disabled) {
      throw PluginHostException(pluginId, '插件已停用，请先重置：${_lastError ?? ''}');
    }
    return _starting ??= _spawn(timeout).whenComplete(() => _starting = null);
  }

  Future<void> _spawn(Duration timeout) async {
    final fromWorker = ReceivePort();
    final ready = Completer<void>();
    _fromWorker = fromWorker;

    fromWorker.listen(
      (dynamic raw) {
        if (raw is! Map) return;
        final type = raw['t'];
        if (type == 'port') {
          _toWorker = raw['port'] as SendPort;
          _toWorker!.send(<String, Object?>{
            't': 'init',
            'source': source,
            'storagePath': storagePath,
            'mode': mode,
            'mock': mockResponses,
          });
          return;
        }
        if (type == 'ready') {
          _state = PluginRuntimeState.ready;
          final info = raw['info'];
          if (info is String && info.trim().isNotEmpty) lxInfo = info;
          if (!ready.isCompleted) ready.complete();
          return;
        }
        if (type == 'initError') {
          final message = raw['message'] as String? ?? '未知错误';
          _lastError = message;
          _state = PluginRuntimeState.degraded;
          if (!ready.isCompleted) {
            ready.completeError(
              PluginHostException(pluginId, '插件初始化失败: $message'),
            );
          }
          _teardown();
          return;
        }
        if (type == 'result') {
          final id = raw['id'] as int?;
          final completer = id == null ? null : _inflight.remove(id);
          if (completer == null || completer.isCompleted) return;
          if (raw['ok'] == true) {
            completer.complete(raw['data']);
          } else {
            completer.completeError(
              PluginHostException(
                pluginId,
                raw['error'] as String? ?? '插件调用失败',
              ),
            );
          }
          return;
        }
        if (type == 'evalResult') {
          final id = raw['id'] as int?;
          final waiter = id == null ? null : _evalWaiters.remove(id);
          if (waiter == null || waiter.isCompleted) return;
          if (raw['ok'] == true) {
            waiter.complete(raw['text'] as String?);
          } else {
            waiter.completeError(
              PluginHostException(
                pluginId,
                raw['error'] as String? ?? 'JS 执行失败',
              ),
            );
          }
          return;
        }
        if (type == 'log') {
          onLog?.call('${raw['level'] ?? 'info'}', '${raw['message'] ?? ''}');
        }
      },
      onDone: () {
        _failAllPending('插件运行时已退出');
        _isolate = null;
        _toWorker = null;
        if (!ready.isCompleted) {
          ready.completeError(
            PluginHostException(pluginId, '插件运行时启动失败', crash: true),
          );
        }
      },
    );

    final isolate = await Isolate.spawn<List<Object?>>(
      pluginWorkerEntry,
      <Object?>[fromWorker.sendPort, null],
      debugName: 'cielora-plugin-$pluginId',
      errorsAreFatal: true,
    );
    _isolate = isolate;

    try {
      await ready.future.timeout(timeout);
    } on TimeoutException {
      _kill();
      throw PluginHostException(pluginId, '插件运行时启动超时', timedOut: true);
    }
  }

  /// 调用插件方法。`method` 对应 MusicFree 协议里的 search / getMediaSource / getLyric 等。
  Future<Object?> call(
    String method, {
    List<Object?> args = const <Object?>[],
    Duration timeout = const Duration(seconds: 20),
  }) async {
    await _acquire();
    try {
      return await _callInner(method, args, timeout);
    } finally {
      _release();
    }
  }

  Future<Object?> _callInner(
    String method,
    List<Object?> args,
    Duration timeout,
  ) async {
    await ensureStarted();
    final id = ++_seq;
    final completer = Completer<Object?>();
    _inflight[id] = completer;
    _toWorker!.send(<String, Object?>{
      't': 'call',
      'id': id,
      'method': method,
      'args': args,
    });
    try {
      final value = await completer.future.timeout(timeout);
      _consecutiveFailures = 0;
      if (_state == PluginRuntimeState.degraded)
        _state = PluginRuntimeState.ready;
      return value;
    } on TimeoutException {
      _inflight.remove(id);
      _registerFailure('调用 $method 超时（${timeout.inSeconds}s），插件已结束运行');
      _kill();
      throw PluginHostException(
        pluginId,
        '调用 $method 超时（${timeout.inSeconds}s）',
        timedOut: true,
      );
    } on PluginHostException catch (e) {
      // 插件自己抛的业务异常不参与熔断，只有运行时崩溃/退出才计数
      if (e.crash) _registerFailure(e.message);
      rethrow;
    }
  }

  /// 调用 LX 自定义源的 `request` 处理器（实际只用于 `action = musicUrl`）。
  Future<Object?> callLx(
    String platformKey,
    String action,
    Map<String, Object?> musicInfo, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    await _acquire();
    try {
      await ensureStarted();
      final id = ++_seq;
      final completer = Completer<Object?>();
      _inflight[id] = completer;
      final token = 'x${id}_${DateTime.now().microsecondsSinceEpoch}';
      _toWorker!.send(<String, Object?>{
        't': 'lxc',
        'id': id,
        'token': token,
        'source': platformKey,
        'action': action,
        'info': musicInfo,
      });
      try {
        return await completer.future.timeout(timeout);
      } on TimeoutException {
        _inflight.remove(id);
        _registerFailure('LX 取址超时（${timeout.inSeconds}s）');
        _kill();
        throw PluginHostException(
          pluginId,
          'LX 取址超时（${timeout.inSeconds}s）',
          timedOut: true,
        );
      }
    } finally {
      _release();
    }
  }

  /// 在插件运行时里直接执行一段 JS，返回其字符串结果。
  ///
  /// 用于读取插件的自述信息（`platform` / `version` / `author` 等），
  /// 这些字段只有跑起来才拿得到。
  Future<String?> evalText(
    String code, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    await ensureStarted();
    final id = ++_seq;
    final completer = Completer<String?>();
    _evalWaiters[id] = completer;
    _toWorker!.send(<String, Object?>{'t': 'eval', 'id': id, 'code': code});
    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _evalWaiters.remove(id);
      _registerFailure('执行 JS 片段超时');
      _kill();
      throw PluginHostException(pluginId, '执行 JS 片段超时', timedOut: true);
    }
  }

  void _registerFailure(String message) {
    _consecutiveFailures += 1;
    _lastError = message;
    if (_consecutiveFailures >= 3) {
      _state = PluginRuntimeState.disabled;
    } else if (_consecutiveFailures >= 2) {
      _state = PluginRuntimeState.degraded;
    }
  }

  Future<void> _acquire() async {
    if (_active < maxConcurrent) {
      _active += 1;
      return;
    }
    final waiter = Completer<void>();
    _waiters.add(waiter);
    await waiter.future;
    _active += 1;
  }

  void _release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeAt(0).complete();
      return;
    }
    if (_active > 0) _active -= 1;
  }

  void _failAllPending(String message) {
    final pending = List<Completer<Object?>>.of(_inflight.values);
    _inflight.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(
          PluginHostException(pluginId, message, crash: true),
        );
      }
    }
    final evals = List<Completer<String?>>.of(_evalWaiters.values);
    _evalWaiters.clear();
    for (final waiter in evals) {
      if (!waiter.isCompleted) {
        waiter.completeError(
          PluginHostException(pluginId, message, crash: true),
        );
      }
    }
  }

  void _kill() {
    try {
      _isolate?.kill(priority: Isolate.immediate);
    } catch (_) {}
    _isolate = null;
    _toWorker = null;
    _failAllPending('插件运行时已结束');
    if (_state != PluginRuntimeState.disabled) {
      _state = PluginRuntimeState.degraded;
    }
  }

  void _teardown() {
    try {
      _fromWorker?.close();
    } catch (_) {}
    _fromWorker = null;
    _kill();
  }

  /// 关闭并释放运行时。
  Future<void> dispose() async {
    try {
      _toWorker?.send(<String, Object?>{'t': 'dispose'});
    } catch (_) {}
    _teardown();
  }

  /// 插件版本的默认存储路径（按 id 隔离，调用方可提前创建目录）。
  static String defaultStoragePath(String cacheRoot, String pluginId) {
    final sep = Platform.pathSeparator;
    final safe = pluginId.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    return '$cacheRoot${sep}plugin_storage$sep$safe.json';
  }
}
