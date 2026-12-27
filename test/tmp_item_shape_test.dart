import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/plugin_manifest.dart';

void main() {
  test('对比 item 结构', () async {
    final script = File(r'D:\dev\cielora-probe\qs.js').readAsStringSync();
    final dir = await Directory.systemTemp.createTemp('c_');
    final s = MusicFreeSource(
      manifest: PluginManifest.forMusicFreeScript(id: 'mf_c', name: 'c', script: script),
      script: script,
      storageRoot: dir.path,
    );
    await s.init();
    final res = await s.search(s.platforms.first, '谢谢一辈子');
    final hit = res.tracks.firstWhere((t) => t.title.contains('谢谢一辈子'), orElse: () => res.tracks.first);
    print('--- SEARCH item ---');
    print(const JsonEncoder.withIndent('  ').convert(hit.extra['mfItem']));
    final groups = await s.topLists();
    final page = await s.topListDetail(groups.first.items.first);
    final top = page!.tracks.first;
    print('--- TOPLIST item ---');
    print(const JsonEncoder.withIndent('  ').convert(top.extra['mfItem']));
    await s.dispose();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
