// 洛雪（LX）自定义源宿主冒烟测试：真机 FFI + 真 isolate。
//
// 需要指向构建产物里的桥接 dll，否则自动 skip：
//   $env:LIBQUICKJSC_TEST_PATH='D:\dev\Cielora\build\windows\x64\runner\Release\quickjs_c_bridge_plugin.dll'
//   flutter test test/lx_host_test.dart
//
// 这里用一份「合成」的 LX 脚本验证通道：它不访问网络，只按协议上报能力、
// 处理 musicUrl。真实音源脚本由用户自己导入。

import 'dart:convert';
import 'dart:io';

import 'package:cielora/sources/music_source.dart';
import 'package:cielora/sources/lx/lx_source.dart';
import 'package:cielora/sources/platform_keys.dart';
import 'package:cielora/sources/plugin_host/plugin_host.dart';
import 'package:cielora/sources/track_ref.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一份最小可用的 LX 自定义源：只声明酷我，只为 musicUrl 出地址。
const String _kFakeLxScript = r'''
/**
 * @name 测试取链源
 * @description 只用于冒烟测试
 * @version 1.0.0
 * @author cielora
 * @homepage https://example.com
 */

const { EVENT_NAMES, on, send } = globalThis.lx

on(EVENT_NAMES.request, ({ source, action, info }) => {
  if (action !== 'musicUrl') return Promise.reject(new Error('只支持 musicUrl'))
  if (source !== 'kw') return Promise.reject(new Error('没声明这个平台 ' + source))
  if (!info.songmid) return Promise.reject(new Error('缺少 songmid'))
  if (info.songmid === 'missing') return Promise.reject(new Error('版权方不给地址'))
  return Promise.resolve({ type: 'url', url: 'https://mock.local/kw/' + info.songmid + '.mp3' })
})

send(EVENT_NAMES.inited, {
  status: true,
  openDevTools: false,
  sources: {
    kw: {
      name: '测试酷我',
      type: 'music',
      actions: ['musicUrl'],
      qualitys: ['128k', '320k']
    }
  }
})
''';

void main() {
  final dllPath = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  if (dllPath == null || dllPath.isEmpty || !File(dllPath).existsSync()) {
    // 没有构建产物时跳过，不阻塞日常 `flutter test`
    return;
  }

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('cielora_lx_host_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  TrackRef track(String songId) => TrackRef(
    sourceId: 'mf_test',
    platform: PlatformKey.kw,
    songId: songId,
    title: '晴天',
    artist: '周杰伦',
    duration: const Duration(seconds: 269),
  );

  test('LX 模式能读到脚本上报的能力清单', () async {
    final handle = PluginWorkerHandle(
      pluginId: 'lx_test',
      source: _kFakeLxScript,
      storagePath: '${tempDir.path}${Platform.pathSeparator}storage.json',
      mode: 'lx',
    );
    addTearDown(handle.dispose);
    await handle.ensureStarted();
    expect(handle.state, PluginRuntimeState.ready);

    final raw = handle.lxInfo;
    expect(raw, isNotNull);
    final info = jsonDecode(raw!) as Map<String, dynamic>;
    final sources = info['sources'] as Map<String, dynamic>;
    expect(sources.keys, contains('kw'));
    final kw = sources['kw'] as Map<String, dynamic>;
    expect(kw['name'], '测试酷我');
    expect(kw['actions'], contains('musicUrl'));
  });

  test('callLx 能拿到播放地址', () async {
    final handle = PluginWorkerHandle(
      pluginId: 'lx_test',
      source: _kFakeLxScript,
      storagePath: '${tempDir.path}${Platform.pathSeparator}storage.json',
      mode: 'lx',
    );
    addTearDown(handle.dispose);

    final result = await handle.callLx('kw', 'musicUrl', <String, Object?>{
      'songmid': 'abc123',
      'name': '晴天',
    });
    expect(result, isA<Map>());
    expect((result as Map)['url'], 'https://mock.local/kw/abc123.mp3');
  });

  test('脚本抛错时包装成 PluginHostException', () async {
    final handle = PluginWorkerHandle(
      pluginId: 'lx_test',
      source: _kFakeLxScript,
      storagePath: '${tempDir.path}${Platform.pathSeparator}storage.json',
      mode: 'lx',
    );
    addTearDown(handle.dispose);

    await expectLater(
      handle.callLx('kw', 'musicUrl', <String, Object?>{'songmid': 'missing'}),
      throwsA(isA<PluginHostException>()),
    );
    // 业务异常不该打死运行时
    expect(handle.state, PluginRuntimeState.ready);
  });

  test('LxSource 解析头部注释与声明，并能取址', () async {
    final lx = LxSource(
      id: 'lx_fake',
      script: _kFakeLxScript,
      storagePath: '${tempDir.path}${Platform.pathSeparator}lx.json',
    );
    addTearDown(lx.dispose);

    lx.readHeader();
    expect(lx.name, '测试取链源');
    expect(lx.version, '1.0.0');
    expect(lx.author, 'cielora');

    await lx.init();
    expect(lx.isReady, isTrue);
    expect(lx.declared.keys, contains(PlatformKey.kw));
    final kw = lx.declared[PlatformKey.kw]!;
    expect(kw.canResolveUrl, isTrue);
    expect(kw.qualities, containsAll(<Quality>[Quality.q128, Quality.q320]));

    final resolved = await lx.resolve(PlatformKey.kw, track('abc123'), Quality.q320);
    expect(resolved.url, 'https://mock.local/kw/abc123.mp3');
    expect(resolved.quality, Quality.q320);
  });

  test('音源拿不到地址时给出可读的失败原因', () async {
    final lx = LxSource(
      id: 'lx_fake',
      script: _kFakeLxScript,
      storagePath: '${tempDir.path}${Platform.pathSeparator}lx.json',
    );
    addTearDown(lx.dispose);
    await lx.init();

    await expectLater(
      lx.resolve(PlatformKey.kw, track('missing'), Quality.q320),
      throwsA(
        isA<SourceFailure>().having(
          (e) => e.message,
          'message',
          contains('版权方不给地址'),
        ),
      ),
    );
  });

  test('没声明平台时直接判定不支持，不去打扰脚本', () async {
    final lx = LxSource(
      id: 'lx_fake',
      script: _kFakeLxScript,
      storagePath: '${tempDir.path}${Platform.pathSeparator}lx.json',
    );
    addTearDown(lx.dispose);
    await lx.init();

    await expectLater(
      lx.resolve(PlatformKey.wy, track('1'), Quality.q320),
      throwsA(
        isA<SourceFailure>().having(
          (e) => e.kind,
          'kind',
          SourceFailureKind.unsupportedPlatform,
        ),
      ),
    );
  });
}
