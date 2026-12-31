/// 榜单 / 推荐分类的跨音源聚合。
///
/// 内容本身全部来自用户导入的插件，这里只做「同一个榜单在几家都有」的合并：
/// 酷我、网易、酷狗各有「热歌榜」，以前要一家一家点，现在合成一行、右侧
/// 标出「N 源」，进到列表里再原地换源。名字对不上的榜单不硬合，加个来源
/// 后缀单独占一行，避免把「酷我华语榜」和「网易华语榜」当成同一张榜。
library;

import 'music_source.dart';
import 'source_collection.dart';
import 'source_display_name.dart';

/// 一个聚合条目：同一内容在不同音源下的若干份取法。
class CatalogBucket {
  const CatalogBucket({
    required this.key,
    required this.title,
    required this.items,
    required this.titles,
  });

  final String key;

  /// 展示标题（同名里出现最多的那一个写法）。
  final String title;

  final List<CatalogItem> items;

  /// 桶内各家原始标题，用于「换源」时提示是哪家哪个榜。
  final List<String> titles;

  bool get multi => items.length > 1;

  /// chip 上的角标文案：只有一个来源时不显示。
  String get badge => items.length > 1 ? '${items.length} 源' : '';
}

/// 聚合条目里的一份：某个插件的某个集合对象。
class CatalogItem {
  const CatalogItem({
    required this.source,
    required this.collection,
    required this.sourceName,
  });

  final MusicSource source;
  final SourceCollection collection;
  final String sourceName;
}

/// 白名单关键词：命中就按关键词分桶，于是各家叫法略有差异的同一种榜
/// 会落到同一行（酷我「热歌榜」与网易「热歌榜」）。
const List<String> _whitelist = <String>[
  '热歌',
  '新歌',
  '飙升',
  '原创',
  'DJ',
  '怀旧',
  '影视',
  '会员',
  '欧美',
  '国风',
  '古风',
];

String _normalize(String title) {
  var text = title.trim();
  for (final noise in const <String>[
    ' ',
    '　',
    '【',
    '】',
    '[',
    ']',
    '（',
    '）',
    '(',
    ')',
    '·',
    '-',
    '_',
    '|',
  ]) {
    text = text.replaceAll(noise, '');
  }
  return text.toLowerCase();
}

/// 出现次数最多的写法；并列时取最短的那个（一般是最朴素的名字）。
String _modeTitle(List<String> titles) {
  final counts = <String, int>{};
  for (final title in titles) {
    counts[title] = (counts[title] ?? 0) + 1;
  }
  var best = titles.first;
  for (final entry in counts.entries) {
    final bestCount = counts[best]!;
    if (entry.value > bestCount ||
        (entry.value == bestCount && entry.key.length < best.length)) {
      best = entry.key;
    }
  }
  return best;
}

/// 把各插件的榜单合并成桶。
///
/// [perSource] 顺序就是音源优先级，桶内第一份即默认播放的那一家。
List<CatalogBucket> groupTopLists(
  List<(MusicSource, List<SourceCollection>)> perSource,
) {
  final buckets = <String, List<CatalogItem>>{};
  final titles = <String, List<String>>{};
  final seen = <String>{};

  for (final (source, collections) in perSource) {
    for (final collection in collections) {
      final title = collection.title.trim();
      if (title.isEmpty) continue;
      if (!seen.add('${source.id}|${collection.id}')) continue;
      final keyword = _whitelist.firstWhere(
        (word) => title.toLowerCase().contains(word.toLowerCase()),
        orElse: () => '',
      );
      final String key;
      if (keyword.isNotEmpty) {
        key = 'kw:$keyword';
      } else {
        // 名字对不上就不合并：加来源后缀，单独占一行。
        key = 'raw:${_normalize(title)}@${source.id}';
      }
      // 一个桶里每个音源只留一份：同一家可能同时给出
      // 「酷狗热歌榜」「酷狗TOP500」这类相近的榜，全塞进来会让
      // 「N 源」变成「N 个榜」，换源条也会出现一串同名胶囊。
      final existing = buckets.putIfAbsent(key, () => <CatalogItem>[]);
      if (existing.any((item) => item.source.id == source.id)) continue;
      existing.add(
        CatalogItem(
          source: source,
          sourceName: source.name,
          collection: collection,
        ),
      );
      titles.putIfAbsent(key, () => <String>[]).add(title);
    }
  }

  final result = <CatalogBucket>[];
  for (final entry in buckets.entries) {
    final names = titles[entry.key] ?? const <String>[];
    final isKeywordBucket = entry.key.startsWith('kw:');
    final first = entry.value.first;
    final String title;
    if (isKeywordBucket) {
      title = names.isEmpty ? first.collection.title : _modeTitle(names);
    } else {
      // 对不上名的榜单：标题带来源后缀，用户一眼知道这是哪家的榜。
      // 后缀用精简名，和顶上那排源 chip 同一套字（「one-酷我」→「酷我」）。
      title = bucketTitleWithSource(
        names.isEmpty ? first.collection.title : names.first,
        shortSourceName(first.sourceName),
      );
    }
    result.add(
      CatalogBucket(
        key: entry.key,
        title: title,
        items: List<CatalogItem>.unmodifiable(entry.value),
        titles: List<String>.unmodifiable(names),
      ),
    );
  }

  // 白名单桶（多家共有的主流榜）排在前面，其余按出现顺序跟在后面。
  result.sort((a, b) => _whitelistRank(a.key).compareTo(_whitelistRank(b.key)));
  return result;
}

int _whitelistRank(String key) {
  if (!key.startsWith('kw:')) return 99;
  final word = key.substring(3);
  final index = _whitelist.indexOf(word);
  return index < 0 ? 99 : index;
}

/// 把各插件的推荐分类按标题归并（「每日推荐」「每日推荐歌曲」算一类）。
List<CatalogBucket> groupTags(
  List<(MusicSource, List<SourceCollection>)> perSource,
) {
  final buckets = <String, List<CatalogItem>>{};
  final titles = <String, List<String>>{};
  final seen = <String>{};

  for (final (source, collections) in perSource) {
    for (final collection in collections) {
      final title = collection.title.trim();
      if (title.isEmpty) continue;
      if (!seen.add('${source.id}|${collection.id}')) continue;
      final key = 'tag:${_normalize(title)}';
      final existing = buckets.putIfAbsent(key, () => <CatalogItem>[]);
      if (existing.any((item) => item.source.id == source.id)) continue;
      existing.add(
        CatalogItem(
          source: source,
          sourceName: source.name,
          collection: collection,
        ),
      );
      titles.putIfAbsent(key, () => <String>[]).add(title);
    }
  }

  final result = <CatalogBucket>[];
  for (final entry in buckets.entries) {
    final names = titles[entry.key] ?? const <String>[];
    result.add(
      CatalogBucket(
        key: entry.key,
        title: names.isEmpty
            ? entry.value.first.collection.title
            : _modeTitle(names),
        items: List<CatalogItem>.unmodifiable(entry.value),
        titles: List<String>.unmodifiable(names),
      ),
    );
  }
  // 带「每日」的分类永远排第一，其余按出现顺序。
  result.sort((a, b) {
    final aDaily = a.title.contains('每日') ? 0 : 1;
    final bDaily = b.title.contains('每日') ? 0 : 1;
    return aDaily.compareTo(bDaily);
  });
  return result;
}

/// 默认榜单：优先多家共有的那一个（多家都给了同一个榜，说明它是主流榜）。
///
/// 首页「热歌榜」「新歌榜」和发现页各入口点进二级页时都要落到某个榜上，
/// 没有指定 key 时就落这里——不是「第 0 个」：桶经过排序后第 0 个往往是
/// 某个源自己独有的榜，落到那里等于换了内容。
int defaultRankIndex(List<CatalogBucket> buckets) {
  for (var i = 0; i < buckets.length; i++) {
    if (buckets[i].multi) return i;
  }
  return 0;
}

/// 默认推荐分类：带「每日」的第一个（各家都有每日推荐，落这里最稳）。
int defaultTagIndex(List<CatalogBucket> buckets) {
  for (var i = 0; i < buckets.length; i++) {
    if (buckets[i].title.contains('每日')) return i;
  }
  return 0;
}

/// 定位初始分组：命中 [key] 就用它的下标，未命中一律落回 [fallback]。
///
/// 不抛错、不写日志噪音——桶 key 由标题归一化得出，插件改写法后 key 会变，
/// 那种时候静默回到默认桶才是正确行为（用户只是看到默认榜，不是看到报错）。
int resolveBucketIndex(
  List<CatalogBucket> buckets,
  String? key,
  int fallback,
) {
  if (key == null || key.isEmpty) return fallback;
  final index = buckets.indexWhere((bucket) => bucket.key == key);
  return index < 0 ? fallback : index;
}

/// 对不上名的榜单标题：榜名 + 来源后缀。
///
/// 榜名里已经写了这家平台（「酷我综艺榜」）时，后缀只留备注（「· 念心」），
/// 不再重复一遍主名——否则会出现「酷我综艺榜 · 酷我(念心)」这种一句话说两遍。
String bucketTitleWithSource(String baseName, String shortSource) {
  final open = shortSource.indexOf('(');
  if (open < 0) {
    return baseName.contains(shortSource) ? baseName : '$baseName · $shortSource';
  }
  final main = shortSource.substring(0, open);
  final note = shortSource.substring(open + 1, shortSource.length - 1);
  if (!baseName.contains(main)) return '$baseName · $shortSource';
  return note.isEmpty ? baseName : '$baseName · $note';
}

/// 同一张榜有 N 家各给一份时，进来该落在哪一家。
///
/// 参数是桶内各家的来源 id（顺序即 [CatalogBucket.items] 的顺序），
/// 返回下标。规则：用户在哪家就落哪家；那家没给这张榜就退回第一家。
///
/// 背景（2026-12-31）：发现页顶上选了酷狗、点「热歌榜」进去却还是酷我，
/// 用户那次选择等于白点。这个下标以前硬写 0，等于「永远第一家的榜」。
int resolveSourceIndex(List<String> sourceIds, String? preferredId) {
  if (sourceIds.isEmpty) return 0;
  if (preferredId == null || preferredId.isEmpty) return 0;
  final index = sourceIds.indexOf(preferredId);
  return index < 0 ? 0 : index;
}

/// 跨音源去重推荐歌单：同一张歌单在两家都有时只留优先级高的那份。
///
/// 判定用「封面地址」优先，没有封面就退回归一化标题；仅凭标题会把
/// 「华语流行」这种通用名误判成同一张。
List<CatalogItem> dedupeSheets(List<CatalogItem> items) {
  final byCover = <String>{};
  final byTitle = <String>{};
  final result = <CatalogItem>[];
  for (final item in items) {
    final cover = item.collection.coverUrl?.trim();
    if (cover != null && cover.isNotEmpty) {
      if (!byCover.add(cover)) continue;
    } else {
      if (!byTitle.add(_normalize(item.collection.title))) continue;
    }
    result.add(item);
  }
  return result;
}

/// 聚合结果的短期缓存。
///
/// 首屏要并发问七家插件，来回切 tab 每次都重问既慢又容易撞上插件侧的
/// 取链限流，所以同一份榜单分类结果在 30 分钟内直接复用。
class CatalogCache {
  CatalogCache._();

  static Duration ttl = const Duration(minutes: 30);

  static final Map<String, (Object, DateTime)> _entries =
      <String, (Object, DateTime)>{};

  static T? read<T extends Object>(String key) {
    final entry = _entries[key];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.$2) > ttl) {
      _entries.remove(key);
      return null;
    }
    final value = entry.$1;
    return value is T ? value : null;
  }

  static void write(String key, Object value) {
    _entries[key] = (value, DateTime.now());
  }

  static void clear() => _entries.clear();
}
