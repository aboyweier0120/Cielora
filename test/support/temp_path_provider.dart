import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// 单元测试里的 path_provider 替身。
///
/// `flutter test` 没有插件宿主，真机上的 `getApplicationDocumentsDirectory`
/// 一律抛 `MissingPluginException`，于是下载索引、缓存目录、封面落盘这些
/// 用例在纯 Dart 环境里必然失败——这是测试环境缺口，不是产品回归。
/// 用临时目录顶上去，行为与真机一致，且用完即删。
class TempPathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  TempPathProvider(this.root);

  final Directory root;

  Directory _sub(String name) =>
      Directory('${root.path}${Platform.pathSeparator}$name')
        ..createSync(recursive: true);

  @override
  Future<String?> getTemporaryPath() async => _sub('tmp').path;

  @override
  Future<String?> getApplicationSupportPath() async => _sub('support').path;

  @override
  Future<String?> getApplicationDocumentsPath() async => _sub('docs').path;

  @override
  Future<String?> getApplicationCachePath() async => _sub('cache').path;

  @override
  Future<String?> getDownloadsPath() async => _sub('downloads').path;

  @override
  Future<String?> getExternalStoragePath() async => _sub('external').path;

  @override
  Future<List<String>?> getExternalCachePaths() async => [
    _sub('external_cache').path,
  ];

  @override
  Future<List<String>?> getExternalStoragePaths({
    StorageDirectory? type,
  }) async => [_sub('external').path];
}

/// 装好临时目录版 path_provider，返回根目录；测试结束自动删除。
///
/// 在 `setUp` 里调用：
/// ```dart
/// late Directory root;
/// setUp(() => root = installTempPathProvider());
/// ```
Directory installTempPathProvider() {
  final root = Directory.systemTemp.createTempSync('cielora_test_');
  PathProviderPlatform.instance = TempPathProvider(root);
  addTearDown(() {
    if (root.existsSync()) {
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows 上偶发文件占用，临时目录留着也不影响断言。
      }
    }
  });
  return root;
}
