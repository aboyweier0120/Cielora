@Skip(
  '需要真机平台通道（SuperLyric 歌词通道等）或真实网络，纯 Dart 测试环境拿不到。'
  '解除条件：给对应平台通道补 fake 实现，或把这条移到集成测试/真机验证清单。',
)
library;
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:cielora/controllers/auth_controller.dart';
import 'package:cielora/controllers/download_controller.dart';
import 'package:cielora/controllers/player_controller.dart';
import 'package:cielora/core/api_client.dart';
import 'package:cielora/models/library_doc.dart';
import 'package:cielora/models/music_models.dart';
import 'package:cielora/services/cache_service.dart';
import 'package:cielora/services/download_service.dart';
import 'package:cielora/services/local_library_service.dart';
import 'package:cielora/services/music_api.dart';
import 'package:cielora/services/music_audio_handler.dart';
import 'package:cielora/ui/pages/playlists_hub_page.dart';
import 'package:cielora/ui/widgets/toast.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/no_disk_store.dart';
import 'support/silent_audio_player.dart';

/// 2026-12-30：本文件原来测的是已删除的死页面 `lib/ui/pages/library_page.dart`
/// （1708 行，`lib/` 内零引用，内含云端建歌单 / 云端导入两条必抛错死链）。
/// 页面删掉后这两条用例改测真正在用的 `PlaylistsHubPage` 与
/// `LocalLibraryService`，覆盖点保留：多选/删除相关的数据行为、封面取真实数据。
void main() {
  // 下载引擎用例：总开关在合规口径下默认关闭，这里显式放开。
  DownloadController.debugAssumeDownloadsEnabled = true;
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('AuthController.deleteOrUncollectPlaylist 拦截删除「我喜欢」且不发请求', () async {
    final calls = <String>[];
    final client = ApiClient(
      client: MockClient((req) async {
        calls.add(req.url.path);
        return http.Response(jsonEncode({'status': 1}), 200);
      }),
    );
    addTearDown(client.close);
    final auth = AuthController(
      MusicApi(client),
      CacheService(store: NoDiskStore()),
    );
    addTearDown(auth.dispose);

    const liked = PlaylistSummary(
      id: 'gcid_liked',
      title: '我喜欢',
      isDefault: 2,
      type: 0,
      listId: '2',
      sourceGlobalId: 'gcid_liked',
    );
    auth.playlists = const [liked];

    await expectLater(
      auth.deleteOrUncollectPlaylist(liked),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          contains('我喜欢'),
        ),
      ),
    );
    expect(calls, isEmpty);
  });

  test('LocalLibraryService：收藏/取消收藏写 v2 结构，取消收藏留 undliked 记录', () async {
    final service = LocalLibraryService.instance;
    await service.ensureLoaded();
    expect(service.deviceId, isNotEmpty);

    const song = Song(
      id: '1',
      hash: 'HASH_A',
      title: '歌A',
      artist: '歌手',
      coverUrl: 'https://cover.invalid/a.jpg',
    );

    expect(await service.toggle(song), isTrue);
    expect(service.isLiked(song), isTrue);
    expect(service.likedSongs.single.title, '歌A');

    final prefs = await SharedPreferences.getInstance();
    final doc = LibraryDoc.tryDecode(prefs.getString(LocalLibraryService.keyV2));
    expect(doc, isNotNull);
    expect(doc!.schemaVersion, kLibrarySchemaVersion);
    expect(doc.deviceId, service.deviceId);
    expect(doc.liked.single.key, LocalLibraryService.keyOf(song));
    expect(doc.liked.single.deleted, isFalse);
    expect(doc.liked.single.song?['title'], '歌A');

    // 取消收藏：liked 里不再有这条，unliked 里留一条带时间戳的记录。
    expect(await service.toggle(song), isFalse);
    expect(service.isLiked(song), isFalse);
    expect(service.isLocallyUnliked(song), isTrue);

    final after = LibraryDoc.tryDecode(
      prefs.getString(LocalLibraryService.keyV2),
    )!;
    expect(after.liked, isEmpty);
    expect(after.unliked.single.key, LocalLibraryService.keyOf(song));
    expect(after.unliked.single.updatedAt, greaterThan(0));
  });

  test('LocalLibraryService：删歌单/移歌留墓碑，界面列表不再显示', () async {
    final service = LocalLibraryService.instance;
    await service.ensureLoaded();

    const a = Song(id: 'a', hash: 'HASH_A', title: '歌A', artist: '歌手');
    const b = Song(id: 'b', hash: 'HASH_B', title: '歌B', artist: '歌手');

    final playlist = await service.createPlaylist('测试歌单', songs: [a, b]);
    expect(service.playlistById(playlist.id)?.songCount, 2);

    await service.removeSongFromPlaylist(playlist.id, a);
    expect(service.playlistById(playlist.id)?.songCount, 1);

    final prefs = await SharedPreferences.getInstance();
    final doc = LibraryDoc.tryDecode(
      prefs.getString(LocalLibraryService.keyV2),
    )!;
    final record = doc.playlists.single;
    expect(record.deleted, isFalse);
    expect(record.songs.where((e) => e.deleted).single.key, 'kugou|hash_a');

    await service.deletePlaylist(playlist.id);
    expect(service.playlists, isEmpty);
    expect(service.playlistById(playlist.id), isNull);

    final after = LibraryDoc.tryDecode(
      prefs.getString(LocalLibraryService.keyV2),
    )!;
    // 墓碑保留在文档里（同步要靠它把删除传播到别的设备），只是不进界面。
    expect(after.playlists.single.deleted, isTrue);
    expect(after.playlists.single.id, playlist.id);
  });

  test('LocalLibraryService：旧三个裸 key 自动迁移到 v2，旧 key 保留不删', () async {
    const legacyLiked = [
      {
        'id': '1',
        'hash': 'OLD_A',
        'title': '旧收藏A',
        'artist': '歌手',
        'source': 'kugou',
      },
    ];
    const legacyPlaylists = [
      {
        'id': 'lp_old',
        'name': '旧歌单',
        'createdAtMs': 1000,
        'songs': [
          {
            'id': '2',
            'hash': 'OLD_B',
            'title': '旧歌单曲',
            'artist': '歌手',
            'source': 'kugou',
          },
        ],
      },
    ];
    SharedPreferences.setMockInitialValues({
      'local_liked_songs': jsonEncode(legacyLiked),
      'local_unliked_keys': jsonEncode(<String>['kugou|old_c']),
      'local_playlists': jsonEncode(legacyPlaylists),
    });

    final service = LocalLibraryService.instance;
    await service.ensureLoaded();

    expect(service.likedSongs.single.title, '旧收藏A');
    expect(service.unlikedKeys, contains('kugou|old_c'));
    expect(service.playlists.single.name, '旧歌单');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(LocalLibraryService.keyV2), isNotNull);
    // 旧 key 是"只读迁移、保留不删"的口径，别顺手清掉。
    expect(prefs.getString('local_liked_songs'), isNotNull);
    expect(prefs.getString('local_playlists'), isNotNull);
  });

  testWidgets('PlaylistsHubPage「歌单」页展示本地歌单（不再有云端建歌单入口）', (
    tester,
  ) async {
    final client = ApiClient(
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    addTearDown(client.close);
    final api = MusicApi(client);
    final auth = AuthController(api, CacheService(store: NoDiskStore()));
    addTearDown(auth.dispose);
    final handler = MusicAudioHandler(player: SilentAudioPlayer());
    final player = PlayerController(api, handler);
    addTearDown(player.dispose);
    final downloadService = DownloadService();
    addTearDown(downloadService.dispose);
    final downloads = DownloadController(downloadService, api);
    addTearDown(downloads.dispose);

    final service = LocalLibraryService.instance;
    await service.ensureLoaded();
    await service.createPlaylist('我的本地歌单');

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: Toast.navigatorKey,
        home: Scaffold(
          body: PlaylistsHubPage(
            api: api,
            auth: auth,
            player: player,
            downloads: const SizedBox.shrink(),
            local: const SizedBox.shrink(),
            initialTab: 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('我的本地歌单'), findsOneWidget);
  });
}
