import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/plugin_manifest.dart';

void main() {
  test('importMusicSheet 能否取歌单曲目', () async {
    final script = File(r'D:\dev\cielora-probe\qs.js').readAsStringSync();
    final dir = await Directory.systemTemp.createTemp('s_');
    final s = MusicFreeSource(
      manifest: PluginManifest.forMusicFreeScript(id: 'mf_s', name: 's', script: script),
      script: script,
      storageRoot: dir.path,
      onLog: (l, m) { if (l != 'info') print('LOG[$l] $m'); },
    );
    await s.init();
    final tags = await s.recommendSheetTags();
    final daily = tags.first.items.first;
    final sheets = await s.recommendSheets(daily);
    print('分类 ${daily.title} 歌单 ${sheets.length}');
    final sheet = sheets.first;
    print('歌单 id=${sheet.id} title=${sheet.title} rawKeys=${sheet.raw.keys.join(",")}');
    final info = await s.sheetInfo(sheet);
    print('sheetInfo 曲目 ${info?.tracks.length}');
    try {
      final list = await s.evalProbeAsync("const r = await __pluginExports.importMusicSheet(${jsonEncode(sheet.id)}); sendMessage('__probeValue', JSON.stringify(r));");
      print('importMusicSheet 返回长度 ${list?.length}');
      print('前 300 字：${list?.substring(0, list.length > 300 ? 300 : list.length)}');
    } catch (e) {
      print('importMusicSheet FAIL $e');
    }
    await s.dispose();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
