import 'dart:math';

import '../models/music_models.dart';
import '../sources/source_runtime.dart';
import 'local_library_service.dart';

/// 熟歌模式的组队结果。
class FamiliarMix {
  const FamiliarMix({
    required this.songs,
    required this.seedCount,
    required this.likedCount,
    this.hint,
  });

  const FamiliarMix.blocked(this.hint)
    : songs = const <Song>[],
      seedCount = 0,
      likedCount = 0;

  /// 最终队列（种子 + 相似，已经整体洗过牌）。
  final List<Song> songs;

  /// 这一轮从收藏里抽了几首当种子。
  final int seedCount;

  /// 收藏总首数（用于文案）。
  final int likedCount;

  /// 凑不出来时给用户看的一句话。
  final String? hint;

  bool get isEmpty => songs.isEmpty;
}

/// 熟歌模式（用户 2026-12-29 定的口径，2026-12-30 重写）。
///
/// 1. **收藏为唯一来源**——收藏为空就不启用，不拿播放历史凑数；
/// 2. **N 在 [1, 15] 里随机**，表示这次从收藏里抽几首当种子；N 会被收藏总数
///    截住，收藏不足 15 首时抽到总数就等于「全部入列」；
/// 3. **剩余 30−N 按歌手 / 专辑扩相似**补齐，去重；收藏不够 30 也不硬凑；
/// 4. 最终**整体洗牌**——用户要的观感是「随机播放」，不是「先收藏后相似」。
///
/// 「曲风」这一档没有数据来源：插件的 MusicItem 不带流派字段，宿主也不做
/// 流派画像，所以第三档实际是「同源榜单随机」，用来在歌手/专辑都搜不到时
/// 兜住队列长度，不会把不相关的歌硬塞进前十。
class FamiliarMixService {
  FamiliarMixService._();

  /// 一批多少首。
  static const int size = 30;

  /// 种子数量上限 / 下限。
  static const int maxSeeds = 15;
  static const int minSeeds = 1;

  /// 收藏少于这么多首时直接拒绝：1-2 首种子扩不出像样的队列。
  static const int minLiked = 3;

  /// 单次搜索预算（并行发，所以总等待大致就是这个数）。
  static const Duration _searchBudget = Duration(seconds: 6);

  /// 最多拿几个种子去扩（种子越多越慢，取前三个足够凑满 30）。
  static const int _seedFanout = 3;

  static Future<FamiliarMix> build({Random? random}) async {
    final rng = random ?? Random();
    final liked = LocalLibraryService.instance.likedSongs;

    if (liked.isEmpty) {
      return const FamiliarMix.blocked('还没有收藏。先去把喜欢的歌点个心，熟歌模式才凑得动');
    }
    if (liked.length < minLiked) {
      return FamiliarMix.blocked(
        '收藏只有 ${liked.length} 首，再收几首喜欢的，熟歌模式才凑得动',
      );
    }

    final pool = List<Song>.of(liked)..shuffle(rng);
    final ceiling = min(maxSeeds, pool.length);
    final seedCount = minSeeds + rng.nextInt(ceiling - minSeeds + 1);
    final seeds = pool.take(seedCount).toList(growable: false);

    // 去重三件套：同曲（sourceId+曲目 id）、同歌名（一首歌只播一遍）、同歌手配额。
    final seenIds = <String>{for (final song in seeds) _idKeyOf(song)};
    final titleCount = <String, int>{};
    final artistCount = <String, int>{};
    for (final song in seeds) {
      titleCount.update(titleCore(song.title), (v) => v + 1, ifAbsent: () => 1);
      final artist = primaryArtistOf(song).toLowerCase();
      if (artist.isNotEmpty) {
        artistCount.update(artist, (v) => v + 1, ifAbsent: () => 1);
      }
    }
    final fillers = <Song>[];
    final need = size - seeds.length;

    // 第一档：同源同歌手。插件没有「相似歌曲」接口，用歌手名在同一个插件 +
    // 同一个平台里搜，命中率最高、也不用跨源试探。
    final batches = await _artistBatches(seeds);
    // 单个歌手别把队列吃光：两个种子歌手时每人最多分 half+2 首。
    final quota = max(8, (size / max(1, batches.length)).ceil() + 2);
    for (final batch in batches) {
      _absorb(batch, fillers, seenIds, titleCount, artistCount, need, quota, rng);
    }

    // 第二档：同源同专辑（第一档没凑够才去搜，省一次等待）。
    if (fillers.length < need) {
      for (final batch in await _albumBatches(seeds)) {
        _absorb(batch, fillers, seenIds, titleCount, artistCount, need, quota, rng);
      }
    }

    // 第三档：同源榜单随机（曲风没有字段，用它兜底队列长度）。
    if (fillers.length < need) {
      _absorb(
        await _chartBackfill(),
        fillers,
        seenIds,
        titleCount,
        artistCount,
        need,
        quota,
        rng,
      );
    }

    final queue = <Song>[...seeds, ...fillers.take(need)]..shuffle(rng);
    return FamiliarMix(
      songs: List<Song>.unmodifiable(queue),
      seedCount: seeds.length,
      likedCount: liked.length,
      hint: queue.length < size
          ? '这次只凑到 ${queue.length} 首：种子 ${seeds.length} 首 + 相似 ${queue.length - seeds.length} 首'
          : null,
    );
  }

  // ------------------------------------------------------------------ 扩相似

  /// 对前几个种子并行搜「同歌手」。
  static Future<List<List<Song>>> _artistBatches(List<Song> seeds) {
    final picked = seeds.take(_seedFanout).toList(growable: false);
    return Future.wait(picked.map(_artistCandidates));
  }

  static Future<List<Song>> _artistCandidates(Song seed) async {
    final sourceId = sourceIdOf(seed);
    final artist = primaryArtistOf(seed);
    if (sourceId == null || artist.isEmpty) return const <Song>[];
    try {
      final rows = await SourceRuntime.searchInSource(
        sourceId,
        artist,
        limit: 30,
      ).timeout(_searchBudget);
      return rows
          .where((row) => sameArtist(row.artist, artist))
          .toList(growable: false);
    } catch (_) {
      return const <Song>[];
    }
  }

  static Future<List<List<Song>>> _albumBatches(List<Song> seeds) {
    final withAlbum = seeds
        .where((song) => (song.albumName ?? '').trim().isNotEmpty)
        .take(2)
        .toList(growable: false);
    return Future.wait(withAlbum.map(_albumCandidates));
  }

  static Future<List<Song>> _albumCandidates(Song seed) async {
    final sourceId = sourceIdOf(seed);
    final album = (seed.albumName ?? '').trim();
    if (sourceId == null || album.isEmpty) return const <Song>[];
    try {
      final rows = await SourceRuntime.searchInSource(
        sourceId,
        '$album ${primaryArtistOf(seed)}'.trim(),
        limit: 20,
      ).timeout(_searchBudget);
      // 插件不保证回填专辑名：能比就比，比不了就靠歌手名兜着。
      final sameAlbum = rows.where((row) {
        final name = (row.albumName ?? '').trim();
        final albumOk = name.isEmpty || name == album;
        return albumOk && sameArtist(row.artist, primaryArtistOf(seed));
      });
      return sameAlbum.toList(growable: false);
    } catch (_) {
      return const <Song>[];
    }
  }

  static Future<List<Song>> _chartBackfill() async {
    try {
      final groups = await SourceRuntime.topLists().timeout(_searchBudget);
      final out = <Song>[];
      var asked = 0;
      for (final group in groups) {
        for (final item in group.items.take(2)) {
          if (asked >= 2) return out;
          asked++;
          try {
            final songs = await SourceRuntime.collectionSongs(
              item,
            ).timeout(_searchBudget);
            out.addAll(songs.take(12));
          } catch (_) {
            continue;
          }
        }
      }
      return out;
    } catch (_) {
      return const <Song>[];
    }
  }

  // ------------------------------------------------------------------ 小工具

  static void _absorb(
    List<Song> rows,
    List<Song> into,
    Set<String> seenIds,
    Map<String, int> titleCount,
    Map<String, int> artistCount,
    int need,
    int quota,
    Random rng,
  ) {
    // 候选先打乱再取：每次都取前 N 条会让熟歌模式天天同一批。
    final picked = List<Song>.of(rows)..shuffle(rng);
    for (final song in picked) {
      if (into.length >= need) return;
      if (song.title.trim().isEmpty) continue;
      if (song.hash.isEmpty && song.id.isEmpty) continue;
      // 会员曲目插件取不到免费地址，直接跳过，别占队列位。
      if (song.needsVip) continue;
      if (!seenIds.add(_idKeyOf(song))) continue;
      // 同一首歌在插件里常有多条不同 id 的重复条目，只留一条。
      final core = titleCore(song.title);
      if ((titleCount[core] ?? 0) > 0) continue;
      // 单个歌手（含合唱串里带到他）最多占 quota 首，别让一个人吃光队列。
      final artist = primaryArtistOf(song).toLowerCase();
      if (artist.isNotEmpty && (artistCount[artist] ?? 0) >= quota) continue;
      titleCount[core] = (titleCount[core] ?? 0) + 1;
      if (artist.isNotEmpty) {
        artistCount[artist] = (artistCount[artist] ?? 0) + 1;
      }
      into.add(song);
    }
  }

  /// 同曲判定：插件曲目 id 已经含 `sourceId:platform:songId`，直接用它；
  /// 老数据（酷狗/网易云直连时代）退回 `title|artist`。
  static String _idKeyOf(Song song) {
    if (song.id.startsWith('plugin:')) return song.id;
    return '${song.title.trim()}|${song.artist.trim()}'.toLowerCase();
  }

  /// 歌名主干：砍掉「（DJ版）」这类括注和「-《影视剧》插曲」这类尾巴，
  /// 用来限制同名版本的数量。
  static final RegExp _brackets = RegExp(r'[（(\[【][^）)\]】]*[）)\]】]');
  static final RegExp _tail = RegExp(r'\s*[-—–_]\s*[《【]');

  static String titleCore(String raw) {
    var text = raw.trim().toLowerCase();
    text = text.split(_tail).first;
    text = text.replaceAll(_brackets, '');
    return text.trim();
  }

  /// 从 `plugin:<sourceId>:<platform>:<songId>` 里取出插件 id。
  static String? sourceIdOf(Song song) {
    const prefix = 'plugin:';
    if (!song.id.startsWith(prefix)) return null;
    final parts = song.id.split(':');
    if (parts.length < 4) return null;
    final sourceId = parts[1].trim();
    return sourceId.isEmpty ? null : sourceId;
  }

  static String primaryArtistOf(Song seed) {
    for (final artist in seed.artists) {
      if (artist.name.trim().isNotEmpty) return artist.name.trim();
    }
    return splitArtists(seed.artist).firstOrNull ?? '';
  }

  static final RegExp _artistSplit = RegExp(r'[/、,&;；]');

  static List<String> splitArtists(String raw) => raw
      .split(_artistSplit)
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .toList(growable: false);

  /// 两个歌手串是否沾边（任一段相同即算）。
  static bool sameArtist(String a, String b) {
    final left = splitArtists(a).map((n) => n.toLowerCase()).toSet();
    if (left.isEmpty) return false;
    final right = splitArtists(b).map((n) => n.toLowerCase());
    for (final name in right) {
      if (left.contains(name)) return true;
    }
    return false;
  }
}
