import 'package:cielora/models/music_models.dart';
import 'package:cielora/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 诊断页的"墓碑观测"口径（2026-12-30 收口：A-3 本阶段只观测、不清理）。
///
/// 这三个 getter 是给人看增长曲线的，一旦数错就会误导"要不要开始清理"的
/// 判断，所以单独守一遍：删歌留曲目墓碑、删歌单留歌单墓碑、体积随内容变大。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('墓碑观测：删歌留曲目墓碑、删歌单留歌单墓碑，体积随内容增长', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final library = LocalLibraryService.instance;
    await library.ensureLoaded();

    final baselineBytes = library.libraryPayloadBytes;
    final baselinePlaylistTombs = library.playlistTombstoneCount;
    final baselineSongTombs = library.songTombstoneCount;

    final a = const Song(id: 't1', hash: 'tomb_a', title: '墓碑测试 A', artist: '测试');
    final b = const Song(id: 't2', hash: 'tomb_b', title: '墓碑测试 B', artist: '测试');
    final playlist = await library.createPlaylist(
      '墓碑观测用例',
      songs: <Song>[a, b],
    );
    expect(
      library.libraryPayloadBytes,
      greaterThan(baselineBytes),
      reason: '多了一个歌单，v2 文档只会变大',
    );

    // 从歌单里移掉一首 → 留曲目墓碑。
    await library.removeSongFromPlaylist(playlist.id, a);
    expect(
      library.songTombstoneCount,
      baselineSongTombs + 1,
      reason: '移除歌单内的歌必须留墓碑，否则同步会被别的设备带回来',
    );
    expect(library.playlistTombstoneCount, baselinePlaylistTombs);

    // 删掉整个歌单 → 留歌单墓碑。
    await library.deletePlaylist(playlist.id);
    expect(
      library.playlistTombstoneCount,
      baselinePlaylistTombs + 1,
      reason: '删歌单也要留墓碑',
    );
    expect(
      library.playlistById(playlist.id),
      isNull,
      reason: '墓碑只是同步凭据，界面上这个歌单必须已经不在了',
    );
  });
}
