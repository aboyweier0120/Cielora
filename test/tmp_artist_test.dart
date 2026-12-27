import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/plugin_manifest.dart';
import 'package:cielora/sources/source_collection.dart';
import 'package:cielora/sources/platform_keys.dart';

void main() {
  test('歌手页与专辑页取数', () async {
    final script = File(r'D:\dev\cielora-probe\qs.js').readAsStringSync();
    final dir = await Directory.systemTemp.createTemp('a_');
    final s = MusicFreeSource(
      manifest: PluginManifest.forMusicFreeScript(id: 'mf_a', name: 'a', script: script),
      script: script,
      storageRoot: dir.path,
      onLog: (l, m) { if (l != 'info') print('LOG[$l] $m'); },
    );
    await s.init();
    final page = await s.topListDetail((await s.topLists()).first.items.first);
    final item = Map<String, dynamic>.from(page!.tracks.first.extra['mfItem'] as Map);
    print('曲目 ${page.tracks.first.title} artistId=${item['artistId']} albumId=${item['albumId']}');
    try {
      final works = await s.artistWorks(
        SourceCollection(id: '${item['artistId']}', title: '${item['artist']}', kind: SourceCollectionKind.artist, raw: item),
      );
      print('歌手页 ${works?.tracks.length} 首：${works?.tracks.take(5).map((t) => t.title).join(" / ")}');
    } catch (e) {
      print('歌手页 FAIL $e');
    }
    try {
      final album = await s.albumInfo(
        SourceCollection(id: '${item['albumId']}', title: '${item['album']}', kind: SourceCollectionKind.album, raw: item),
      );
      print('专辑页 ${album?.tracks.length} 首：${album?.tracks.take(5).map((t) => t.title).join(" / ")}');
    } catch (e) {
      print('专辑页 FAIL $e');
    }
    await s.dispose();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
