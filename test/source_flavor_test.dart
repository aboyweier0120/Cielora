import 'package:cielora/sources/plugin_manifest.dart';
import 'package:cielora/sources/source_flavor.dart';
import 'package:cielora/sources/source_group.dart';
import 'package:cielora/sources/source_probe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

PluginManifest _mf(
  String id,
  String name, {
  Set<String> platforms = const <String>{},
}) {
  return PluginManifest.fromJson(<String, dynamic>{
    'id': id,
    'name': name,
    'type': 'musicfree',
    'platforms': platforms.toList(),
    'config': <String, dynamic>{'script': 'module.exports = {}'},
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    SourceFlavorClassifier.resetCache();
  });

  group('音源分类', () {
    test('名称命中 DJ/串烧/电台 判为非音乐', () {
      var i = 0;
      for (final name in <String>['172Mix', 'DJ串烧集', 'CCTV听音', '宝贝DJ']) {
        final info = SourceFlavorClassifier.of(_mf('s${i++}', name));
        expect(
          info.flavor,
          SourceFlavor.nonMusic,
          reason: '$name 应判为非音乐',
        );
        expect(info.reason, isNotEmpty);
      }
    });

    test('声明六大平台之一的普通名字判为音乐', () {
      final info = SourceFlavorClassifier.of(
        _mf('kuwo', '酷我(念心音源)', platforms: <String>{'kw'}),
      );
      expect(info.flavor, SourceFlavor.music);
    });

    test('救回白名单优先：轻音乐不会被 DJ 词表误杀', () {
      final info = SourceFlavorClassifier.of(_mf('light', '好听轻音乐DJ版'));
      expect(info.flavor, SourceFlavor.music);
      expect(info.manual, isFalse);
    });

    test('没有任何特征时按音乐源处理，宁可放过不误关', () {
      final info = SourceFlavorClassifier.of(_mf('unknown', '某个音源'));
      expect(info.flavor, SourceFlavor.music);
    });

    test('手动改判覆盖自动判定，并且能持久化', () async {
      final manifest = _mf('dj1', '某DJ聚合');
      expect(
        SourceFlavorClassifier.of(manifest).flavor,
        SourceFlavor.nonMusic,
      );

      await SourceFlavorClassifier.setOverride(manifest.id, SourceFlavor.music);
      final manual = SourceFlavorClassifier.of(manifest);
      expect(manual.flavor, SourceFlavor.music);
      expect(manual.manual, isTrue);

      // 模拟重启：清缓存后从存储恢复改判。
      SourceFlavorClassifier.resetCache();
      await SourceFlavorClassifier.load();
      expect(SourceFlavorClassifier.of(manifest).flavor, SourceFlavor.music);

      await SourceFlavorClassifier.setOverride(manifest.id, null);
      expect(
        SourceFlavorClassifier.of(manifest).flavor,
        SourceFlavor.nonMusic,
      );
    });
  });

  group('聚合分组', () {
    test('一次导入多个源成组，删一个成员后组还在，删空后组消失', () async {
      final store = await SourceGroupStore.open();
      final group = await store.add(
        name: 'imwzh.com 聚合（3 个）',
        sourceIds: <String>['a', 'b', 'c'],
        url: 'https://www.imwzh.com/musicfree/index.php?ids=1,2,3&.json',
      );
      expect(store.load().single.sourceIds, <String>['a', 'b', 'c']);
      expect(group.id, isNotEmpty);

      await store.removeMember('b');
      final afterOne = store.load().single;
      expect(afterOne.sourceIds, <String>['a', 'c']);

      await store.removeMember('a');
      await store.removeMember('c');
      expect(store.load(), isEmpty);
    });
  });

  group('状态灯', () {
    test('检测结论持久化，重启后灯还亮着', () async {
      final store = await SourceProbeStore.open();
      final at = DateTime(2026, 12, 28, 14, 5);
      await store.set(
        'kuwo',
        SourceProbe(
          light: SourceLight.green,
          reason: '搜到 12 首',
          at: at,
          hits: 12,
        ),
      );
      await store.set(
        'lx:abc',
        SourceProbe(
          light: SourceLight.green,
          reason: '可用：网易云（flac/320k）',
          at: at,
          platforms: <String>['wy'],
        ),
      );

      final reopened = await SourceProbeStore.open();
      final probes = reopened.load();
      expect(probes['kuwo']!.light, SourceLight.green);
      expect(probes['kuwo']!.hits, 12);
      expect(probes['lx:abc']!.platforms, <String>['wy']);

      await reopened.clear('kuwo');
      expect(reopened.load().containsKey('kuwo'), isFalse);
    });

    test('灰=没检测过，不是已关闭', () {
      const probe = SourceProbe(light: SourceLight.grey, reason: '');
      expect(probe.light, SourceLight.grey);
    });
  });
}
