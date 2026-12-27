import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/music_source.dart';
import 'package:cielora/sources/platform_keys.dart';
import 'package:cielora/sources/plugin_manifest.dart';
import 'package:cielora/sources/track_ref.dart';

void main() {
  group('平台与音质标识（对齐洛雪）', () {
    test('平台 key 解析', () {
      expect(PlatformKey.tryParse('kw'), PlatformKey.kw);
      expect(PlatformKey.tryParse('WY'), PlatformKey.wy);
      expect(PlatformKey.tryParse('unknown'), isNull);
      expect(PlatformKey.parseAll(['kg', 'tx', 'xx']), {
        PlatformKey.kg,
        PlatformKey.tx,
      });
      expect(PlatformKey.parseAll('kw,wy/mg'), {
        PlatformKey.kw,
        PlatformKey.wy,
        PlatformKey.mg,
      });
    });

    test('音质 key 解析', () {
      expect(Quality.tryParse('320k'), Quality.q320);
      expect(Quality.tryParse('flac24bit'), Quality.flac24bit);
      expect(Quality.parseAll(['128k', 'flac']), {
        Quality.q128,
        Quality.flac,
      });
    });

    test('音质降级链从高到低', () {
      expect(Quality.flac24bit.downgradeChain(), [
        Quality.flac24bit,
        Quality.flac,
        Quality.q320,
        Quality.q128,
      ]);
      expect(Quality.q320.downgradeChain(), [Quality.q320, Quality.q128]);
      expect(Quality.q128.downgradeChain(), [Quality.q128]);
    });
  });

  group('TrackRef', () {
    test('指纹忽略大小写、括号补充与标点', () {
      const a = TrackRef(
        sourceId: 's1',
        platform: PlatformKey.wy,
        songId: '1',
        title: '夜曲 (Live)',
        artist: '周杰伦',
      );
      const b = TrackRef(
        sourceId: 's2',
        platform: PlatformKey.wy,
        songId: '2',
        title: '夜曲',
        artist: '周 杰 伦',
      );
      expect(a.fingerprint, b.fingerprint);
    });

    test('不同歌手的同名曲不会被误判为同一首', () {
      const a = TrackRef(
        sourceId: 's1',
        platform: PlatformKey.kw,
        songId: '1',
        title: '后来',
        artist: '刘若英',
      );
      const b = TrackRef(
        sourceId: 's1',
        platform: PlatformKey.kw,
        songId: '2',
        title: '后来',
        artist: '张宇',
      );
      expect(a.fingerprint, isNot(b.fingerprint));
    });

    test('JSON 往返保持字段', () {
      const original = TrackRef(
        sourceId: 'demo',
        platform: PlatformKey.tx,
        songId: 'abc123',
        title: '晴天',
        artist: '周杰伦',
        album: '叶惠美',
        duration: Duration(seconds: 269),
        qualities: {Quality.flac, Quality.q320},
      );
      final restored = TrackRef.fromJson(original.toJson());
      expect(restored.sourceId, original.sourceId);
      expect(restored.platform, original.platform);
      expect(restored.songId, original.songId);
      expect(restored.title, original.title);
      expect(restored.artist, original.artist);
      expect(restored.duration, original.duration);
      expect(restored.qualities, original.qualities);
    });

    test('最高可用音质', () {
      const track = TrackRef(
        sourceId: 's',
        platform: PlatformKey.kg,
        songId: '1',
        title: 't',
        artist: 'a',
        qualities: {Quality.q128, Quality.flac, Quality.q320},
      );
      expect(track.bestQuality, Quality.flac);
    });
  });

  group('插件清单校验', () {
    Map<String, dynamic> base() => <String, dynamic>{
      'id': 'demo_source',
      'name': '演示音源',
      'type': 'musicfree',
      'platforms': ['kw', 'wy'],
      'qualities': ['128k', '320k'],
      'config': {
        'script': 'module.exports = {};',
      },
    };

    test('合法清单可解析', () {
      final manifest = PluginManifest.fromJson(base());
      expect(manifest.id, 'demo_source');
      expect(manifest.platforms, {PlatformKey.kw, PlatformKey.wy});
      expect(manifest.qualities, {Quality.q128, Quality.q320});
      expect(manifest.type, SourceType.musicFree);
    });

    test('缺少 name 报错', () {
      final json = base()..remove('name');
      expect(
        () => PluginManifest.fromJson(json),
        throwsA(isA<PluginFormatException>()),
      );
    });

    test('非法 id 报错', () {
      final json = base()..['id'] = 'Bad ID!';
      expect(
        () => PluginManifest.fromJson(json),
        throwsA(isA<PluginFormatException>()),
      );
    });

    test('未知类型报错', () {
      final json = base()..['type'] = 'magic';
      expect(
        () => PluginManifest.fromJson(json),
        throwsA(isA<PluginFormatException>()),
      );
    });

    test('洛雪脚本插件必须提供 script 或 scriptUrl', () {
      final json = base()
        ..['type'] = 'lx_script'
        ..['config'] = <String, dynamic>{};
      expect(
        () => PluginManifest.fromJson(json),
        throwsA(isA<PluginFormatException>()),
      );

      json['config'] = <String, dynamic>{'script': 'module.exports = {}'};
      final manifest = PluginManifest.fromJson(json);
      expect(manifest.type, SourceType.lxScript);
      expect(manifest.isLxScript, isTrue);
    });

    test('JSON 文本解析失败给出明确异常', () {
      expect(
        () => PluginManifest.parse('{not json'),
        throwsA(isA<PluginFormatException>()),
      );
      expect(
        () => PluginManifest.parse('[]'),
        throwsA(isA<PluginFormatException>()),
      );
    });
  });

  group('失败类型提示', () {
    test('每种失败都有中文说明', () {
      for (final kind in SourceFailureKind.values) {
        final failure = SourceFailure(kind, 'raw');
        expect(failure.userMessage.trim(), isNotEmpty);
      }
    });
  });
}
