import 'package:flutter/material.dart';

/// 内容区二级页路由：标题交给外壳顶栏（「← 标题」）。
///
/// 外壳在内容区挂了自己的内层 Navigator（见 docs/information-architecture.md §2.5），
/// 二级页只占展示区，导航栏 / 顶栏 / 播放条常驻。顶栏的标题不是页面自己画的，
/// 而是内层路由的 [RouteSettings.name]——所以凡是进内层的 push 都必须带上真实标题，
/// 否则顶栏只能兜底显示「返回」。
///
/// 用法：
/// ```dart
/// Navigator.of(context).push(
///   contentRoute(title: '每日推荐', builder: (_) => SourceCatalogPage(...)),
/// );
/// ```
Route<T> contentRoute<T>({
  required String title,
  required WidgetBuilder builder,
}) {
  return MaterialPageRoute<T>(
    settings: RouteSettings(name: title),
    builder: builder,
  );
}
