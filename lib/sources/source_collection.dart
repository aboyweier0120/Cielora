/// 榜单 / 歌单 / 专辑 / 歌手这类「曲目集合」的统一模型。
///
/// 这些集合由插件返回，宿主只负责展示与把集合对象原样回传给插件取详情——
/// 各插件的额外字段千奇百怪，自己重新拼必然出错，所以 [raw] 必须保留。
library;

/// 一个集合条目（一个榜单、一个歌单、一张专辑或一位歌手）。
class SourceCollection {
  const SourceCollection({
    required this.id,
    required this.title,
    required this.kind,
    this.sourceId,
    this.description,
    this.coverUrl,
    this.subtitle,
    this.raw = const <String, dynamic>{},
  });

  final String id;
  final String title;

  /// 这个集合来自哪个插件（取详情时按它派发）。
  final String? sourceId;

  final SourceCollectionKind kind;
  final String? description;
  final String? coverUrl;

  /// 副标题：歌手名、歌曲数量、更新时间之类，插件给什么就显示什么。
  final String? subtitle;

  /// 插件返回的原始对象，取详情时原样回传。
  final Map<String, dynamic> raw;

  SourceCollection copyWith({String? sourceId}) => SourceCollection(
    id: id,
    title: title,
    kind: kind,
    sourceId: sourceId ?? this.sourceId,
    description: description,
    coverUrl: coverUrl,
    subtitle: subtitle,
    raw: raw,
  );

  static Map<String, dynamic>? asMap(Object? raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return null;
  }
}

/// 集合种类，决定取详情时调哪个插件方法。
enum SourceCollectionKind {
  /// 榜单（getTopListDetail）。
  topList('榜单'),

  /// 歌单（getMusicSheetInfo / getPlaylistInfo）。
  sheet('歌单'),

  /// 专辑（getAlbumInfo）。
  album('专辑'),

  /// 歌手（getArtistWorks）。
  artist('歌手'),

  /// 推荐标签（本身不带曲目，用来取推荐歌单）。
  tag('推荐分类');

  const SourceCollectionKind(this.label);

  final String label;
}

/// 一组集合条目，对应插件返回的 `[{title, data: [...]}]` 结构。
class SourceCollectionGroup {
  const SourceCollectionGroup({required this.title, required this.items});

  final String title;
  final List<SourceCollection> items;

  bool get isEmpty => items.isEmpty;
}
