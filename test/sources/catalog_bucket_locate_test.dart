import 'package:cielora/sources/catalog_aggregator.dart';
import 'package:flutter_test/flutter_test.dart';

/// 二级页「初始分组定位」的纯函数守门（2026-12-31）。
///
/// 背景：首页热歌榜/新歌榜 + 发现页四个榜单入口一共 6 个口子，只传 tab
/// 的话全部落在同一屏同一个默认桶上。定位逻辑放在这里而不是藏在
/// State 私有字段里，是为了能直接断言「命中」与「未命中」两条路径：
/// 未命中必须回到默认桶（多源共有的那个），**不能回到第 0 个**——
/// 桶按白名单排序后第 0 个往往是某个源独有的榜，回去就等于换了内容。
CatalogBucket _bucket(String key, String title) =>
    CatalogBucket(key: key, title: title, items: const [], titles: const []);

void main() {
  final buckets = <CatalogBucket>[
    _bucket('kw:热歌', '热歌榜'),
    _bucket('kw:新歌', '新歌榜'),
    _bucket('kw:飙升', '飙升榜'),
  ];

  test('initialRankKey 命中时定位到那个桶', () {
    expect(resolveBucketIndex(buckets, 'kw:热歌', 0), 0);
    expect(resolveBucketIndex(buckets, 'kw:新歌', 0), 1);
    expect(resolveBucketIndex(buckets, 'kw:飙升', 0), 2);
  });

  test('initialRankKey 未命中时回落到默认桶，不回到第 0 个', () {
    // 默认桶是「多源共有的那个」，这里用 fallback=2 模拟它不是第 0 个
    expect(resolveBucketIndex(buckets, 'raw:某源独有榜@x', 2), 2);
    expect(resolveBucketIndex(buckets, null, 2), 2);
    expect(resolveBucketIndex(buckets, '', 2), 2);
  });

  test('空桶列表与异常下标都不越界', () {
    expect(resolveBucketIndex(const <CatalogBucket>[], 'kw:热歌', 0), 0);
    expect(resolveBucketIndex(buckets, 'kw:热歌', 99), 0);
  });

  test('defaultTagIndex 优先带「每日」的分类', () {
    final withDaily = <CatalogBucket>[
      _bucket('tag:推荐歌单', '推荐歌单'),
      _bucket('tag:每日推荐', '每日推荐'),
    ];
    expect(defaultTagIndex(withDaily), 1);

    final noDaily = <CatalogBucket>[
      _bucket('tag:推荐歌单', '推荐歌单'),
      _bucket('tag:精选歌单', '精选歌单'),
    ];
    expect(defaultTagIndex(noDaily), 0);
    expect(defaultTagIndex(const <CatalogBucket>[]), 0);
  });

  test('defaultRankIndex 没有多源共有的桶时退回第一个', () {
    // items 为空的桶 multi 恒为 false，等价于「每家各给各的榜」
    expect(defaultRankIndex(buckets), 0);
    expect(defaultRankIndex(const <CatalogBucket>[]), 0);
  });
}
