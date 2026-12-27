import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/plugin_manifest.dart';
import 'package:cielora/sources/platform_keys.dart';

void main() {
  test('榜单曲目取链', () async {
    final script = File(r'D:\dev\cielora-probe\qs.js').readAsStringSync();
    final dir = await Directory.systemTemp.createTemp('r_');
    final s = MusicFreeSource(
      manifest: PluginManifest.forMusicFreeScript(id: 'mf_r', name: 'r', script: script),
      script: script,
      storageRoot: dir.path,
      onLog: (l, m) { if (l != 'info') print('LOG[$l] $m'); },
    );
    await s.init();
    final groups = await s.topLists();
    final top = groups.first.items.first;
    final page = await s.topListDetail(top);
    print('榜单 ${top.title} 曲目 ${page?.tracks.length}');
    for (final t in page!.tracks.take(3)) {
      print('ITEM keys=${(t.extra['mfItem'] as Map).keys.join(",")}');
      for (final q in [Quality.q320, Quality.flac, Quality.flac24bit]) {
        try {
          final r = await s.resolve(t.platform, t, q);
          print('  ${t.title} ${q.key} -> ok ${r.url.substring(0, 40)}');
        } catch (e) {
          print('  ${t.title} ${q.key} -> FAIL $e');
        }
      }
    }
    await s.dispose();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
