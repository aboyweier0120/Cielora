import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/plugin_manifest.dart';

void main() {
  test('raw sheet', () async {
    final script = File(r'D:\dev\cielora-probe\qs.js').readAsStringSync();
    final dir = await Directory.systemTemp.createTemp('cap_');
    final s = MusicFreeSource(
      manifest: PluginManifest.forMusicFreeScript(id: 'mf_cap', name: 'cap', script: script),
      script: script,
      storageRoot: dir.path,
    );
    await s.init();
    final text = await s.evalProbeAsync('const t = await __pluginExports.getRecommendSheetTags();'
        'const tag = t.pinned[0];'
        'const sheets = await __pluginExports.getRecommendSheetsByTag({id: tag.id, title: tag.title}, 1);'
        'const sheet = sheets.data[0];'
        'globalThis.__sheet = sheet;'
        'const info = await __pluginExports.getMusicSheetInfo(sheet, 1);'
        'return JSON.stringify({sheetKeys: Object.keys(sheet), infoKeys: Object.keys(info), info: info}).slice(0, 700);');
    print('RAW $text');
    final text2 = await s.evalProbeAsync('const info = await __pluginExports.getMusicSheetInfo(globalThis.__sheet, 1);'
        'return JSON.stringify(info).slice(0, 500);');
    print('RAW2 $text2');
    await s.dispose();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
