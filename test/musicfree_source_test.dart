// MusicFree 协议映射的冒烟测试（真机 FFI + 真 isolate + 假插件）。
//
// 和 plugin_host_test 一样需要桥接 dll：
//   $env:LIBQUICKJSC_TEST_PATH='D:\dev\Cielora\build\windows\x64\runner\Release\quickjs_c_bridge_plugin.dll'
//   flutter test test/musicfree_source_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/music_source.dart';
import 'package:cielora/sources/musicfree/musicfree_models.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/platform_keys.dart';
import 'package:cielora/sources/plugin_manifest.dart';

const String _kPlugin = r'''
const axios = require('axios');

module.exports = {
  platform: 'wy',
  version: '1.2.3',
  author: 'tester',
  name: '测试音源',
  srcUrl: 'https://example.com/plugin.js',

  search: async function (query, page, type) {
    return {
      isEnd: page >= 2,
      data: [
        {
          platform: 'wy',
          id: 'track-' + page,
          title: '晴天',
          artist: '周杰伦',
          album: '叶惠美',
          artwork: 'https://img.local/cover.jpg',
          duration: 269000,
          qualities: ['low', 'high', 'super']
        }
      ]
    };
  },

  getMediaSource: async function (musicItem, quality) {
    return {
      url: 'https://media.local/' + musicItem.id + '-' + quality + '.mp3',
      headers: { Referer: 'https://music.local/' },
      userAgent: 'CieloraTest/1.0'
    };
  },

  getLyric: async function (musicItem, quality) {
    return { rawLrc: '[00:00.00]从前从前', translation: '[00:00.00]Once upon' };
  }
};
''';

void main() {
  final dllPath = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  if (dllPath == null || dllPath.isEmpty || !File(dllPath).existsSync()) {
    return;
  }

  late Directory tempDir;
  late MusicFreeSource source;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('cielora_musicfree_');
    final manifest = PluginManifest.forMusicFreeScript(
      id: 'mf_test_plugin',
      name: '导入时的临时名',
      script: _kPlugin,
    );
    source = MusicFreeSource(
      manifest: manifest,
      script: _kPlugin,
      storageRoot: tempDir.path,
    );
    await source.init();
  });

  tearDown(() async {
    await source.dispose();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('初始化后从插件自述信息回填元信息', () {
    expect(source.isReady, isTrue);
    expect(source.type, SourceType.musicFree);
    expect(source.name, '测试音源');
    expect(source.version, '1.2.3');
    expect(source.author, 'tester');
    expect(source.platformRaw, 'wy');
    expect(source.platforms, <PlatformKey>{PlatformKey.wy});
  });

  test('search 把 MusicItem 映射成 TrackRef', () async {
    final result = await source.search(PlatformKey.wy, '晴天');
    expect(result.tracks, hasLength(1));
    final track = result.tracks.single;
    expect(track.title, '晴天');
    expect(track.artist, '周杰伦');
    expect(track.album, '叶惠美');
    expect(track.songId, 'track-1');
    expect(track.platform, PlatformKey.wy);
    expect(track.coverUrl, 'https://img.local/cover.jpg');
    expect(track.duration, const Duration(milliseconds: 269000));
    expect(track.qualities, contains(Quality.flac));
    // 原始 MusicItem 必须被带回来，取链要原样交还插件
    expect(track.extra['mfItem'], isA<Map>());
    expect(result.hasMore, isTrue);
  });

  test('resolve 用原始 MusicItem 取链并带回请求头', () async {
    final result = await source.search(PlatformKey.wy, '晴天');
    final resolved = await source.resolve(
      PlatformKey.wy,
      result.tracks.single,
      Quality.flac,
    );
    expect(resolved.url, 'https://media.local/track-1-super.mp3');
    expect(resolved.headers['Referer'], 'https://music.local/');
    expect(resolved.headers['User-Agent'], 'CieloraTest/1.0');
  });

  test('lyric 解析 rawLrc 与翻译', () async {
    final result = await source.search(PlatformKey.wy, '晴天');
    final lyric = await source.lyric(PlatformKey.wy, result.tracks.single);
    expect(lyric, isNotNull);
    expect(lyric!.lrc, '[00:00.00]从前从前');
    expect(lyric.translation, '[00:00.00]Once upon');
    expect(lyric.isEmpty, isFalse);
  });

  test('枚举装不下的平台落到 other，原始串不丢', () {
    final track = trackFromMfItem(
      <String, dynamic>{
        'platform': 'bilibili',
        'id': 'bv1',
        'title': '某首翻唱',
        'artist': 'up 主',
      },
      sourceId: 'mf_x',
      fallbackQualities: const <Quality>{Quality.q128},
    );
    expect(track.platform, PlatformKey.other);
    expect(track.extra['mfPlatform'], 'bilibili');
    expect(track.qualities, <Quality>{Quality.q128});
  });
}
