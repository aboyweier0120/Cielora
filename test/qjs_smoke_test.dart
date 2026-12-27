// QuickJS 引擎冒烟测试（真机 FFI，非 mock）。
//
// 目的：确认 quickjs_engine 在 Windows 上不仅能编译，还能真正执行脚本、
// 与 Dart 双向通信、跑 Promise。这是音源插件宿主最底层的依赖。
//
// 运行前需要先构建过一次 Windows 产物，并指定桥接库路径：
//   $env:LIBQUICKJSC_TEST_PATH = 'D:\dev\Cielora\build\windows\x64\runner\Release\quickjs_c_bridge_plugin.dll'
//   flutter test test/qjs_smoke_test.dart
// 未指定时测试自动跳过，避免在没有产物的机器上误报失败。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quickjs_engine/quickjs_engine.dart';

String? _bridgePath() {
  final env = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  if (env != null && env.isNotEmpty && File(env).existsSync()) return env;
  return null;
}

void main() {
  final bridge = _bridgePath();

  group('QuickJS 引擎', () {
    late JavascriptRuntime rt;

    setUp(() {
      rt = getJavascriptRuntime(xhr: false);
    });

    tearDown(() {
      rt.dispose();
    });

    test('执行基本表达式与中文 JSON', () {
      final r1 = rt.evaluate('1 + 1');
      expect(r1.isError, isFalse, reason: r1.stringResult);
      expect(r1.stringResult.trim(), '2');

      final r2 = rt.evaluate('JSON.stringify({ name: "中文", list: [1, 2, 3] })');
      final decoded = jsonDecode(r2.stringResult) as Map<String, dynamic>;
      expect(decoded['name'], '中文');
      expect((decoded['list'] as List).length, 3);
    });

    test('支持 ES2020 语法（可选链 / Proxy / 迭代器 / BigInt）', () {
      final r = rt.evaluate('''
        var obj = { a: { b: 42 } };
        var proxyHit = 0;
        var p = new Proxy(obj, {
          get: function (t, k) { proxyHit++; return t[k]; }
        });
        var sum = 0;
        for (var v of [1, 2, 3]) { sum += v; }
        JSON.stringify({
          optional: obj?.a?.b,
          nullish: (null ?? "fallback"),
          proxyHit: (p.a, proxyHit > 0),
          sum: sum,
          bigint: (typeof 10n === "bigint"),
          named: /(?<year>\\d{4})/.exec("2026").groups.year
        });
      ''');
      expect(r.isError, isFalse, reason: r.stringResult);
      final m = jsonDecode(r.stringResult) as Map<String, dynamic>;
      expect(m['optional'], 42);
      expect(m['nullish'], 'fallback');
      expect(m['proxyHit'], true);
      expect(m['sum'], 6);
      expect(m['bigint'], true);
      expect(m['named'], '2026');
    });

    test('执行异常被正确标记为错误而不是崩溃', () {
      final r = rt.evaluate('throw new Error("boom")');
      expect(r.isError, isTrue, reason: '异常应被捕获并标记');
      expect(r.stringResult.contains('boom'), isTrue);
    });

    test('Dart 与 JS 双向通信', () async {
      final received = <String>[];
      rt.onMessage('probeEcho', (dynamic args) {
        received.add(jsonEncode(args));
      });

      final r = rt.evaluate('''
        sendMessage("probeEcho", JSON.stringify({ v: 7, s: "你好" }));
        "sent";
      ''');
      expect(r.isError, isFalse, reason: r.stringResult);

      // sendMessage 是异步回到 Dart 侧通道的，给它一点时间。
      for (var i = 0; i < 50 && received.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(received, isNotEmpty, reason: 'Dart 侧通道没有收到消息');
      expect(received.join(), contains('你好'));
    });

    // 插件里的方法几乎都是 async / 返回 Promise，宿主不能靠同步求值拿结果。
    // 正式路径：插件 resolve 后用 sendMessage 把结果推回 Dart，宿主按调用 id 配对。
    test('Promise 结果能经通道回到 Dart（宿主异步取值的正式路径）', () async {
      final results = <String>[];
      rt.onMessage('probeResult', (dynamic args) {
        results.add(jsonEncode(args));
      });

      final r = rt.evaluate('''
        Promise.resolve(41 + 1).then(function (v) {
          sendMessage("probeResult", JSON.stringify({ v: v }));
        });
        "pending";
      ''');
      expect(r.isError, isFalse, reason: r.stringResult);

      for (var i = 0; i < 100 && results.isEmpty; i++) {
        rt.executePendingJob();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(results, isNotEmpty, reason: 'Promise 结果没有回到 Dart');
      expect(results.join(), contains('42'));
    });

    // 模拟真实插件形状：async 方法 + setTimeout 延时 + 返回数组。
    test('async 插件函数 + setTimeout 能完整跑通', () async {
      final results = <String>[];
      rt.onMessage('probeAsync', (dynamic args) {
        results.add(jsonEncode(args));
      });

      final r = rt.evaluate('''
        function search(keyword) {
          return new Promise(function (resolve) {
            setTimeout(function () {
              resolve([{ title: keyword + " - 结果1" }, { title: keyword + " - 结果2" }]);
            }, 20);
          });
        }
        search("晴天").then(function (list) {
          sendMessage("probeAsync", JSON.stringify({ code: 200, data: list }));
        });
        "started";
      ''');
      expect(r.isError, isFalse, reason: r.stringResult);

      for (var i = 0; i < 200 && results.isEmpty; i++) {
        rt.executePendingJob();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(results, isNotEmpty, reason: 'async 插件函数没有返回结果');
      final payload =
          jsonDecode(jsonDecode(results.first) is String
                  ? jsonDecode(results.first) as String
                  : results.first)
              as Map<String, dynamic>;
      expect(payload['code'], 200);
      expect((payload['data'] as List).length, 2);
    });

    test('能在同一运行时重复执行（模拟多次取址）', () {
      for (var i = 0; i < 5; i++) {
        final r = rt.evaluate('var acc = (typeof acc === "number" ? acc : 0) + $i; acc');
        expect(r.isError, isFalse, reason: r.stringResult);
      }
      final last = rt.evaluate('acc');
      expect(last.stringResult.trim(), '10');
    });
  }, skip: bridge == null
      ? '未设置 LIBQUICKJSC_TEST_PATH（先构建 Windows 产物后再跑）'
      : false);
}
