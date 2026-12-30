import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/models/library_doc.dart';
import 'package:cielora/services/library_merge.dart';

/// 合并规则的 8 条单测（任务书 §7 批 2 要求）。
SongEntry _like(
  String key,
  int updatedAt, {
  String device = 'A',
  bool deleted = false,
}) => SongEntry(
  key: key,
  updatedAt: updatedAt,
  deviceId: device,
  deleted: deleted,
  song: deleted ? null : <String, dynamic>{'id': key, 'hash': key},
);

KeyEntry _unlike(String key, int updatedAt, {String device = 'A'}) =>
    KeyEntry(key: key, updatedAt: updatedAt, deviceId: device);

PlaylistEntry _playlist(
  String id,
  int updatedAt, {
  String name = '歌单',
  String device = 'A',
  bool deleted = false,
  List<SongEntry> songs = const [],
}) => PlaylistEntry(
  id: id,
  name: name,
  createdAtMs: 1000,
  updatedAt: updatedAt,
  deviceId: device,
  deleted: deleted,
  songs: songs,
);

LibraryDoc _doc({
  String device = 'A',
  int updatedAt = 100,
  List<SongEntry> liked = const [],
  List<KeyEntry> unliked = const [],
  List<PlaylistEntry> playlists = const [],
}) => LibraryDoc(
  deviceId: device,
  updatedAt: updatedAt,
  liked: liked,
  unliked: unliked,
  playlists: playlists,
);

void main() {
  test('1. 只有一边有的收藏：取有的一边，并计入新增', () {
    final out = mergeLibrary(
      local: _doc(liked: [_like('k|a', 10)]),
      remote: _doc(liked: [_like('k|a', 10), _like('k|b', 20)]),
      deviceId: 'A',
    );
    expect(out.merged.liked.map((e) => e.key), containsAll(['k|a', 'k|b']));
    expect(out.added, 1);
    expect(out.updated, 0);
    expect(out.removed, 0);
  });

  test('2. 两边都有：updatedAt 大者胜', () {
    final out = mergeLibrary(
      local: _doc(liked: [_like('k|a', 10)]),
      remote: _doc(liked: [_like('k|a', 50, device: 'B')]),
      deviceId: 'A',
    );
    expect(out.merged.liked.single.updatedAt, 50);
    expect(out.merged.liked.single.deviceId, 'B');
    expect(out.updated, 1);
  });

  test('3. 时间戳相同：deviceId 字典序大者胜，且两边算出的结果一致', () {
    final a = mergeLibrary(
      local: _doc(device: 'A', liked: [_like('k|a', 10, device: 'A')]),
      remote: _doc(device: 'B', liked: [_like('k|a', 10, device: 'B')]),
      deviceId: 'A',
    );
    final b = mergeLibrary(
      local: _doc(device: 'B', liked: [_like('k|a', 10, device: 'B')]),
      remote: _doc(device: 'A', liked: [_like('k|a', 10, device: 'A')]),
      deviceId: 'B',
    );
    expect(a.merged.liked.single.deviceId, 'B');
    expect(b.merged.liked.single.deviceId, 'B');
  });

  test('4. 远端删除更新：合并结果变墓碑，并计入删除', () {
    final out = mergeLibrary(
      local: _doc(liked: [_like('k|a', 10)]),
      remote: _doc(liked: [_like('k|a', 20, device: 'B', deleted: true)]),
      deviceId: 'A',
    );
    expect(out.merged.liked.single.deleted, isTrue);
    expect(out.merged.liked.single.song, isNull);
    expect(out.removed, 1);
    expect(out.added, 0);
  });

  test('5. 本地删除更新：保留墓碑，远端旧的那条不能复活', () {
    final out = mergeLibrary(
      local: _doc(liked: [_like('k|a', 30, deleted: true)]),
      remote: _doc(liked: [_like('k|a', 10, device: 'B')]),
      deviceId: 'A',
    );
    expect(out.merged.liked.single.deleted, isTrue);
    expect(out.updated, 0);
  });

  test('6. 歌单内歌曲逐条合并：一边新增、一边删除', () {
    final local = _doc(
      playlists: [
        _playlist(
          'lp1',
          100,
          songs: [_like('k|a', 10), _like('k|b', 10, deleted: true)],
        ),
      ],
    );
    final remote = _doc(
      playlists: [
        _playlist('lp1', 100, device: 'B', songs: [_like('k|a', 10), _like('k|c', 20, device: 'B')]),
      ],
    );
    final out = mergeLibrary(local: local, remote: remote, deviceId: 'A');
    final songs = out.merged.playlists.single.songs;
    final byKey = {for (final s in songs) s.key: s};
    expect(byKey.keys, containsAll(['k|a', 'k|b', 'k|c']));
    expect(byKey['k|b']!.deleted, isTrue);
    expect(byKey['k|c']!.deleted, isFalse);
    // 未删除的曲目保持赢家那边的顺序在前。
    expect(songs.first.key, 'k|a');
  });

  test('7. 歌单删除墓碑传播 + 歌单改名取更新的一份', () {
    final renamed = mergeLibrary(
      local: _doc(playlists: [_playlist('lp1', 100, name: '旧名')]),
      remote: _doc(
        playlists: [_playlist('lp1', 200, name: '新名', device: 'B')],
      ),
      deviceId: 'A',
    );
    expect(renamed.merged.playlists.single.name, '新名');

    final deleted = mergeLibrary(
      local: _doc(playlists: [_playlist('lp1', 100)]),
      remote: _doc(playlists: [_playlist('lp1', 200, device: 'B', deleted: true)]),
      deviceId: 'A',
    );
    expect(deleted.merged.playlists.single.deleted, isTrue);
    expect(deleted.removed, 1);
  });

  test('8. 取消收藏（unliked）也参与合并，取更新的那条', () {
    final out = mergeLibrary(
      local: _doc(unliked: [_unlike('k|a', 10)]),
      remote: _doc(unliked: [_unlike('k|a', 90, device: 'B'), _unlike('k|b', 5, device: 'B')]),
      deviceId: 'A',
    );
    final byKey = {for (final e in out.merged.unliked) e.key: e};
    expect(byKey['k|a']!.updatedAt, 90);
    expect(byKey.containsKey('k|b'), isTrue);
    expect(out.merged.updatedAt, 100);
  });

  // ---- A-5：歌单内单曲的增删必须进计数（缺陷修复单 v3）----

  test('9. 歌单内单曲被远端删除：removed=1，且合并结果里那首不可见', () {
    final out = mergeLibrary(
      local: _doc(
        playlists: [
          _playlist('lp1', 100, songs: [_like('k|a', 10), _like('k|b', 10)]),
        ],
      ),
      remote: _doc(
        playlists: [
          _playlist(
            'lp1',
            200,
            device: 'B',
            songs: [_like('k|a', 10), _like('k|b', 300, device: 'B', deleted: true)],
          ),
        ],
      ),
      deviceId: 'A',
    );
    final visible = {
      for (final s in out.merged.playlists.single.songs)
        if (!s.deleted) s.key,
    };
    expect(visible, {'k|a'}, reason: '被远端删掉的那首不能出现在可见曲目里');
    expect(out.removed, 1, reason: '歌单内删掉一首，必须计入删除（原来这里恒为 0）');
    expect(out.added, 0);
  });

  test('10. 歌单级本机赢、但里面一首被远端删：仍然 removed=1（防静默分支）', () {
    final out = mergeLibrary(
      local: _doc(
        playlists: [
          _playlist('lp1', 300, songs: [_like('k|a', 10), _like('k|b', 10)]),
        ],
      ),
      remote: _doc(
        playlists: [
          _playlist(
            'lp1',
            100,
            device: 'B',
            songs: [_like('k|a', 10), _like('k|b', 999, device: 'B', deleted: true)],
          ),
        ],
      ),
      deviceId: 'A',
    );
    // 歌单本身是本机的（名字/时间戳没被远端改），所以只记 skipped；
    // 但里面的 k|b 被远端删了，这次必须报出来，不能纯静默。
    expect(out.skipped, 1);
    expect(out.removed, 1, reason: '歌单级本机赢不代表里面的删除可以不算');
  });

  test('11. 歌单内远端新增一首：added=1', () {
    final out = mergeLibrary(
      local: _doc(
        playlists: [
          _playlist('lp1', 300, songs: [_like('k|a', 10)]),
        ],
      ),
      remote: _doc(
        playlists: [
          _playlist(
            'lp1',
            100,
            device: 'B',
            songs: [_like('k|a', 10), _like('k|c', 200, device: 'B')],
          ),
        ],
      ),
      deviceId: 'A',
    );
    expect(out.added, 1, reason: '歌单里多出来的那首要计入新增');
    expect(out.removed, 0);
  });

  test('12. 本机自己删的那首不能被算成远端删除（集合差口径）', () {
    final out = mergeLibrary(
      local: _doc(
        playlists: [
          _playlist(
            'lp1',
            300,
            songs: [_like('k|a', 10), _like('k|b', 400, deleted: true)],
          ),
        ],
      ),
      remote: _doc(
        playlists: [
          _playlist(
            'lp1',
            100,
            device: 'B',
            songs: [_like('k|a', 10), _like('k|b', 10, device: 'B')],
          ),
        ],
      ),
      deviceId: 'A',
    );
    expect(
      out.removed,
      0,
      reason: '墓碑是本机自己留的，按集合差算本机可见集合里本来就没有它，不该记删除',
    );
    expect(out.added, 0);
  });
}
