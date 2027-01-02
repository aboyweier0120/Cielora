import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/music_models.dart';
import '../sources/source_runtime.dart';

/// 今日推荐：每天一批 30 首，当天进来永远是同一批，第二天才重抽。
///
/// 三条规则（用户 2026-12-29 定）：
/// 1. **当天快照**——第一次生成后落盘，当天再进列表、再点播放都用这一份，
///    不会因为音源刷新而中途换歌；
/// 2. **跨天换批**——日期变了才重抽，用日期做随机种子，同一天重算也稳定；
/// 3. **7 天去重**——同一首歌七天内不再进「今日推荐」，避免天天看到熟悉的脸。
///
/// 取数只走用户导入的音源（榜单里的各源曲目），宿主自己不内置任何内容。
class DailyMixService {
  DailyMixService._();

  /// 一批多少首。
  static const int size = 30;

  static const _snapshotKey = 'daily_mix_snapshot';
  static const _recentKey = 'daily_mix_recent';

  /// 几天内不再重复。
  static const int recentDays = 7;

  /// 一天最多从榜单里捞多少候选（够抽 30 首，又不至于把所有源都跑一遍）。
  static const int _poolTarget = size * 8;

  /// 一次生成最多问几份榜单。
  static const int _maxCollections = 6;

  static String dateKey(DateTime date) =>
      '${date.year}-${date.month}-${date.day}';

  /// 读今天这一批。[force] = true 时忽略快照重抽（重抽仍遵守 7 天去重）。
  static Future<List<Song>> load({bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final today = dateKey(DateTime.now());
    if (!force) {
      final cached = _readSnapshot(prefs);
      if (cached != null && cached.date == today) return cached.songs;
    }
    final built = await _build(prefs, today);
    if (built.songs.isNotEmpty) {
      await _writeSnapshot(prefs, today, built.songs, built.covers);
    }
    return built.songs;
  }

  /// 今天这批的「来源封面」：抽到歌的那几份榜单各自的长图封面。
  ///
  /// 为什么不拿 `Song.coverUrl` 拼：各源榜单返回的曲目大多不带封面（列表里
  /// 那些灰音符占位就是证据），用它拼只会得到一格一格灰底。首页三张播放卡
  /// 的卡面也是同一个道理，用的是榜单/歌单封面而不是曲目封面。
  static Future<List<String>> loadCovers() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = _readSnapshot(prefs);
    if (cached != null &&
        cached.date == dateKey(DateTime.now()) &&
        cached.covers.isNotEmpty) {
      return cached.covers;
    }
    // 旧快照还没有 covers 字段：现场问一次榜单目录，只取封面、不重抽曲目。
    try {
      final groups = await SourceRuntime.topLists();
      final urls = <String>[];
      for (final group in groups) {
        for (final item in group.items.take(3)) {
          final url = item.coverUrl?.trim() ?? '';
          if (url.isEmpty || urls.contains(url)) continue;
          urls.add(url);
          if (urls.length >= _maxCollections) return urls;
        }
      }
      return urls;
    } catch (_) {
      return const <String>[];
    }
  }

  /// 今天这批是否已经生成过（首页用来决定「立即播放」还是先转圈）。
  static Future<bool> hasToday() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = _readSnapshot(prefs);
    return cached != null && cached.date == dateKey(DateTime.now());
  }

  static Future<({List<Song> songs, List<String> covers})> _build(
    SharedPreferences prefs,
    String today,
  ) async {
    final recent = _recentHashes(prefs);
    final seen = <String>{};
    final pool = <Song>[];
    // 抽到歌的那几份榜单的封面，按抽到顺序留 6 张给左栏拼贴用。
    final covers = <String>[];

    try {
      final groups = await SourceRuntime.topLists();
      // 最多问 6 份榜单：一次生成不该把所有插件都轮一遍（首次进来最多几秒）。
      var fetched = 0;
      var full = false;
      for (final group in groups) {
        for (final item in group.items.take(3)) {
          if (fetched >= _maxCollections) {
            full = true;
            break;
          }
          fetched++;
          List<Song> songs;
          try {
            songs = await SourceRuntime.collectionSongs(
              item,
            ).timeout(const Duration(seconds: 8));
          } catch (_) {
            continue;
          }
          for (final song in songs) {
            final key = _keyOf(song);
            if (key.isEmpty) continue;
            if (!seen.add(key)) continue;
            if (recent.contains(key)) continue;
            pool.add(song);
            if (pool.length >= _poolTarget) break;
          }
          if (songs.isNotEmpty) {
            final url = item.coverUrl?.trim() ?? '';
            if (url.isNotEmpty && !covers.contains(url)) covers.add(url);
          }
          if (pool.length >= _poolTarget) break;
        }
        if (full || pool.length >= _poolTarget) break;
      }
    } catch (_) {
      // 音源全挂时返回空列表，页面自己给空态，别把异常抛到 UI。
    }

    if (pool.isEmpty) return (songs: const <Song>[], covers: covers);
    pool.shuffle(Random(_seed(today)));
    final picked = pool.take(size).toList(growable: false);
    await _rememberRecent(prefs, today, picked);
    return (songs: picked, covers: covers);
  }

  static String _keyOf(Song song) =>
      '${song.title.trim()}|${song.artist.trim()}'.toLowerCase();

  /// 用自己的算法做种子：不同天一定不同，同一天跨进程也一致。
  static int _seed(String date) {
    var hash = 7;
    for (final unit in date.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return hash;
  }

  static ({String date, List<Song> songs, List<String> covers})? _readSnapshot(
    SharedPreferences prefs,
  ) {
    final raw = prefs.getString(_snapshotKey);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final date = decoded['date']?.toString() ?? '';
      final list = decoded['songs'];
      if (date.isEmpty || list is! List) return null;
      final songs = list
          .whereType<Map<String, dynamic>>()
          .map(Song.fromCache)
          .where((song) => song.title.isNotEmpty)
          .toList(growable: false);
      if (songs.isEmpty) return null;
      final coverList = decoded['covers'];
      final covers = coverList is List
          ? coverList
                .whereType<String>()
                .map((url) => url.trim())
                .where((url) => url.isNotEmpty)
                .toList(growable: false)
          : const <String>[];
      return (date: date, songs: songs, covers: covers);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeSnapshot(
    SharedPreferences prefs,
    String date,
    List<Song> songs,
    List<String> covers,
  ) async {
    try {
      await prefs.setString(
        _snapshotKey,
        jsonEncode({
          'date': date,
          'songs': [for (final song in songs) song.toCache()],
          'covers': covers,
        }),
      );
    } catch (_) {
      // 写不进去只影响「当天不变」，不影响这一轮显示。
    }
  }

  /// 近 7 天已经出现过（或正在用）的歌，做跨天去重。
  static Set<String> _recentHashes(SharedPreferences prefs) {
    final raw = prefs.getString(_recentKey);
    if (raw == null) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <String>{};
      final today = DateTime.now();
      final cutoff = today.subtract(const Duration(days: recentDays));
      final result = <String>{};
      for (final entry in decoded.whereType<Map>()) {
        final date = _parseDate(entry['date']?.toString());
        if (date == null || date.isBefore(cutoff)) continue;
        final hashes = entry['keys'];
        if (hashes is List) {
          result.addAll(hashes.whereType<String>());
        }
      }
      return result;
    } catch (_) {
      return <String>{};
    }
  }

  static Future<void> _rememberRecent(
    SharedPreferences prefs,
    String date,
    List<Song> songs,
  ) async {
    try {
      final raw = prefs.getString(_recentKey);
      final entries = <Map<String, dynamic>>[];
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          entries.addAll(
            decoded.whereType<Map>().map(Map<String, dynamic>.from),
          );
        }
      }
      final keys = [for (final song in songs) _keyOf(song)];
      entries.removeWhere((entry) => entry['date']?.toString() == date);
      entries.add({'date': date, 'keys': keys});

      // 只留最近 7 天，别让偏好文件无限长。
      final today = DateTime.now();
      final cutoff = today.subtract(const Duration(days: recentDays));
      entries.removeWhere((entry) {
        final parsed = _parseDate(entry['date']?.toString());
        return parsed == null || parsed.isBefore(cutoff);
      });
      await prefs.setString(_recentKey, jsonEncode(entries));
    } catch (_) {}
  }

  static DateTime? _parseDate(String? raw) {
    if (raw == null) return null;
    final parts = raw.split('-');
    if (parts.length != 3) return null;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    return DateTime(year, month, day);
  }
}
