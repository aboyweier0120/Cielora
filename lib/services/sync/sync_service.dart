import 'dart:convert';

import '../../models/library_doc.dart';
import '../library_merge.dart';
import '../local_library_service.dart';
import 'sync_backend.dart';
import 'sync_settings.dart';

/// 跨设备同步的执行流程（任务书 §7 批 4 的核心）。
///
/// 两步走，**不许合成一步**：
///   1. [prepare]：读远端 → 合并 → 出"待应用"的计划（含新增/更新/删除/跳过计数）；
///   2. [apply]：用户确认过预览之后，先把合并结果**写回远端**，写成功才落本地。
///
/// 为什么必须拆：合并结果里可能带"删除"（别的设备删了歌/删了歌单），
/// 不预览就落地等于让远程数据直接删本地数据，用户会认为"我的收藏丢了"。
class SyncService {
  SyncService({
    required this.backend,
    required this.settings,
    LocalLibraryService? library,
  }) : library = library ?? LocalLibraryService.instance;

  final SyncBackend backend;
  final SyncSettingsStore settings;
  final LocalLibraryService library;

  /// 读远端 + 合并，产出计划。远端没有文件时按"空文档"合并（等于全量上传本地）。
  Future<SyncPlan> prepare() async {
    await library.ensureLoaded();
    await settings.ensureLoaded();
    final local = library.buildDoc();
    final snapshot = await backend.read();
    final remote = _decodeRemote(snapshot);
    final outcome = mergeLibrary(
      local: local,
      remote: remote,
      deviceId: local.deviceId,
    );
    return SyncPlan(
      outcome: outcome,
      remoteEtag: snapshot.etag,
      remoteExisted: snapshot.exists,
    );
  }

  /// 应用计划：**先写远端，写成功了才落本地**（顺序不许反过来）。
  ///
  /// 为什么：远端可能因为 401 / 断网 / 5xx 写失败。如果先改本地，用户看到的是
  /// "同步失败"，但收藏其实已经变了，下次同步又会把这些当成本地新增全推上去——
  /// 数据看起来对、其实错。现在远端没写成功时本地一个字节都没动，
  /// 所以**不需要回滚**（没有"改了再退回去"这一步）。
  ///
  /// 412（别的设备在这中间同步过）→ 重新 prepare 一次再写；这次重来同样发生在
  /// 落本地之前，本地仍是干净的。第二次仍冲突就如实抛 [SyncConflictException]。
  Future<SyncReport> apply(SyncPlan plan) async {
    var current = plan;
    for (var attempt = 0; attempt < 2; attempt++) {
      final payload = current.outcome.merged.toSyncJson(
        exportedAt: DateTime.now().millisecondsSinceEpoch,
      );
      try {
        await backend.write(
          _encode(payload),
          ifMatch: current.remoteEtag,
          createOnly: !current.remoteExisted,
        );
      } on SyncConflictException {
        if (attempt == 1) rethrow;
        // 远端被别的设备改过：重新读一次、再合并一次。
        final retry = await prepare();
        // 重算出来的计划可能带"删除"（另一台设备刚删了歌/删了歌单）。用户确认过的
        // 是**第一份**计划（`removed == 0` 时才根本不会弹确认），这份带删除的新计划
        // 没人看过 → 不许落本地，抛冲突让界面提示"另一台设备刚同步过，请再点一次"；
        // 用户再点时 `prepare()` 会走 `hasDeletions` 的确认分支，删除必须在眼前确认过。
        if (retry.outcome.removed > 0) throw const SyncConflictException();
        current = retry;
        continue;
      }
      // 远端已经拿稳，这时才允许动本地。
      await library.applyMerged(current.outcome.merged);
      final report = SyncReport(
        added: current.outcome.added,
        updated: current.outcome.updated,
        removed: current.outcome.removed,
        skipped: current.outcome.skipped,
      );
      await settings.save(
        settings.config.value.copyWith(
          lastSyncAt: DateTime.now().millisecondsSinceEpoch,
          lastResult: report.summary,
        ),
      );
      return report;
    }
    throw const SyncConflictException();
  }

  LibraryDoc _decodeRemote(SyncSnapshot snapshot) {
    if (!snapshot.exists) {
      return LibraryDoc(deviceId: '', updatedAt: 0);
    }
    final doc = LibraryDoc.tryDecode(snapshot.content);
    if (doc == null) {
      throw const SyncFailure(
        '远端文件不是 Cielora 的同步文件，或内容已损坏；为了不覆盖它，本次同步已停止',
      );
    }
    return doc;
  }

  String _encode(Map<String, dynamic> payload) {
    // 统一由 LibraryDoc 负责序列化，避免"本地一份、同步一份"两套字段。
    return jsonEncode(payload);
  }
}

/// 待应用的计划（预览用）。
class SyncPlan {
  const SyncPlan({
    required this.outcome,
    required this.remoteEtag,
    required this.remoteExisted,
  });

  final LibraryMergeOutcome outcome;
  final String? remoteEtag;
  final bool remoteExisted;

  int get added => outcome.added;
  int get updated => outcome.updated;
  int get removed => outcome.removed;
  int get skipped => outcome.skipped;

  /// 有删除才需要用户在预览里点一次确认。
  bool get hasDeletions => removed > 0;

  String get summary => '新增 $added · 更新 $updated · 删除 $removed · 跳过 $skipped';
}

/// 同步结果。
class SyncReport {
  const SyncReport({
    required this.added,
    required this.updated,
    required this.removed,
    required this.skipped,
  });

  final int added;
  final int updated;
  final int removed;
  final int skipped;

  String get summary => '新增 $added · 更新 $updated · 删除 $removed · 跳过 $skipped';

  bool get changedAnything => added + updated + removed > 0;
}
