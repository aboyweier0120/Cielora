import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 「线路首选音源」：给每个平台固定指定一个优先插件。
///
/// 只影响兜底顺序：某首歌在自己来源上取不到地址时，先拿这里指定的插件去试，
/// 再退回其它可用插件。没指定的平台一律「默认（自动）」。
class SourceRouting {
  SourceRouting._(this._preferred);

  static const String _key = 'sources.platformRouting.v1';

  final Map<String, String> _preferred;

  static Future<SourceRouting> open() async {
    final prefs = await SharedPreferences.getInstance();
    return SourceRouting._(_decode(prefs.getString(_key)));
  }

  static Map<String, String> _decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return <String, String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      final result = <String, String>{};
      decoded.forEach((key, value) {
        if (value is String && value.isNotEmpty) {
          result[key.toString()] = value;
        }
      });
      return result;
    } catch (_) {
      return <String, String>{};
    }
  }

  /// 平台 key → 插件 id。
  Map<String, String> get values =>
      Map<String, String>.unmodifiable(_preferred);

  String? preferredFor(String platformKey) => _preferred[platformKey];

  bool get isEmpty => _preferred.isEmpty;

  /// 传 null 或空字符串表示恢复「默认（自动）」。
  Future<void> setPreferred(String platformKey, String? pluginId) async {
    if (pluginId == null || pluginId.isEmpty) {
      _preferred.remove(platformKey);
    } else {
      _preferred[platformKey] = pluginId;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(_preferred));
  }

  /// 插件被删除后，把它从所有平台的首选里摘掉。
  Future<void> forget(String pluginId) async {
    await forgetMany(<String>[pluginId]);
  }

  /// 一次摘掉多个插件（删整组时用，合并成一次写盘）。
  Future<void> forgetMany(Iterable<String> pluginIds) async {
    final drop = pluginIds.toSet();
    if (drop.isEmpty) return;
    final keys = _preferred.entries
        .where((entry) => drop.contains(entry.value))
        .map((entry) => entry.key)
        .toList(growable: false);
    if (keys.isEmpty) return;
    for (final key in keys) {
      _preferred.remove(key);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(_preferred));
  }
}

/// 「内容浏览上次看的是哪家插件」。
///
/// 榜单页与每日推荐页各自记一份：这两页关注的内容不一样（听书插件也有
/// 榜单，但每日推荐应该是音乐的），记错会让用户每次进来都要重新切一次。
class SourceBrowseMemory {
  SourceBrowseMemory._(this._prefs);

  static const String _key = 'sources.browse.lastSource.v1';

  final SharedPreferences _prefs;

  static Future<SourceBrowseMemory> open() async {
    return SourceBrowseMemory._(await SharedPreferences.getInstance());
  }

  static String _slot(int tab) => tab == 1 ? 'recommend' : 'topList';

  String? lastSourceId(int tab) => _prefs.getString('$_key.${_slot(tab)}');

  Future<void> remember(int tab, String sourceId) async {
    await _prefs.setString('$_key.${_slot(tab)}', sourceId);
  }
}

/// 插件自动检查更新：开关 + 间隔 + 上次检查时间。
class SourceAutoUpdate {
  SourceAutoUpdate({
    required this.enabled,
    required this.intervalHours,
    required this.lastCheckAt,
  });

  static const String _enabledKey = 'sources.autoUpdate.enabled.v1';
  static const String _intervalKey = 'sources.autoUpdate.interval.v1';
  static const String _lastKey = 'sources.autoUpdate.lastCheck.v1';

  /// 可选间隔（小时），界面上显示为「每 N 小时 / 每天 / 每周」。
  static const List<int> intervals = <int>[6, 12, 24, 168];

  bool enabled;
  int intervalHours;
  DateTime? lastCheckAt;

  static String labelFor(int hours) => switch (hours) {
    6 => '每 6 小时',
    12 => '每 12 小时',
    24 => '每天',
    168 => '每周',
    _ => '每 $hours 小时',
  };

  static Future<SourceAutoUpdate> open() async {
    final prefs = await SharedPreferences.getInstance();
    final hours = prefs.getInt(_intervalKey) ?? 24;
    final lastRaw = prefs.getString(_lastKey);
    return SourceAutoUpdate(
      enabled: prefs.getBool(_enabledKey) ?? true,
      intervalHours: intervals.contains(hours) ? hours : 24,
      lastCheckAt: lastRaw == null ? null : DateTime.tryParse(lastRaw),
    );
  }

  Future<void> saveEnabled(bool value) async {
    enabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, value);
  }

  Future<void> saveInterval(int hours) async {
    intervalHours = hours;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_intervalKey, hours);
  }

  Future<void> markChecked(DateTime at) async {
    lastCheckAt = at;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastKey, at.toIso8601String());
  }
}
