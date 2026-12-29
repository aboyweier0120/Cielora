import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 搜索源「连续失败」记账。
///
/// 用户 2026-12-29 定：失败源不能占主展示位，还要给到降权。
/// 降权规则刻意做得很轻，而且**不是永久拉黑**：
///
/// - 同一个源连着失败 [demoteAfter] 次 → 下一轮搜索不再排进第一批，
///   落到「其余 N 个源 · 未搜」里，用户点一下照样能搜（不是删源）；
/// - 成功一次立刻清零，网络抖动不会留下长尾影响；
/// - 失败折叠里每个源都给「恢复自动搜」，随时能退出降权。
///
/// 不做「静默永久拉黑」：抖一次就永久踢掉一个源，用户只会觉得
/// 「怎么少了个源」，也没法自查。
class SearchSourceHealth {
  SearchSourceHealth._();

  static final SearchSourceHealth instance = SearchSourceHealth._();

  static const String _key = 'search_source_fail_streak';

  /// 连败几次算「这个源现在不稳」，下轮不再自动占第一批。
  static const int demoteAfter = 2;

  Map<String, int>? _memory;

  /// 记账串行队列。
  ///
  /// 「读旧值 → 改内存 → 写盘」这三步之间有多处 await，并发调用会互相穿插：
  /// 实测出现过「点了恢复自动搜，值反而从 3 变成 4」——重搜失败那次读到旧值
  /// 再写回，把刚清零的记录又盖了回去。这里把三个写操作排成一条队列。
  Future<void> _serial = Future<void>.value();

  Future<void> _enqueue(Future<void> Function() task) {
    final next = _serial.then((_) => task());
    // 吞掉异常：记账失败不该让搜索或 UI 跟着炸（调用点多为 unawaited）。
    final done = next.catchError((Object _) {});
    _serial = done;
    return done;
  }

  Future<Map<String, int>> _load() async {
    if (_memory != null) return _memory!;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _memory = <String, int>{
            for (final entry in decoded.entries)
              if (entry.value is num)
                entry.key.toString(): (entry.value as num).toInt(),
          };
          return _memory!;
        }
      }
    } catch (_) {
      // 读不出来就当没记过，别让记账拖垮搜索。
    }
    return _memory ??= <String, int>{};
  }

  Future<void> _save() async {
    final data = _memory;
    if (data == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cleaned = <String, int>{
        for (final entry in data.entries)
          if (entry.value > 0) entry.key: entry.value,
      };
      if (cleaned.isEmpty) {
        await prefs.remove(_key);
      } else {
        await prefs.setString(_key, jsonEncode(cleaned));
      }
    } catch (_) {}
  }

  /// 这个源现在的连败次数（同步读内存缓存，异步预热请用 [warmUp]）。
  int streakOf(String sourceId) => _memory?[sourceId] ?? 0;

  /// 现在是否处于降权态（下轮不排进第一批）。
  bool isDemoted(String sourceId) => streakOf(sourceId) >= demoteAfter;

  /// 预热：搜索页 init 时调一次，后续 [isDemoted] 才是准的。
  Future<void> warmUp() async {
    await _load();
  }

  Future<void> recordFailure(String sourceId) => _enqueue(() async {
    final data = await _load();
    data[sourceId] = (data[sourceId] ?? 0) + 1;
    await _save();
  });

  Future<void> recordSuccess(String sourceId) => _enqueue(() async {
    final data = await _load();
    if (!data.containsKey(sourceId)) return;
    data.remove(sourceId);
    await _save();
  });

  /// 用户点「恢复自动搜」：清零，下一轮重新排进第一批。
  Future<void> reset(String sourceId) => _enqueue(() async {
    final data = await _load();
    if (data.remove(sourceId) == null) return;
    await _save();
  });
}
