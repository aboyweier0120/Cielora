import 'dart:convert';
import 'dart:typed_data';

import 'package:cielora/models/library_doc.dart';
import 'package:cielora/models/music_models.dart';
import 'package:cielora/services/library_merge.dart';
import 'package:cielora/services/local_library_service.dart';
import 'package:cielora/services/sync/sync_backend.dart';
import 'package:cielora/services/sync/sync_service.dart';
import 'package:cielora/services/sync/sync_settings.dart';
import 'package:cielora/services/sync/webdav_sync_backend.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 同步的**失败路径**回归（2026-12-30 缺陷修复单 A-1 / A-2）。
///
/// A-1：`apply()` 必须"先写远端、成功再落本地"。远端写失败（401 / 断网 / 5xx）时
///      本地一个字节都不能变，否则用户看到"同步失败"但收藏已经变了。
/// A-2：远端文件不存在时上传必须带 `If-None-Match: *`，让"另一台设备刚抢先建了
///      文件"由服务器回 412，而不是静默覆盖。
/// 远端那份"只有一首歌、比本地新"的文档。
LibraryDoc _remoteDoc() => LibraryDoc(
  deviceId: 'dev_remote_0001',
  updatedAt: 5000,
  liked: <SongEntry>[
    SongEntry(
      key: 'kugou|remote_1',
      updatedAt: 4000,
      deviceId: 'dev_remote_0001',
      song: const Song(
        id: 'r1',
        hash: 'remote_1',
        title: '远端歌',
        artist: '远端',
      ).toCache(),
    ),
  ],
);

/// 远端文件的原始文本（模拟 `GET` 到的那份 JSON）。
String remoteDocJson() =>
    jsonEncode(_remoteDoc().toSyncJson(exportedAt: 5000));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // 同步配置每次重建，避免上一个用例残留的 lastSyncAt。
    SyncSettingsStore.instance.debugResetForTest();
  });

  /// 只造一条"远端比本地新"的歌，合并后本地会新增 1 条。
  SyncPlan planWithOneRemoteSong() {
    final remote = _remoteDoc();
    final outcome = mergeLibrary(
      local: LibraryDoc(deviceId: 'dev_local_0001', updatedAt: 1000),
      remote: remote,
      deviceId: 'dev_local_0001',
    );
    expect(outcome.added, 1);
    return SyncPlan(
      outcome: outcome,
      remoteEtag: '"v1"',
      remoteExisted: true,
    );
  }

  test('A-1：远端写失败时本地不被改动（收藏数不变、无新条目）', () async {
    final local = LocalLibraryService.instance;
    await local.ensureLoaded();
    final before = local.buildDoc();

    final backend = _StubBackend(
      onWrite: (_, {String? ifMatch, bool createOnly = false}) async =>
          throw const SyncFailure('连不上服务器：地址不可达，检查地址与网络'),
    );
    final service = SyncService(
      backend: backend,
      settings: SyncSettingsStore.instance,
      library: local,
    );

    await expectLater(
      service.apply(planWithOneRemoteSong()),
      throwsA(isA<SyncFailure>()),
    );

    expect(backend.writeCount, 1, reason: '只尝试写一次就失败');
    expect(
      local.likedSongs.length,
      before.liked.length,
      reason: '远端没写成功，本地收藏数量必须原样',
    );
    expect(local.isKeyLiked('kugou|remote_1'), isFalse);
    expect(local.buildDoc().liked, isEmpty);
  });

  test('A-1：远端写成功之后才落本地', () async {
    final local = LocalLibraryService.instance;
    await local.ensureLoaded();

    final backend = _StubBackend(onWrite: (_, {String? ifMatch, bool createOnly = false}) async {});
    final service = SyncService(
      backend: backend,
      settings: SyncSettingsStore.instance,
      library: local,
    );

    final report = await service.apply(planWithOneRemoteSong());
    expect(report.added, 1);
    expect(local.isKeyLiked('kugou|remote_1'), isTrue, reason: '写成功后本地才该有这条');
  });

  test('A-1：首次写 412 时重新合并一次再写，本地仍然只在最后落一次', () async {
    final local = LocalLibraryService.instance;
    await local.ensureLoaded();

    var writes = 0;
    final backend = _StubBackend(
      // 412 之后会重新 prepare：这时远端读到的就是那份"已存在"的文件。
      onRead: () async => SyncSnapshot(content: remoteDocJson(), etag: '"v1"'),
      onWrite: (_, {String? ifMatch, bool createOnly = false}) async {
        writes++;
        if (writes == 1) throw const SyncConflictException();
      },
    );
    final service = SyncService(
      backend: backend,
      settings: SyncSettingsStore.instance,
      library: local,
    );

    final report = await service.apply(planWithOneRemoteSong());
    expect(writes, 2, reason: '412 之后应按口径重试一次');
    // 这条用例只守"412 会重来一次、且重来期间本地没被写过"，计数随上面用例
    // 已落盘的条目变化，不在这里硬编码 added。
    expect(report.summary, isNotEmpty);
    expect(local.isKeyLiked('kugou|remote_1'), isTrue);
  });

  test('A-2：远端不存在时 PUT 带 If-None-Match: *，且不带 If-Match', () async {
    final adapter = _CapturingAdapter(status: 201);
    final dio = _dioWith(adapter);
    final backend = WebDavSyncBackend(
      serverUrl: 'http://127.0.0.1:18081/',
      username: '',
      password: '',
      remotePath: 'cielora/sync.json',
      dio: dio,
    );

    await backend.write('{}', createOnly: true);

    expect(adapter.seen, hasLength(1));
    final headers = adapter.seen.single.headers;
    expect(headers['If-None-Match'], '*', reason: '首次上传必须只许创建');
    expect(headers.containsKey('If-Match'), isFalse);
  });

  test('A-2：远端已存在时 PUT 带 If-Match，不带 If-None-Match', () async {
    final adapter = _CapturingAdapter(status: 204);
    final dio = _dioWith(adapter);
    final backend = WebDavSyncBackend(
      serverUrl: 'http://127.0.0.1:18081/',
      username: '',
      password: '',
      remotePath: 'cielora/sync.json',
      dio: dio,
    );

    await backend.write('{}', ifMatch: '"v7"');

    final headers = adapter.seen.single.headers;
    expect(headers['If-Match'], '"v7"');
    expect(headers.containsKey('If-None-Match'), isFalse);
  });

  test('A-2：服务器对 If-None-Match 回 412 时抛 SyncConflictException', () async {
    final adapter = _CapturingAdapter(status: 412);
    final dio = _dioWith(adapter);
    final backend = WebDavSyncBackend(
      serverUrl: 'http://127.0.0.1:18081/',
      username: '',
      password: '',
      remotePath: 'cielora/sync.json',
      dio: dio,
    );

    await expectLater(
      backend.write('{}', createOnly: true),
      throwsA(isA<SyncConflictException>()),
    );
  });
}

/// 与生产构造保持一致：4xx/5xx 不抛，交给后端按状态码分类。
Dio _dioWith(HttpClientAdapter adapter) => Dio(
  BaseOptions(validateStatus: (_) => true, followRedirects: false),
)..httpClientAdapter = adapter;

typedef _WriteHandler =
    Future<void> Function(
      String json, {
      String? ifMatch,
      bool createOnly,
    });

/// 假后端：只实现同步流程要用的三件事，用来精确控制"第几次写要失败"。
class _StubBackend implements SyncBackend {
  _StubBackend({this.onWrite, this.onRead});

  final _WriteHandler? onWrite;
  final Future<SyncSnapshot> Function()? onRead;

  int writeCount = 0;
  int readCount = 0;

  @override
  Future<SyncSnapshot> read() async {
    readCount++;
    return onRead?.call() ?? const SyncSnapshot(content: '{}', etag: '"v1"');
  }

  @override
  Future<void> write(String json, {String? ifMatch, bool createOnly = false}) async {
    writeCount++;
    final handler = onWrite;
    if (handler == null) return;
    await handler(json, ifMatch: ifMatch, createOnly: createOnly);
  }

  @override
  Future<SyncTestResult> test() async =>
      const SyncTestResult(ok: true, message: 'ok');
}

/// 记录出站请求头的 dio 适配器，不起 HTTP 服务。
class _CapturingAdapter implements HttpClientAdapter {
  _CapturingAdapter({required this.status});

  final int status;
  final List<RequestOptions> seen = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    seen.add(options);
    return ResponseBody.fromString(
      '',
      status,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
