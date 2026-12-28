import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 一次导入就带进来的一组音源（例如聚合索引地址里勾选了 28 个源）。
///
/// 页面上一组只占一张卡，卡里二级展开逐个源——不然 28 个源铺满屏幕，
/// 取链源和取链顺序表会被挤到看不见的地方。
class SourceGroup {
  const SourceGroup({
    required this.id,
    required this.name,
    required this.sourceIds,
    this.url,
    this.createdAt,
  });

  final String id;
  final String name;

  /// 成员音源 id，顺序与导入顺序一致。
  final List<String> sourceIds;

  /// 这批源是从哪个地址导进来的，便于用户认出来源。
  final String? url;
  final DateTime? createdAt;

  SourceGroup copyWith({String? name, List<String>? sourceIds, String? url}) {
    return SourceGroup(
      id: id,
      name: name ?? this.name,
      sourceIds: sourceIds ?? this.sourceIds,
      url: url ?? this.url,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'sourceIds': sourceIds,
    if (url != null) 'url': url,
    if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
  };

  factory SourceGroup.fromJson(Map<String, dynamic> json) {
    final rawIds = json['sourceIds'];
    return SourceGroup(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      sourceIds: <String>[
        if (rawIds is Iterable)
          for (final item in rawIds) item.toString(),
      ],
      url: json['url']?.toString(),
      createdAt: DateTime.tryParse((json['createdAt'] ?? '').toString()),
    );
  }
}

/// 聚合分组的持久化仓库。
class SourceGroupStore {
  SourceGroupStore(this._prefs);

  static const String _key = 'sources.groups.v1';

  final SharedPreferences _prefs;

  static Future<SourceGroupStore> open() async {
    final prefs = await SharedPreferences.getInstance();
    return SourceGroupStore(prefs);
  }

  List<SourceGroup> load() {
    final raw = _prefs.getString(_key);
    if (raw == null || raw.isEmpty) return <SourceGroup>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <SourceGroup>[];
      return <SourceGroup>[
        for (final item in decoded)
          if (item is Map)
            SourceGroup.fromJson(Map<String, dynamic>.from(item)),
      ];
    } catch (_) {
      return <SourceGroup>[];
    }
  }

  Future<void> save(List<SourceGroup> groups) async {
    await _prefs.setString(
      _key,
      jsonEncode(groups.map((g) => g.toJson()).toList(growable: false)),
    );
  }

  Future<SourceGroup> add({
    required String name,
    required List<String> sourceIds,
    String? url,
  }) async {
    final current = load();
    final group = SourceGroup(
      id: 'g${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}',
      name: name,
      sourceIds: List<String>.unmodifiable(sourceIds),
      url: url,
      createdAt: DateTime.now(),
    );
    current.add(group);
    await save(current);
    return group;
  }

  /// 从所有分组里摘掉某个源（源被移除或不再属于这组时）。
  Future<void> removeMember(String sourceId) async {
    final current = load();
    var changed = false;
    final next = <SourceGroup>[];
    for (final group in current) {
      if (!group.sourceIds.contains(sourceId)) {
        next.add(group);
        continue;
      }
      changed = true;
      final ids = group.sourceIds
          .where((id) => id != sourceId)
          .toList(growable: false);
      if (ids.isEmpty) continue; // 组员全没了，整组一起消失
      next.add(group.copyWith(sourceIds: ids));
    }
    if (changed) await save(next);
  }

  Future<void> remove(String groupId) async {
    final current = load()..removeWhere((g) => g.id == groupId);
    await save(current);
  }
}
