import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/sync/sync_backend.dart';
import '../../services/sync/sync_settings.dart';
import '../../services/sync/webdav_sync_backend.dart';
import '../design_tokens.dart';
import 'settings_tiles.dart';
import 'toast.dart';

/// 设置 → 同步（第 9 分类）。
///
/// 为什么放在设置里而不是我的页：地址/账号/密码属于"一次性配置"，
/// 我的页那个按钮只负责"现在就同步一次"，两者不重复。
///
/// 密码行只做 `obscureText` 显示，**不回填原文**（secure storage 里读出来的
/// 值只在"测试连接/立即同步"时用一次），界面上留一行"已保存（不显示）"。
class SyncSettingsBlock extends StatefulWidget {
  const SyncSettingsBlock({super.key});

  @override
  State<SyncSettingsBlock> createState() => _SyncSettingsBlockState();
}

class _SyncSettingsBlockState extends State<SyncSettingsBlock> {
  final _store = SyncSettingsStore.instance;
  final _urlController = TextEditingController();
  final _userController = TextEditingController();
  final _pathController = TextEditingController();
  final _deviceController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _saving = false;
  bool _testing = false;
  bool _hasSavedPassword = false;
  String? _testMessage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await _store.ensureLoaded();
    final config = _store.config.value;
    if (!mounted) return;
    setState(() {
      _urlController.text = config.serverUrl;
      _userController.text = config.username;
      _pathController.text = config.remotePath;
      _deviceController.text = config.deviceName.isEmpty
          ? _defaultDeviceName()
          : config.deviceName;
    });
    _hasSavedPassword = (await _store.readPassword()).isNotEmpty;
    if (mounted) setState(() {});
  }

  static String _defaultDeviceName() {
    if (kIsWeb) return 'device';
    try {
      final host = Platform.localHostname;
      return host.isEmpty ? 'device' : host;
    } catch (_) {
      return 'device';
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    _userController.dispose();
    _pathController.dispose();
    _deviceController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final next = SyncConfig(
        serverUrl: _urlController.text.trim(),
        username: _userController.text.trim(),
        remotePath: _pathController.text.trim().isEmpty
            ? SyncConfig.defaultRemotePath
            : _pathController.text.trim(),
        deviceName: _deviceController.text.trim(),
        lastSyncAt: _store.config.value.lastSyncAt,
        lastResult: _store.config.value.lastResult,
      );
      await _store.save(next);
      final password = _passwordController.text;
      if (password.isNotEmpty) {
        await _store.savePassword(password);
        _passwordController.clear();
        _hasSavedPassword = true;
      }
      if (!mounted) return;
      Toast.success('同步配置已保存');
      setState(() {});
    } catch (error) {
      if (mounted) Toast.error('保存失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _testMessage = null;
    });
    try {
      final config = _store.config.value;
      final password = _passwordController.text.isNotEmpty
          ? _passwordController.text
          : await _store.readPassword();
      final backend = WebDavSyncBackend(
        serverUrl: _urlController.text.trim().isEmpty
            ? config.serverUrl
            : _urlController.text.trim(),
        username: _userController.text.trim(),
        password: password,
        remotePath: _pathController.text.trim().isEmpty
            ? config.remotePath
            : _pathController.text.trim(),
      );
      final result = await backend.test();
      if (!mounted) return;
      setState(() => _testMessage = result.message);
      result.ok ? Toast.success('连接正常') : Toast.error('连接失败');
    } on SyncAuthException catch (error) {
      if (mounted) setState(() => _testMessage = error.message);
    } on SyncFailure catch (error) {
      if (mounted) setState(() => _testMessage = error.message);
    } catch (error) {
      if (mounted) setState(() => _testMessage = '连接失败：$error');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        SettingsCard(
          children: [
            _field(
              context,
              label: '服务器地址',
              hint: 'https://dav.example.com/remote.php/dav/files/用户名/',
              controller: _urlController,
            ),
            _field(
              context,
              label: '用户名',
              hint: 'WebDAV 账号',
              controller: _userController,
            ),
            _field(
              context,
              label: '密码',
              hint: _hasSavedPassword ? '已保存（不回显，留空则不修改）' : '只存本机加密存储',
              controller: _passwordController,
              obscure: true,
            ),
            _field(
              context,
              label: '远端路径',
              hint: SyncConfig.defaultRemotePath,
              controller: _pathController,
            ),
            _field(
              context,
              label: '设备名',
              hint: '用来区分是哪台设备改的',
              controller: _deviceController,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
              child: Row(
                children: [
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                    ),
                    child: Text(_saving ? '保存中…' : '保存配置'),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: _testing ? null : _test,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                    ),
                    child: Text(_testing ? '测试中…' : '测试连接'),
                  ),
                ],
              ),
            ),
            if (_testMessage != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _testMessage!,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        SettingsCard(
          children: [
            ValueListenableBuilder<SyncConfig>(
              valueListenable: _store.config,
              builder: (context, config, _) {
                return SettingsTile(
                  icon: Icons.history_rounded,
                  title: '上次同步',
                  subtitle: config.lastSyncAt == null
                      ? '还没同步过'
                      : '${_formatTime(config.lastSyncAt!)}'
                            '${config.lastResult == null ? '' : ' · ${config.lastResult}'}',
                );
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '同步只搬「收藏 / 取消收藏 / 本地歌单」这三样，密码只存本机加密存储，'
                    '同步文件与日志里都不会出现密码或带凭据的地址。删除会写墓碑并保留 90 天。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _field(
    BuildContext context, {
    required String label,
    required String hint,
    required TextEditingController controller,
    bool obscure = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          Expanded(
            child: TextField(
              controller: controller,
              obscureText: obscure,
              style: const TextStyle(fontSize: 12.5),
              decoration: InputDecoration(
                isDense: true,
                hintText: hint,
                hintStyle: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.6),
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 时间显示口径：`MM-dd HH:mm`（走 intl，不手拼）。
  static String _formatTime(int millis) => DateFormat('MM-dd HH:mm').format(
    DateTime.fromMillisecondsSinceEpoch(millis),
  );
}
