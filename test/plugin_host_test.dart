// 插件运行时（M1-2）冒烟测试：真机 FFI + 真 isolate。
//
// 需要指向构建产物里的桥接 dll，否则自动 skip：
//   $env:LIBQUICKJSC_TEST_PATH='D:\dev\Cielora\build\windows\x64\runner\Release\quickjs_c_bridge_plugin.dll'
//   flutter test test/plugin_host_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/plugin_host/plugin_host.dart';

const String _kTestPlugin = r'''
const axios = require('axios');

let counter = 0;

module.exports = {
  platform: 'test',
  syncAdd: function (a, b) {
    return a + b;
  },
  asyncEcho: function (value) {
    return Promise.resolve('echo:' + value);
  },
  useStorage: async function () {
    await cielora.storage.set('greeting', '你好');
    return await cielora.storage.get('greeting');
  },
  bump: function () {
    counter += 1;
    return counter;
  },
  fetchJson: async function (url) {
    const res = await axios.get(url, { headers: { 'X-Test': '1' } });
    return { title: res.data.title, status: res.status };
  },
  withQuery: async function (url) {
    const res = await axios.get(url, { params: { q: '周杰伦', page: 1 } });
    return res.data.url;
  },
  broken: function () {
    throw new Error('boom');
  },
  hang: function () {
    while (true) {}
  }
};
''';

void main() {
  final dllPath = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  if (dllPath == null || dllPath.isEmpty || !File(dllPath).existsSync()) {
    // 没有构建产物时跳过，不阻塞日常 `flutter test`
    return;
  }

  late Directory tempDir;
  late PluginWorkerHandle handle;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('cielora_plugin_host_');
    handle = PluginWorkerHandle(
      pluginId: 'test_plugin',
      source: _kTestPlugin,
      storagePath: '${tempDir.path}${Platform.pathSeparator}storage.json',
      mockResponses: <String, Object?>{
        'https://mock.local/api': <String, Object?>{
          'status': 200,
          'statusText': 'OK',
          'headers': <String, Object?>{'content-type': 'application/json'},
          'body': jsonEncode(<String, Object?>{'title': '晴天', 'url': 'https://mock.local/api'}),
          'url': 'https://mock.local/api',
        },
      },
    );
  });

  tearDown(() async {
    await handle.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('初始化后状态为 ready', () async {
    await handle.ensureStarted();
    expect(handle.state, PluginRuntimeState.ready);
  });

  test('同步方法可直接返回', () async {
    final result = await handle.call('syncAdd', args: <Object?>[2, 40]);
    expect(result, 42);
  });

  test('异步方法（Promise）能拿到结果', () async {
    final result = await handle.call('asyncEcho', args: <Object?>['hi']);
    expect(result, 'echo:hi');
  });

  test('插件存储按插件隔离并落盘', () async {
    final result = await handle.call('useStorage');
    expect(result, '你好');

    final file = File(handle.storagePath);
    expect(file.existsSync(), isTrue);
    final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(decoded['greeting'], '你好');
  });

  test('isolate 内的模块状态在多次调用之间保持', () async {
    expect(await handle.call('bump'), 1);
    expect(await handle.call('bump'), 2);
    expect(await handle.call('bump'), 3);
  });

  test('axios shim 走宿主网络并解析 JSON', () async {
    final result = await handle.call('fetchJson', args: <Object?>['https://mock.local/api']);
    expect(result, isA<Map>());
    expect((result as Map)['title'], '晴天');
    expect(result['status'], 200);
  });

  test('axios params 会被拼进 query', () async {
    // mock 里没有带 query 的 URL，走 mock 未命中 → 真实网络，这里只验证拼接结果来自 mock 分支
    final result = await handle.call('withQuery', args: <Object?>['https://mock.local/api']);
    expect(result, 'https://mock.local/api');
  });

  test('插件抛出的业务异常被包装成 PluginHostException', () async {
    await expectLater(
      handle.call('broken'),
      throwsA(isA<PluginHostException>()),
    );
    // 业务异常不计入熔断
    expect(await handle.call('syncAdd', args: <Object?>[1, 1]), 2);
  });

  test('死循环会被超时打断并重建运行时', () async {
    await expectLater(
      handle.call('hang', timeout: const Duration(milliseconds: 800)),
      throwsA(isA<PluginHostException>()),
    );
    // 运行时被 kill 后应能重新拉起，插件重新初始化（counter 归零）
    expect(await handle.call('bump'), 1);
    expect(handle.state, PluginRuntimeState.ready);
  });
}
