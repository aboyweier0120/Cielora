import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/plugin_manifest.dart';
import 'package:cielora/sources/platform_keys.dart';

void main() {
  test('quality 复现', () async {
    final script = File(r'D:\dev\cielora-probe\qs.js').readAsStringSync();
    final dir = await Directory.systemTemp.createTemp('q_');
    final s = MusicFreeSource(
      manifest: PluginManifest.forMusicFreeScript(id: 'mf_q', name: 'q', script: script),
      script: script,
      storageRoot: dir.path,
      onLog: (l, m) { if (l == 'error') print('LOG $m'); },
    );
    await s.init();
    print('QUALITIES ${s.qualities.map((q) => q.key).join(",")} platforms=${s.platforms.map((p) => p.key).join(",")}');
    final res = await s.search(s.platforms.first, '谢谢一辈子');
    final t = res.tracks.first;
    print('TRACK ${t.title} qualities=${t.qualities.map((q) => q.key).join(",")} best=${t.bestQuality?.key}');
    for (final q in Quality.values) {
      try {
        final r = await s.resolve(t.platform, t, q);
        print('RESOLVE ${q.key} -> ok ${r.quality.key} ${r.url.substring(0, 50)}');
      } catch (e) {
        print('RESOLVE ${q.key} -> FAIL $e');
      }
    }
    await s.dispose();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
