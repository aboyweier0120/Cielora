import 'package:flutter/material.dart';

import '../../services/app_events.dart';
import '../../services/sync/sync_backend.dart';
import '../../services/sync/sync_service.dart';
import '../../services/sync/sync_settings.dart';
import '../../services/sync/webdav_sync_backend.dart';
import '../../ui/settings_section.dart';
import 'choice_dialog.dart';
import 'toast.dart';

/// 按当前配置造一个 WebDAV 后端（v1 只有这一个实现）。
///
/// 密码只在这里从 secure storage 读出来立刻用完，不放进配置对象、
/// 不写日志、不进同步文件。
Future<SyncBackend?> buildSyncBackend() async {
  final store = SyncSettingsStore.instance;
  await store.ensureLoaded();
  final config = store.config.value;
  if (!config.isConfigured) return null;
  final password = await store.readPassword();
  return WebDavSyncBackend(
    serverUrl: config.serverUrl,
    username: config.username,
    password: password,
    remotePath: config.remotePath,
  );
}

/// 「同步到我的设备」：设置页的「立即同步」与我的页按钮共用这一条流程。
///
/// 顺序固定：配置检查 → 读远端 + 合并 → （有删除才）预览确认 → 应用并写回 → 报告。
Future<void> runSyncFlow(BuildContext context) async {
  final store = SyncSettingsStore.instance;
  await store.ensureLoaded();
  if (!store.config.value.isConfigured) {
    Toast.info('还没配置同步：先填服务器地址与远端路径');
    AppEvents.requestOpenSettings(section: SettingsSection.sync);
    return;
  }
  final backend = await buildSyncBackend();
  if (backend == null) {
    Toast.info('同步配置不完整，请先在设置「同步」里补全');
    return;
  }
  final service = SyncService(backend: backend, settings: store);

  SyncPlan plan;
  try {
    plan = await service.prepare();
  } on SyncAuthException catch (error) {
    Toast.error('账号或密码不对：${error.message}');
    return;
  } on SyncFailure catch (error) {
    Toast.error(error.message);
    return;
  } catch (error) {
    Toast.error('读取远端失败：$error');
    return;
  }

  // 没有删除就不用打断用户；有删除必须先让用户看清"要删几项"再落地。
  if (plan.hasDeletions) {
    final confirmed = await showChoiceDialog<bool>(
      context: context,
      title: '这次同步会删除本机 ${plan.removed} 项',
      description:
          '删除来自另一台设备的操作（保留 90 天可追溯）。'
          '下面的计数是合并结果：${plan.summary}。'
          '点「应用这次同步」后才会写进本机与远端。',
      options: const [
        ChoiceOption(value: true, label: '应用这次同步'),
        ChoiceOption(value: false, label: '先不应用，只看计数'),
      ],
      current: null,
    );
    if (confirmed != true) {
      Toast.info('已取消，本次没有改动任何数据');
      return;
    }
  }

  try {
    final report = await service.apply(plan);
    Toast.success('同步完成：${report.summary}');
  } on SyncConflictException {
    Toast.error('另一台设备刚同步过，请再点一次同步');
  } on SyncAuthException catch (error) {
    Toast.error('账号或密码不对：${error.message}');
  } on SyncFailure catch (error) {
    Toast.error(error.message);
  } catch (error) {
    Toast.error('同步失败：$error');
  }
}
