import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/plugin_manifest.dart';
import 'package:cielora/sources/platform_keys.dart';

void main() {
  test('vip 与非 vip 取链', () async {
    final script = File(r'D:\dev\cielora-probe\qs.js').readAsStringSync();
    final dir = await Directory.systemTemp.createTemp('v_');
    final s = MusicFreeSource(
      manifest: PluginManifest.forMusicFreeScript(id: 'mf_v', name: 'v', script: script),
      script: script,
      storageRoot: dir.path,
    );
    await s.init();
    final groups = await s.topLists();
    final page = await s.topListDetail(groups.first.items.first);
    final tracks = page!.tracks;
    final free = tracks.where((t) => (t.extra['mfItem'] as Map)['_vip'] != true).toList();
    final vip = tracks.where((t) => (t.extra['mfItem'] as Map)['_vip'] == true).toList();
    print('榜单 ${tracks.length} 首，免费 ${free.length}，vip ${vip.length}');
    for (final t in free.take(3)) {
      try {
        final r = await s.resolve(t.platform, t, Quality.q320);
        print('FREE ${t.title} -> ok ${r.url.substring(0, 50)}');
      } catch (e) {
        print('FREE ${t.title} -> FAIL $e');
      }
    }
    for (final t in vip.take(2)) {
      try {
        final r = await s.resolve(t.platform, t, Quality.q320);
        print('VIP ${t.title} -> ok ${r.url.substring(0, 50)}');
      } catch (e) {
        print('VIP ${t.title} -> FAIL $e');
      }
    }
    await s.dispose();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
