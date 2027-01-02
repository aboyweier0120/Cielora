import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/music_models.dart';

/// 播放历史记录服务。
///
/// 将最近播放过的歌曲按时间倒序持久化到 SharedPreferences（JSON 格式），
/// 同一首歌重复播放时会移动到列表头部，最多保留 [_maxRecords] 条。
class PlaybackHistoryService {
  static const _key = 'playback_history';

  /// 保留上限（2026-12-30 实测后定稿）。
  ///
  /// Q1 原本定 1000，并要求"超过 16ms 就退回 500"。实测（`tool/history_cost_probe.dart`，
  /// 负载按 `Song.toCache` 真实字段构造，含 coverUrl / artists[].avatarUrl）：
  ///   1000 条 → payload 611891B，decode 6.2ms + encode 4.6ms + 整份 prefs 重写 13.6ms
  ///   ≈ **24.5ms**；500 条 → payload 305891B，3.2 + 2.2 + 13.1 ≈ **18.5ms**。
  /// 两个都超 16ms，且**主因是 Windows 的 shared_preferences 每次 setString 都重写
  /// 整个 prefs 文件（现役 2663889B）**，跟历史存多少条基本无关。
  /// 所以按规则退回 500，同时把"历史搬到独立 JSON 文件、绕开整份 prefs 重写"
  /// 作为下一轮待拍板项（见 PRD §8.11 ④）。
  static const int maxRecords = 500;

  /// 用来兼容旧代码里对上限的内部引用。
  static const int _maxRecords = maxRecords;

  /// 最近一次写入耗时（微秒），供实机验证与诊断页读取。
  static int lastWriteMicroseconds = 0;

  /// 历史记录真正写入或清空后递增，供「最近」卡片等观察者同步封面，
  /// 避免在点播刚发起（尚未起播/尚未落盘）时提前读取旧历史或误读失败曲目。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 串行化写入队列，避免并发切歌/清空造成读改写覆盖丢记录；
  /// 空闲时置空，避免跨测试 Zone 复用已结束的 FakeAsync Future。
  static Future<void>? _writeChain;

  /// 按持久化原始字符串缓存已解码的历史列表，避免「最近」封面查询反复解析全量 JSON。
  static String? _cachedRaw;
  static List<Song>? _cachedSongs;

  Future<void> _enqueueWrite(Future<void> Function() action) {
    final prev = _writeChain;
    final next = prev == null
        ? Future<void>.sync(action)
        : prev.then((_) => action(), onError: (_) => action());
    final tail = next.catchError((Object _) {});
    _writeChain = tail;
    tail.whenComplete(() {
      if (identical(_writeChain, tail)) {
        _writeChain = null;
      }
    });
    return next;
  }

  /// 记录一次播放：按 hash 忽略大小写去重后插入到头部，超出上限时截断。
  ///
  /// 每切一首歌都会整份 decode → 去重 → 插入 → 整份 encode → 覆写 key，
  /// 所以这里打一次耗时日志：Q1 的验收要求"上限 1000 时写入 ≤16ms"，
  /// 超出就要退回 500 并同步改文档与页面文案。
  Future<void> record(Song song) {
    final normalizedHash = song.hash.trim().toLowerCase();
    if (normalizedHash.isEmpty) return Future<void>.value();
    final stopwatch = Stopwatch()..start();
    return _enqueueWrite(() async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      List<dynamic> list = [];
      if (raw != null) {
        try {
          list = List<dynamic>.of(jsonDecode(raw) as List);
        } catch (_) {}
      }
      // 去重：忽略大小写移除同 hash 的旧记录
      list.removeWhere((item) {
        if (item is! Map) return false;
        final existing = item['hash'];
        return existing is String &&
            existing.trim().toLowerCase() == normalizedHash;
      });
      // 插入到头部
      list.insert(0, song.toCache());
      // 限制数量
      if (list.length > _maxRecords) {
        list = list.sublist(0, _maxRecords);
      }
      final encoded = jsonEncode(list);
      await _writePref(prefs, _key, encoded);
      _cachedRaw = encoded;
      _cachedSongs = list
          .whereType<Map<String, dynamic>>()
          .map(Song.fromCache)
          .where((s) => s.hash.isNotEmpty)
          .toList(growable: false);
      revision.value++;
      stopwatch.stop();
      lastWriteMicroseconds = stopwatch.elapsedMicroseconds;
      debugPrint(
        '[History] record ${lastWriteMicroseconds}us '
        'len=${list.length} cap=$_maxRecords',
      );
    });
  }

  /// 读取播放历史，最多返回 [limit] 条。
  Future<List<Song>> getHistory({int limit = 100}) async {
    final pending = _writeChain;
    if (pending != null) {
      await pending;
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) {
      _cachedRaw = null;
      _cachedSongs = null;
      return const [];
    }
    if (raw == _cachedRaw && _cachedSongs != null) {
      return _cachedSongs!.take(limit).toList();
    }
    try {
      final list = jsonDecode(raw) as List;
      final parsed = list
          .whereType<Map<String, dynamic>>()
          .map(Song.fromCache)
          .where((s) => s.hash.isNotEmpty)
          .toList(growable: false);
      _cachedRaw = raw;
      _cachedSongs = parsed;
      return parsed.take(limit).toList();
    } catch (_) {
      return const [];
    }
  }

  /// 读取历史记录总数（仅解析 JSON 长度，不反序列化 Song 对象）。
  ///
  /// 用于 UI 上的计数展示，避免为了取 length 而反序列化全部 Song。
  /// 返回值受 [_maxRecords] 上限约束。
  Future<int> count() async {
    final pending = _writeChain;
    if (pending != null) {
      await pending;
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) {
      _cachedRaw = null;
      _cachedSongs = null;
      return 0;
    }
    if (raw == _cachedRaw && _cachedSongs != null) {
      return _cachedSongs!.length;
    }
    try {
      return (jsonDecode(raw) as List).length;
    } catch (_) {
      return 0;
    }
  }

  /// 从播放历史里移除一首歌（按 hash，忽略大小写）。
  ///
  /// [record] 已经按 hash 去重，所以一首歌在历史里最多一条，删一条即可。
  Future<void> remove(Song song) {
    final normalizedHash = song.hash.trim().toLowerCase();
    if (normalizedHash.isEmpty) return Future<void>.value();
    return _enqueueWrite(() async {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return;
      List<dynamic> list;
      try {
        list = List<dynamic>.of(jsonDecode(raw) as List);
      } catch (_) {
        return;
      }
      final before = list.length;
      list.removeWhere((item) {
        if (item is! Map) return false;
        final existing = item['hash'];
        return existing is String &&
            existing.trim().toLowerCase() == normalizedHash;
      });
      if (list.length == before) return;
      final encoded = jsonEncode(list);
      await _writePref(prefs, _key, encoded);
      _cachedRaw = encoded;
      _cachedSongs = list
          .whereType<Map<String, dynamic>>()
          .map(Song.fromCache)
          .where((s) => s.hash.isNotEmpty)
          .toList(growable: false);
      revision.value++;
    });
  }

  /// 清空播放历史。
  Future<void> clear() {
    return _enqueueWrite(() async {
      final prefs = await SharedPreferences.getInstance();
      await _removePref(prefs, _key);
      _cachedRaw = null;
      _cachedSongs = null;
      revision.value++;
    });
  }

  // SharedPreferences 先改进程内缓存，再返回平台提交结果；写入或删除被拒绝时
  // 只还原当前键，避免内存缓存或 revision 与真实持久化状态脱节。
  Future<void> _writePref(
    SharedPreferences prefs,
    String key,
    String data,
  ) async {
    final previous = prefs.getString(key);
    try {
      if (!await prefs.setString(key, data)) {
        throw StateError('无法保存播放历史 $key');
      }
    } catch (_) {
      try {
        if (previous == null) {
          await prefs.remove(key);
        } else {
          await prefs.setString(key, previous);
        }
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _removePref(SharedPreferences prefs, String key) async {
    final previous = prefs.getString(key);
    try {
      if (!await prefs.remove(key)) {
        throw StateError('无法清除播放历史 $key');
      }
    } catch (_) {
      if (previous != null) {
        try {
          await prefs.setString(key, previous);
        } catch (_) {}
      }
      rethrow;
    }
  }
}
