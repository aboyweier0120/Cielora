import '../models/library_doc.dart';

/// 本地库合并：**纯函数**，不碰 IO、不读时间、不打日志。
///
/// 跨设备同步的全部"谁赢"逻辑都在这里，一个函数说了算，方便单测穷举。
/// 规则（任务书 §5）：
/// 1. 只有一边有这条 → 取有的一边；
/// 2. 两边都有 → `updatedAt` 大者胜；
/// 3. `updatedAt` 完全相同 → `deviceId` 字典序大者胜（保证两边算出的结果一致，
///    不会出现"A 认为本地旧、B 认为远端旧"的来回覆盖）；
/// 4. `deleted: true` 不是"没有这条"，而是一条**更新的删除事实**，同样按 2/3 比；
/// 5. 歌单内的歌曲逐条按同一套规则合并，歌单级的名字/删除单独比。
///
/// 合并结果里墓碑（`deleted: true`）会被保留：90 天内它还要继续往别的设备传播，
/// 清理由同步成功后的维护步骤负责，不在这里做。
class LibraryMergeOutcome {
  const LibraryMergeOutcome({
    required this.merged,
    required this.added,
    required this.updated,
    required this.removed,
    required this.skipped,
  });

  /// 合并后的文档（`deviceId` 保持本机的，`updatedAt` 取两边较大值）。
  final LibraryDoc merged;

  /// 相对"本地这份"的统计，用来给用户出同步报告：
  /// 新增（本地原来没有）、更新（本地有但远端更新）、删除（合并后变成墓碑）、
  /// 跳过（两边都有、结论仍是本地那份）。
  final int added;
  final int updated;
  final int removed;
  final int skipped;
}

/// 比较两条候选的"谁更新"，返回 `>0` 表示 a 胜（a 更新）。
int compareMeta({
  required int aUpdatedAt,
  required String aDeviceId,
  required int bUpdatedAt,
  required String bDeviceId,
}) {
  final byTime = aUpdatedAt.compareTo(bUpdatedAt);
  if (byTime != 0) return byTime;
  return aDeviceId.compareTo(bDeviceId);
}

/// 比较两条候选，返回 `>0` 时表示 [a] 更新（a 胜）。
int compareEntries(LibraryEntry a, LibraryEntry b) => compareMeta(
  aUpdatedAt: a.updatedAt,
  aDeviceId: a.deviceId,
  bUpdatedAt: b.updatedAt,
  bDeviceId: b.deviceId,
);

/// 把本地库与远端同步文件合并。
///
/// [local] 是本机当前文档，[remote] 是刚从同步后端读到的文件；
/// [deviceId] 用于给合并结果打上本机身份（胜出的条目保留它自己的 deviceId，
/// 这样别的设备还能看出这条是谁改的）。
LibraryMergeOutcome mergeLibrary({
  required LibraryDoc local,
  required LibraryDoc remote,
  required String deviceId,
}) {
  // ---- 收藏（liked）----
  final localLiked = <String, SongEntry>{
    for (final entry in local.liked) entry.key: entry,
  };
  final remoteLiked = <String, SongEntry>{
    for (final entry in remote.liked) entry.key: entry,
  };
  final mergedLiked = <String, SongEntry>{};
  var added = 0;
  var updated = 0;
  var removed = 0;
  var skipped = 0;

  void settleSongs(Map<String, SongEntry> a, Map<String, SongEntry> b) {
    for (final key in {...a.keys, ...b.keys}) {
      final mine = a[key];
      final theirs = b[key];
      if (mine == null) {
        mergedLiked[key] = theirs!;
        if (!theirs.deleted) added++;
        continue;
      }
      if (theirs == null) {
        mergedLiked[key] = mine;
        continue;
      }
      if (compareEntries(theirs, mine) > 0) {
        mergedLiked[key] = theirs;
        if (theirs.deleted != mine.deleted) {
          theirs.deleted ? removed++ : updated++;
        } else if (!theirs.deleted) {
          updated++;
        }
      } else {
        mergedLiked[key] = mine;
        skipped++;
      }
    }
  }

  settleSongs(localLiked, remoteLiked);

  // ---- 取消收藏（unliked）----
  final localUnliked = <String, KeyEntry>{
    for (final entry in local.unliked) entry.key: entry,
  };
  final remoteUnliked = <String, KeyEntry>{
    for (final entry in remote.unliked) entry.key: entry,
  };
  final mergedUnliked = <String, KeyEntry>{};
  for (final key in {...localUnliked.keys, ...remoteUnliked.keys}) {
    final mine = localUnliked[key];
    final theirs = remoteUnliked[key];
    if (mine == null) {
      mergedUnliked[key] = theirs!;
      continue;
    }
    if (theirs == null) {
      mergedUnliked[key] = mine;
      continue;
    }
    mergedUnliked[key] = compareEntries(theirs, mine) > 0 ? theirs : mine;
  }

  // ---- 歌单 ----
  final localPlaylists = <String, PlaylistEntry>{
    for (final entry in local.playlists) entry.id: entry,
  };
  final remotePlaylists = <String, PlaylistEntry>{
    for (final entry in remote.playlists) entry.id: entry,
  };
  final mergedPlaylists = <PlaylistEntry>[];

  for (final id in {...localPlaylists.keys, ...remotePlaylists.keys}) {
    final mine = localPlaylists[id];
    final theirs = remotePlaylists[id];
    if (mine == null) {
      mergedPlaylists.add(_mergeSongs(theirs!, const <SongEntry>[]));
      if (!theirs.deleted) added++;
      continue;
    }
    if (theirs == null) {
      mergedPlaylists.add(mine);
      continue;
    }
    final remoteWins = compareMeta(
          aUpdatedAt: theirs.updatedAt,
          aDeviceId: theirs.deviceId,
          bUpdatedAt: mine.updatedAt,
          bDeviceId: mine.deviceId,
        ) >
        0;
    final winner = remoteWins ? theirs : mine;
    final merged = _mergeSongs(winner, remoteWins ? mine.songs : theirs.songs);
    mergedPlaylists.add(merged);
    // 歌单**里面**的增删也要计数（审计缺陷修复单 A-5）：只统计歌单本身的做法会让
    // "歌单里少了一首歌"显示成「删除 0」，`hasDeletions` 根本不弹确认，A-4 的守卫
    // 也看 `removed` 同样失明。
    //
    // 计数按**集合差**算（本机可见曲目 vs 合并后可见曲目），不逐条看墓碑：
    // 墓碑也可能是"本机自己刚删的"，逐条判会把本机自己的删除算成远端删除。
    // 整只歌单的进出仍然只算 1（新增 1 个歌单 / 删除 1 个歌单），不把里面的歌
    // 再重复计一遍——曲目差只在"两边都有这个歌单"时才有意义。
    final mineVisible = <String>{
      for (final song in mine.songs)
        if (!mine.deleted && !song.deleted) song.key,
    };
    final mergedVisible = <String>{
      for (final song in merged.songs)
        if (!merged.deleted && !song.deleted) song.key,
    };
    final songsGone = merged.deleted
        ? 0
        : mineVisible.difference(mergedVisible).length;
    final songsFresh = merged.deleted
        ? 0
        : mergedVisible.difference(mineVisible).length;
    if (remoteWins) {
      if (merged.deleted && !mine.deleted) {
        removed++;
      } else if (!merged.deleted) {
        updated++;
      }
    } else {
      skipped++;
    }
    // 歌单级胜负与歌单内的增删是两件事：上面那个 if 决定"歌单本身"怎么记，
    // 这两行决定"里面的歌"怎么记，互不覆盖。
    removed += songsGone;
    added += songsFresh;
  }

  return LibraryMergeOutcome(
    merged: LibraryDoc(
      deviceId: deviceId,
      updatedAt:
          local.updatedAt > remote.updatedAt ? local.updatedAt : remote.updatedAt,
      liked: mergedLiked.values.toList(growable: false),
      unliked: mergedUnliked.values.toList(growable: false),
      playlists: mergedPlaylists,
    ),
    added: added,
    updated: updated,
    removed: removed,
    skipped: skipped,
  );
}

/// 歌单内容合并：以 [winner] 的歌单级信息（名字/删除）为准，歌曲逐条合。
PlaylistEntry _mergeSongs(PlaylistEntry winner, List<SongEntry> loserSongs) {
  final localSongs = <String, SongEntry>{
    for (final song in winner.songs) song.key: song,
  };
  final remoteSongs = <String, SongEntry>{
    for (final song in loserSongs) song.key: song,
  };
  final merged = <SongEntry>[];
  for (final key in {...localSongs.keys, ...remoteSongs.keys}) {
    final mine = localSongs[key];
    final theirs = remoteSongs[key];
    if (mine == null) {
      merged.add(theirs!);
    } else if (theirs == null) {
      merged.add(mine);
    } else {
      merged.add(compareEntries(theirs, mine) > 0 ? theirs : mine);
    }
  }
  // 顺序：两边都没被删的按 winer 原顺序在前，其余（新加入/墓碑）追加在后。
  final order = <String>[
    for (final song in winner.songs)
      if (!song.deleted) song.key,
  ];
  final rank = <String, int>{for (var i = 0; i < order.length; i++) order[i]: i};
  merged.sort((a, b) {
    final ra = rank[a.key] ?? (1 << 30);
    final rb = rank[b.key] ?? (1 << 30);
    if (ra != rb) return ra.compareTo(rb);
    return a.key.compareTo(b.key);
  });
  return PlaylistEntry(
    id: winner.id,
    name: winner.name,
    createdAtMs: winner.createdAtMs,
    updatedAt: winner.updatedAt,
    deviceId: winner.deviceId,
    deleted: winner.deleted,
    songs: merged,
  );
}
