import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 已导入的洛雪（LX）自定义源脚本。
///
/// 与 MusicFree 插件分开存：两类东西用途不同（一个找歌、一个出地址），
/// 混在一份列表里会让「启用/停用」的语义变模糊。
class LxScriptRecord {
  const LxScriptRecord({
    required this.id,
    required this.script,
    this.sourceUrl,
    this.enabled = true,
    this.importedAt,
  });

  final String id;
  final String script;
  final String? sourceUrl;
  final bool enabled;
  final DateTime? importedAt;

  LxScriptRecord copyWith({bool? enabled, String? script, String? sourceUrl}) {
    return LxScriptRecord(
      id: id,
      script: script ?? this.script,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      enabled: enabled ?? this.enabled,
      importedAt: importedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'script': script,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
    'enabled': enabled,
    if (importedAt != null) 'importedAt': importedAt!.toIso8601String(),
  };

  factory LxScriptRecord.fromJson(Map<String, dynamic> json) {
    return LxScriptRecord(
      id: json['id']?.toString() ?? '',
      script: json['script']?.toString() ?? '',
      sourceUrl: json['sourceUrl']?.toString(),
      enabled: json['enabled'] != false,
      importedAt: DateTime.tryParse(json['importedAt']?.toString() ?? ''),
    );
  }
}

/// LX 脚本仓库：shared_preferences 里一份 JSON 数组，顺序即兜底优先级。
class LxSourceStore {
  LxSourceStore(this._prefs);

  static const String _key = 'sources.lx.v1';

  final SharedPreferences _prefs;

  static Future<LxSourceStore> open() async {
    final prefs = await SharedPreferences.getInstance();
    return LxSourceStore(prefs);
  }

  List<LxScriptRecord> load() {
    final raw = _prefs.getString(_key);
    if (raw == null || raw.isEmpty) return <LxScriptRecord>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <LxScriptRecord>[];
      final result = <LxScriptRecord>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        try {
          final record = LxScriptRecord.fromJson(
            Map<String, dynamic>.from(item),
          );
          if (record.script.trim().isNotEmpty) result.add(record);
        } catch (_) {
          // 单条损坏不影响其它脚本
          continue;
        }
      }
      return result;
    } catch (_) {
      return <LxScriptRecord>[];
    }
  }

  Future<void> save(List<LxScriptRecord> records) async {
    await _prefs.setString(
      _key,
      jsonEncode(records.map((r) => r.toJson()).toList(growable: false)),
    );
  }

  /// 导入脚本。同 id（同地址或同内容）视为覆盖，保留原启用状态。
  Future<LxScriptRecord> import(String script, {String? sourceUrl}) async {
    final text = script.trim();
    if (text.isEmpty) throw ArgumentError('脚本内容为空');
    final id = idOf(text, sourceUrl: sourceUrl);
    final current = load();
    final index = current.indexWhere((record) => record.id == id);
    final record = LxScriptRecord(
      id: id,
      script: text,
      sourceUrl: sourceUrl,
      enabled: index >= 0 ? current[index].enabled : true,
      importedAt: DateTime.now(),
    );
    if (index >= 0) {
      current[index] = record;
    } else {
      current.add(record);
    }
    await save(current);
    return record;
  }

  Future<void> remove(String id) async {
    final current = load()..removeWhere((record) => record.id == id);
    await save(current);
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final current = load();
    final index = current.indexWhere((record) => record.id == id);
    if (index < 0) return;
    current[index] = current[index].copyWith(enabled: enabled);
    await save(current);
  }

  Future<void> clear() => _prefs.remove(_key);

  /// 脚本 id：优先用来源地址，没有地址就按内容摘要。
  ///
  /// 用地址是为了「同一个地址再导一次 = 升级覆盖」，而不是多出一条。
  static String idOf(String script, {String? sourceUrl}) {
    final url = sourceUrl?.trim();
    if (url != null && url.isNotEmpty) {
      final digest = md5.convert(utf8.encode(url)).toString().substring(0, 12);
      return 'lx_$digest';
    }
    final digest = md5.convert(utf8.encode(script.trim())).toString();
    return 'lx_${digest.substring(0, 12)}';
  }
}
