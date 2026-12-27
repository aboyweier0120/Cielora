import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/plugin_manifest.dart';

void main() {
  test('各分类歌单详情可用性', () async {
    final script = File(r'D:\dev\cielora-probe\qs.js').readAsStringSync();
    final dir = await Directory.systemTemp.createTemp('t_');
    final s = MusicFreeSource(
      manifest: PluginManifest.forMusicFreeScript(id: 'mf_t', name: 't', script: script),
      script: script,
      storageRoot: dir.path,
    );
    await s.init();
    final tags = await s.recommendSheetTags();
    for (final group in tags) {
      for (final tag in group.items.take(2)) {
        try {
          final sheets = await s.recommendSheets(tag);
          if (sheets.isEmpty) { print('$group.title/${tag.title}: 无歌单'); continue; }
          var ok = 0;
          for (final sheet in sheets.take(3)) {
            final info = await s.sheetInfo(sheet);
            if ((info?.tracks.length ?? 0) > 0) ok++;
          }
          print('${group.title}/${tag.title}: ${sheets.length} 个歌单，前3个可用 $ok');
        } catch (e) {
          print('${group.title}/${tag.title}: FAIL $e');
        }
      }
    }
    await s.dispose();
  }, timeout: const Timeout(Duration(minutes: 6)));
}
