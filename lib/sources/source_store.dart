import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'plugin_manifest.dart';

/// 已安装插件的持久化仓库。
///
/// 第一版用 shared_preferences 存 JSON，够用且四端一致；
/// 插件数量上来后再迁到 SQLite（底座已有 sqflite）。
class SourceStore {
  SourceStore(this._prefs);

  static const String _key = 'sources.plugins.v1';

  final SharedPreferences _prefs;

  static Future<SourceStore> open() async {
    final prefs = await SharedPreferences.getInstance();
    return SourceStore(prefs);
  }

  /// 读取已安装插件，顺序即优先级（前面的优先）。
  List<InstalledPlugin> load() {
    final raw = _prefs.getString(_key);
    if (raw == null || raw.isEmpty) return <InstalledPlugin>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <InstalledPlugin>[];
      final result = <InstalledPlugin>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        try {
          result.add(InstalledPlugin.fromJson(Map<String, dynamic>.from(item)));
        } catch (_) {
          // 单条记录损坏不影响其它插件
          continue;
        }
      }
      return result;
    } catch (_) {
      return <InstalledPlugin>[];
    }
  }

  Future<void> save(List<InstalledPlugin> plugins) async {
    final payload = plugins.map((p) => p.toJson()).toList(growable: false);
    await _prefs.setString(_key, jsonEncode(payload));
  }

  /// 从 JSON 文本导入插件。同 id 视为升级覆盖，保留原有启用状态。
  Future<InstalledPlugin> importFromText(String text, {bool? enabled}) async {
    return importManifest(PluginManifest.parse(text), enabled: enabled);
  }

  /// 直接导入一份已构造好的清单（例如从 `.js` 脚本现场生成的 MusicFree 插件）。
  ///
  /// [enabled] 只在**首次**导入时生效；覆盖已有插件时仍保留用户原来的开关状态。
  Future<InstalledPlugin> importManifest(
    PluginManifest manifest, {
    bool? enabled,
  }) async {
    final current = load();
    final index = current.indexWhere((p) => p.id == manifest.id);
    final imported = InstalledPlugin(
      manifest: manifest,
      enabled: index >= 0 ? current[index].enabled : (enabled ?? true),
      importedAt: DateTime.now(),
    );

    if (index >= 0) {
      current[index] = imported;
    } else {
      current.add(imported);
    }
    await save(current);
    return imported;
  }

  Future<void> remove(String id) async {
    final current = load()..removeWhere((p) => p.id == id);
    await save(current);
  }

  /// 一次删掉多个插件。
  ///
  /// 删整组时**必须**走这个方法：逐个 [remove] 会把整份插件表（含全部
  /// 脚本源码，实测 2.7MB）反复解码 + 编码 + 写盘几十次，主线程直接卡死。
  Future<void> removeMany(Iterable<String> ids) async {
    final drop = ids.toSet();
    if (drop.isEmpty) return;
    final current = load();
    final kept = current.where((p) => !drop.contains(p.id)).toList(growable: false);
    if (kept.length == current.length) return;
    await save(kept);
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final current = load();
    final index = current.indexWhere((p) => p.id == id);
    if (index < 0) return;
    current[index] = current[index].copyWith(enabled: enabled);
    await save(current);
  }

  /// 一次开关多个插件（整组开关用）：合并成一次写盘，
  /// 逐个 [setEnabled] 会把整份插件表反复解码/编码，几十次就卡死。
  Future<void> setEnabledMany(Iterable<String> ids, bool enabled) async {
    final target = ids.toSet();
    if (target.isEmpty) return;
    final current = load();
    var changed = false;
    final next = <InstalledPlugin>[
      for (final plugin in current)
        if (target.contains(plugin.id) && plugin.enabled != enabled)
          () {
            changed = true;
            return plugin.copyWith(enabled: enabled);
          }()
        else
          plugin,
    ];
    if (!changed) return;
    await save(next);
  }

  /// 调整优先级顺序。
  Future<void> setOrder(List<String> orderedIds) async {
    final current = load();
    final byId = <String, InstalledPlugin>{
      for (final plugin in current) plugin.id: plugin,
    };
    final reordered = <InstalledPlugin>[
      for (final id in orderedIds)
        if (byId.containsKey(id)) byId.remove(id)!,
      ...byId.values,
    ];
    await save(reordered);
  }

  Future<void> clear() => _prefs.remove(_key);
}
