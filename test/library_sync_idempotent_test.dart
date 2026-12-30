import 'package:cielora/models/library_doc.dart';
import 'package:cielora/models/music_models.dart';
import 'package:cielora/services/library_merge.dart';
import 'package:cielora/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 跨设备同步的**收敛性**回归（2026-12-30 实机发现）。
///
/// 现象：连续点两次「同步到我的设备」，第二次报告仍是「更新 1」。
/// 根因：合并结果里胜出的条目保留了它自己的 `deviceId`（这是合并规则要的），
/// 但本地落盘时 `buildDoc()` 把每条一律写成本机 deviceId，于是远端那份永远是
/// 旧设备号、本地这份永远是新设备号，`updatedAt` 相同、比较落到 deviceId，
/// 远端每次都"胜出" → 每轮同步都多一次假更新，永远收敛不了。
///
/// 结论：条目来源 deviceId 必须随本地库一起落盘，并且 `applyMerged` 之后
/// `buildDoc()` 要原样吐回来（本文件守的就是这一条）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('applyMerged 后 buildDoc 保留条目原 deviceId，再合并一次不产生更新', () async {
    final local = LocalLibraryService.instance;
    await local.ensureLoaded();

    final remote = LibraryDoc(
      deviceId: 'dev_remote_0001',
      updatedAt: 1000,
      liked: <SongEntry>[
        SongEntry(
          key: 'kugou|111',
          updatedAt: 900,
          deviceId: 'dev_remote_0001',
          song: const Song(
            id: 'x',
            hash: '111',
            title: '远端歌',
            artist: '远端',
          ).toCache(),
        ),
      ],
    );

    final first = mergeLibrary(
      local: local.buildDoc(),
      remote: remote,
      deviceId: local.deviceId,
    );
    expect(first.added, 1, reason: '本地没有这条，第一次应算新增');
    await local.applyMerged(first.merged);

    final rebuilt = local.buildDoc();
    final entry = rebuilt.liked.firstWhere((item) => item.key == 'kugou|111');
    expect(
      entry.deviceId,
      'dev_remote_0001',
      reason: '胜出条目要保留自己的 deviceId，否则另一台设备每轮都把它算成“更新”',
    );

    final second = mergeLibrary(
      local: rebuilt,
      remote: remote,
      deviceId: local.deviceId,
    );
    expect(second.added, 0);
    expect(second.updated, 0, reason: '同一份远端内容再合并一次不应产生假更新');
  });

  test('本地新收藏写的是本机 deviceId', () async {
    final local = LocalLibraryService.instance;
    await local.ensureLoaded();

    await local.toggle(
      const Song(id: 'y', hash: '222', title: '本机歌', artist: '本机'),
    );
    final doc = local.buildDoc();
    final entry = doc.liked.firstWhere((item) => item.key == 'kugou|222');
    expect(entry.deviceId, local.deviceId);
    expect(entry.deleted, isFalse);
  });
}
