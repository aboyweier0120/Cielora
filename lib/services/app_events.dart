import 'package:flutter/foundation.dart';

import '../ui/settings_section.dart';

/// 全局 UI 事件（小部件/深链等外部入口 → 应用内导航）。
class AppEvents {
  AppEvents._();

  /// 冷启动时等 AppShell 的导航器可用后消费。空字符串打开空白搜索页。
  static final pendingSearch = ValueNotifier<String?>(null);

  static void requestSearch(String keyword) => pendingSearch.value = keyword;

  /// 请求打开播放页。AppShell 监听并在内层 Navigator 中展示 PlayerPage。
  static final ValueNotifier<int> openPlayerRequest = ValueNotifier<int>(0);

  /// 冷启动竞态：深链可能在 AppShell 挂载前到达，先记账，挂载后消费。
  static bool _pendingOpenPlayer = false;
  static bool get hasPendingOpenPlayer => _pendingOpenPlayer;

  static void requestOpenPlayer() {
    _pendingOpenPlayer = true;
    openPlayerRequest.value++;
  }

  /// AppShell 挂载时调用：有挂起请求则消费并返回 true。
  static bool consumePendingOpenPlayer() {
    final pending = _pendingOpenPlayer;
    _pendingOpenPlayer = false;
    return pending;
  }

  /// 全局快捷键请求打开设置页（如 macOS `Cmd+,`），或外壳入口请求落到某个分类。
  static final ValueNotifier<int> openSettingsRequest = ValueNotifier<int>(0);

  /// 与 [openSettingsRequest] 配套：指定打开后落在哪一栏。
  ///
  /// 品牌标 → 关于、音源徽标 → 音源，都走这条路，不再跳独立页面。
  static SettingsSection? pendingSettingsSection;

  static void requestOpenSettings({SettingsSection? section}) {
    pendingSettingsSection = section;
    openSettingsRequest.value++;
  }

  /// 取出挂起的分类并清空，避免下次打开设置串味。
  static SettingsSection? consumePendingSettingsSection() {
    final section = pendingSettingsSection;
    pendingSettingsSection = null;
    return section;
  }

  /// 全局 `Esc` 快捷键在无顶层路由可 pop 时通知 AppShell 关闭覆盖层/队列抽屉。
  static final ValueNotifier<int> escapeRequest = ValueNotifier<int>(0);

  static void requestEscape() => escapeRequest.value++;

  /// 音源配置可能变了（进设置增删插件、启用/停用）。
  ///
  /// 顶栏的音源徽标是常驻的，不像以前每次回首页都重建，
  /// 所以要靠这个计数器告诉它重新读一遍。
  static final ValueNotifier<int> sourceStatusRevision = ValueNotifier<int>(0);

  static void notifySourceStatusChanged() => sourceStatusRevision.value++;
}
