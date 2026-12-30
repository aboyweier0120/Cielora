import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 跨设备同步的配置（地址 / 账号 / 远端路径 / 设备名 / 上次结果）。
///
/// 分工（拍板口径）：
/// - 密码**只进 `flutter_secure_storage`**（Windows = 凭据管理器里的 AES 密钥 +
///   本地 AES-GCM 密文文件、macOS = Keychain、Linux = libsecret），不进
///   `shared_preferences`，不进日志，不进同步文件；
/// - 其余非敏感字段存 `shared_preferences` 的 `sync_config`，方便诊断页读取。
class SyncConfig {
  const SyncConfig({
    this.serverUrl = '',
    this.username = '',
    this.remotePath = defaultRemotePath,
    this.deviceName = '',
    this.lastSyncAt,
    this.lastResult,
  });

  static const String defaultRemotePath = 'cielora/sync.json';

  final String serverUrl;
  final String username;
  final String remotePath;

  /// 设备名，默认取主机名，显示在"这是哪台设备写上去的"。
  final String deviceName;

  /// 上次同步成功的毫秒时间戳。
  final int? lastSyncAt;

  /// 上次同步的一句结果（"新增 3 / 更新 1 / 删除 0 / 跳过 5"或失败原因）。
  final String? lastResult;

  bool get isConfigured =>
      serverUrl.trim().isNotEmpty && remotePath.trim().isNotEmpty;

  SyncConfig copyWith({
    String? serverUrl,
    String? username,
    String? remotePath,
    String? deviceName,
    int? lastSyncAt,
    String? lastResult,
  }) => SyncConfig(
    serverUrl: serverUrl ?? this.serverUrl,
    username: username ?? this.username,
    remotePath: remotePath ?? this.remotePath,
    deviceName: deviceName ?? this.deviceName,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    lastResult: lastResult ?? this.lastResult,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'serverUrl': serverUrl,
    'username': username,
    'remotePath': remotePath,
    'deviceName': deviceName,
    if (lastSyncAt != null) 'lastSyncAt': lastSyncAt,
    if (lastResult != null) 'lastResult': lastResult,
  };

  factory SyncConfig.fromJson(Map<String, dynamic> json) => SyncConfig(
    serverUrl: (json['serverUrl'] as String?)?.trim() ?? '',
    username: (json['username'] as String?)?.trim() ?? '',
    remotePath: (json['remotePath'] as String?)?.trim().isNotEmpty == true
        ? (json['remotePath'] as String).trim()
        : defaultRemotePath,
    deviceName: (json['deviceName'] as String?)?.trim() ?? '',
    lastSyncAt: (json['lastSyncAt'] as num?)?.toInt(),
    lastResult: json['lastResult'] as String?,
  );
}

/// 配置读写。故意做成可注入 [FlutterSecureStorage]，方便测试替身。
class SyncSettingsStore {
  SyncSettingsStore({FlutterSecureStorage? secureStorage})
    : _secure = secureStorage ?? const FlutterSecureStorage();

  /// 全局唯一实例：设置页保存、我的页同步按钮、诊断页读上次结果都走这一个，
  /// 避免两处各建一个 store 导致"刚存完地址，按钮那边还是空的"。
  static final SyncSettingsStore instance = SyncSettingsStore();

  static const String prefsKey = 'sync_config';
  static const String passwordKey = 'cielora.sync.password';

  final FlutterSecureStorage _secure;
  final ValueNotifier<SyncConfig> config = ValueNotifier<SyncConfig>(
    const SyncConfig(),
  );

  bool _loaded = false;

  bool get isLoaded => _loaded;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          config.value = SyncConfig.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      } catch (_) {
        // 配置损坏按"未配置"处理，不阻塞设置页。
      }
    }
    _loaded = true;
  }

  /// 保存非敏感字段。密码单独用 [savePassword]，避免顺手写进 prefs。
  Future<void> save(SyncConfig next) async {
    config.value = next;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    final ok = await prefs.setString(prefsKey, jsonEncode(next.toJson()));
    if (!ok) throw StateError('无法保存同步配置');
  }

  Future<void> savePassword(String password) async {
    if (password.isEmpty) {
      await _secure.delete(key: passwordKey);
      return;
    }
    await _secure.write(key: passwordKey, value: password);
  }

  /// 只在"测试连接/立即同步"时读一次，不要放进配置对象里到处传。
  Future<String> readPassword() async {
    try {
      return await _secure.read(key: passwordKey) ?? '';
    } catch (_) {
      // 某些平台没有安全存储（例如精简 Linux 无 libsecret），
      // 这时返回空密码并按"需要认证的服务器会报 401"处理，不要崩。
      return '';
    }
  }

  /// 仅供测试：清掉内存里的配置与"已加载"标记（prefs 由测试自己重置）。
  @visibleForTesting
  void debugResetForTest() {
    config.value = const SyncConfig();
    _loaded = false;
  }
}
