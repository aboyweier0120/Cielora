/// 跨设备同步的传输层抽象（任务书 §6）。
///
/// v1 **只允许一个实现**（WebDAV）。抽接口不是为了"以后好换"，而是为了让
/// 上层同步流程（读远端 → 合并 → 预览 → 应用 → 写回）不依赖 dio，
/// 这样单测可以塞一个假后端跑完整流程，不用起 HTTP 服务。
abstract class SyncBackend {
  /// 读远端同步文件。远端还没有文件时返回 [SyncSnapshot.missing]（不是错误）。
  Future<SyncSnapshot> read();

  /// 写远端同步文件。
  ///
  /// [ifMatch] 传上一次 [SyncSnapshot.etag]：服务器发现文件已被别的设备改过时
  /// 会返回 412，这里抛 [SyncConflictException]，由上层"重新读 → 再合并 → 再写一次"。
  /// 不传 [ifMatch] 表示服务器没给 ETag，只能裸覆盖（已在文档里记为降级路径）。
  ///
  /// [createOnly] 为 true 表示"本次认为远端还没有这个文件，只允许创建"：
  /// 实现必须带 `If-None-Match: *`，让服务器在文件其实已经存在（两台设备同时首同步）
  /// 时回 412，而不是静默覆盖对方刚写上去的内容。文件已存在时调用方应传 `false`。
  Future<void> write(String json, {String? ifMatch, bool createOnly = false});

  /// 测试连接：只验证"地址可访问 + 账号通过 + 远端路径可作为文件位置"，
  /// 不上传业务数据。
  Future<SyncTestResult> test();
}

/// 远端同步文件快照。[content] 为 null 表示远端还没有这个文件。
class SyncSnapshot {
  const SyncSnapshot({this.content, this.etag});

  static const SyncSnapshot missing = SyncSnapshot();

  final String? content;
  final String? etag;

  bool get exists => content != null;
}

/// 测试连接的结果，给界面用一句话说明。
class SyncTestResult {
  const SyncTestResult({required this.ok, required this.message});

  final bool ok;
  final String message;
}

/// 远端文件被别的设备改过（HTTP 412）。
class SyncConflictException implements Exception {
  const SyncConflictException();
}

/// 账号或权限问题（401 / 403），要让用户改配置而不是重试。
class SyncAuthException implements Exception {
  const SyncAuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 其它可展示给用户的失败（网络、5xx、路径不存在等）。
class SyncFailure implements Exception {
  const SyncFailure(this.message);

  final String message;

  @override
  String toString() => message;
}
