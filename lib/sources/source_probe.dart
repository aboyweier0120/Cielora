import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 状态灯三色。语义按用户拍板的口径：
/// - [green] 最近一次检测成功（找歌源=搜到了歌；取链源=取到了地址）
/// - [red] 最近一次检测失败
/// - [grey] 还没检测过（**不表示已关闭**，关闭用开关 + 「已关闭」文字表达）
enum SourceLight { green, red, grey }

/// 一次检测的结论，持久化保存，重启后灯还亮着。
class SourceProbe {
  const SourceProbe({
    required this.light,
    required this.reason,
    this.at,
    this.hits = 0,
    this.platforms = const <String>[],
  });

  final SourceLight light;

  /// 给用户看的一句话原因（成功也写，例如「搜到 12 首」）。
  final String reason;
  final DateTime? at;

  /// 搜索命中的条数（找歌源用）。
  final int hits;

  /// 取链源能兜住的平台 key（取链源用），用于点亮六平台行。
  final List<String> platforms;

  SourceProbe copyWith({DateTime? at}) => SourceProbe(
    light: light,
    reason: reason,
    at: at ?? this.at,
    hits: hits,
    platforms: platforms,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'light': light.name,
    'reason': reason,
    if (at != null) 'at': at!.toIso8601String(),
    if (hits > 0) 'hits': hits,
    if (platforms.isNotEmpty) 'platforms': platforms,
  };

  factory SourceProbe.fromJson(Map<String, dynamic> json) {
    final rawLight = json['light']?.toString();
    return SourceProbe(
      light: switch (rawLight) {
        'green' => SourceLight.green,
        'red' => SourceLight.red,
        _ => SourceLight.grey,
      },
      reason: (json['reason'] ?? '').toString(),
      at: DateTime.tryParse((json['at'] ?? '').toString()),
      hits: json['hits'] is num ? (json['hits']! as num).toInt() : 0,
      platforms: <String>[
        if (json['platforms'] is Iterable)
          for (final item in json['platforms']! as Iterable) item.toString(),
      ],
    );
  }
}

/// 检测结论的持久化仓库：{ sourceId: SourceProbe }。
class SourceProbeStore {
  SourceProbeStore(this._prefs);

  static const String _key = 'sources.probe.v1';

  final SharedPreferences _prefs;
  Map<String, SourceProbe>? _cache;

  static Future<SourceProbeStore> open() async {
    final prefs = await SharedPreferences.getInstance();
    return SourceProbeStore(prefs);
  }

  Map<String, SourceProbe> load() {
    final cached = _cache;
    if (cached != null) return Map<String, SourceProbe>.from(cached);
    final result = <String, SourceProbe>{};
    final raw = _prefs.getString(_key);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((key, value) {
            if (value is Map) {
              result[key.toString()] = SourceProbe.fromJson(
                Map<String, dynamic>.from(value),
              );
            }
          });
        }
      } catch (_) {
        // 损坏就当没有历史，重新检测即可。
      }
    }
    _cache = result;
    return Map<String, SourceProbe>.from(result);
  }

  Future<void> set(String sourceId, SourceProbe probe) async {
    final current = load()..[sourceId] = probe;
    await _save(current);
  }

  Future<void> clear(String sourceId) async {
    final current = load();
    if (current.remove(sourceId) == null) return;
    await _save(current);
  }

  /// 一次清掉多条检测记录（删整组时用，避免逐条写盘）。
  Future<void> clearMany(Iterable<String> ids) async {
    final current = load();
    var changed = false;
    for (final id in ids) {
      if (current.remove(id) != null) changed = true;
    }
    if (!changed) return;
    await _save(current);
  }

  Future<void> _save(Map<String, SourceProbe> probes) async {
    _cache = probes;
    await _prefs.setString(
      _key,
      jsonEncode(probes.map((key, value) => MapEntry(key, value.toJson()))),
    );
  }
}
