// 「MusicFree 取不到地址 → 洛雪 LX 兜底」的端到端冒烟测试。
//
// 需要桥接 dll，否则自动 skip：
//   $env:LIBQUICKJSC_TEST_PATH='D:\dev\Cielora\build\x64\runner\Release\quickjs_c_bridge_plugin.dll'
//   flutter test test/lx_fallback_test.dart

import 'dart:io';

import 'package:cielora/sources/music_source.dart';
import 'package:cielora/sources/lx/lx_store.dart';
import 'package:cielora/sources/source_manager.dart';
import 'package:cielora/sources/source_store.dart';
import 'package:cielora/sources/plugin_manifest.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 能搜到歌、但取链必然失败的 MusicFree 插件（模拟「平台接口要签名/被限流」）。
const String _kBrokenPlugin = r'''
module.exports = {
  platform: 'kw',
  version: '1.0.0',
  author: 'tester',
  name: '取链会失败的插件',
  search: async function (query, page, type) {
    return {
      isEnd: true,
      data: [
        {
          platform: 'kw',
          id: 'abc123',
          title: '晴天',
          artist: '周杰伦',
          album: '叶惠美',
          duration: 269
        }
      ]
    };
  },
  getMediaSource: async function (musicItem, quality) {
    throw new Error('后端返回异常 429');
  }
};
''';

/// 同一平台的洛雪脚本：拿到 songmid 就能出地址。
const String _kLxFake = r'''
/**
 * @name 兜底取链源
 * @version 1.0.0
 * @author cielora
 */
const { EVENT_NAMES, on, send } = globalThis.lx

on(EVENT_NAMES.request, ({ source, action, info }) => {
  if (action !== 'musicUrl') return Promise.reject(new Error('只支持 musicUrl'))
  if (source !== 'kw') return Promise.reject(new Error('没声明 ' + source))
  return Promise.resolve({ type: 'url', url: 'https://lx.local/kw/' + info.songmid + '.mp3' })
})

send(EVENT_NAMES.inited, {
  sources: {
    kw: { name: '兜底酷我', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] }
  }
})
''';

void main() {
  final dllPath = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  if (dllPath == null || dllPath.isEmpty || !File(dllPath).existsSync()) {
    return;
  }

  late Directory tempDir;
  late SourceManager manager;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('cielora_lx_fallback_');
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = await SourceStore.open();
    final lxStore = await LxSourceStore.open();
    await store.importManifest(
      PluginManifest.forMusicFreeScript(
        id: 'mf_lx_fallback',
        name: '取链会失败的插件',
        script: _kBrokenPlugin,
      ),
    );
    await lxStore.import(_kLxFake);
    manager = SourceManager(
      store: store,
      lxStore: lxStore,
      pluginStorageRoot: tempDir.path,
    );
    await manager.reload();
  });

  tearDown(() async {
    await manager.disposeAll();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('插件取不到地址时自动落到 LX 取链源', () async {
    final plugin = manager.installed.single;
    final found = await manager.searchInSource(plugin.id, '晴天');
    expect(found.tracks, hasLength(1));

    expect(manager.hasLxFallback, isTrue);
    final resolved = await manager.resolve(found.tracks.single);
    expect(resolved.url, 'https://lx.local/kw/abc123.mp3');
  });

  test('没有 LX 兜底时仍旧如实报失败', () async {
    await manager.disposeAll();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = await SourceStore.open();
    await store.importManifest(
      PluginManifest.forMusicFreeScript(
        id: 'mf_lx_fallback',
        name: '取链会失败的插件',
        script: _kBrokenPlugin,
      ),
    );
    final bare = SourceManager(
      store: store,
      pluginStorageRoot: tempDir.path,
    );
    await bare.reload();
    addTearDown(bare.disposeAll);

    final found = await bare.searchInSource(bare.installed.single.id, '晴天');
    expect(bare.hasLxFallback, isFalse);
    await expectLater(
      bare.resolve(found.tracks.single),
      throwsA(isA<SourceFailure>()),
    );
  });
}
