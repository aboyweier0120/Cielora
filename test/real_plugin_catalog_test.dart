// M1-4 实测：用真实 MusicFree 插件跑一遍「榜单 / 每日推荐 / 歌单」链路，
// 确认宿主侧的集合类接口能拿到真实数据（而不是空壳）。
//
// 用法：
//   $env:LIBQUICKJSC_TEST_PATH='...quickjs_c_bridge_plugin.dll'
//   $env:SONORA_PROBE_PLUGIN='D:\dev\cielora-probe\qs.js'
//   flutter test test/real_plugin_catalog_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/plugin_manifest.dart';
import 'package:cielora/sources/source_collection.dart';

void main() {
  final pluginPath = Platform.environment['SONORA_PROBE_PLUGIN'];
  final dllPath = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  if (pluginPath == null || pluginPath.isEmpty || !File(pluginPath).existsSync()) {
    return;
  }
  if (dllPath == null || dllPath.isEmpty || !File(dllPath).existsSync()) {
    return;
  }

  test('集合类链路实测', () async {
    final script = File(pluginPath).readAsStringSync();
    final tempDir = await Directory.systemTemp.createTemp('cielora_catalog_');
    final source = MusicFreeSource(
      manifest: PluginManifest.forMusicFreeScript(
        id: 'mf_catalog',
        name: 'catalog',
        script: script,
      ),
      script: script,
      storageRoot: tempDir.path,
      onLog: (level, message) {
        if (level == 'error') {
          // ignore: avoid_print
          print('CAT LOG [$level] $message');
        }
      },
    );
    await source.init();
    // ignore: avoid_print
    print('CAT 插件 ${source.name} supportsTopLists=${source.supportsTopLists} '
        'supportsRecommend=${source.supportsRecommendSheets}');

    // 1) 榜单列表
    final groups = await source.topLists();
    // ignore: avoid_print
    print('CAT 榜单分组 ${groups.length} 个');
    for (final group in groups) {
      // ignore: avoid_print
      print('CAT   组「${group.title}」${group.items.length} 个：'
          '${group.items.take(4).map((e) => e.title).join("/")}');
    }

    // 2) 第一个榜单的详情
    final firstGroup = groups.firstWhere(
      (g) => g.items.isNotEmpty,
      orElse: () => const SourceCollectionGroup(title: '', items: <SourceCollection>[]),
    );
    if (firstGroup.items.isNotEmpty) {
      final top = firstGroup.items.first;
      final page = await source.topListDetail(top);
      // ignore: avoid_print
      print('CAT 榜单详情「${top.title}」曲目 ${page?.tracks.length ?? -1} 首 '
          'hasMore=${page?.hasMore}');
      for (final track in (page?.tracks ?? const []).take(3)) {
        // ignore: avoid_print
        print('CAT     ${track.title} - ${track.artist} id=${track.songId}');
      }
    }

    // 3) 推荐分类（每日推荐）
    final tags = await source.recommendSheetTags();
    // ignore: avoid_print
    print('CAT 推荐分类 ${tags.length} 组');
    for (final group in tags) {
      // ignore: avoid_print
      print('CAT   「${group.title}」${group.items.map((e) => '${e.title}(${e.id})').join(", ")}');
    }
    SourceCollection? daily;
    for (final group in tags) {
      for (final item in group.items) {
        if (item.title.contains('每日')) daily = item;
      }
    }
    if (daily != null) {
      final sheets = await source.recommendSheets(daily);
      // ignore: avoid_print
      print('CAT 每日推荐歌单 ${sheets.length} 个：'
          '${sheets.take(3).map((e) => e.title).join("/")}');
      if (sheets.isNotEmpty) {
        final page = await source.sheetInfo(sheets.first);
        // ignore: avoid_print
        print('CAT 推荐歌单详情「${sheets.first.title}」曲目 ${page?.tracks.length ?? -1} 首');
        for (final track in (page?.tracks ?? const []).take(3)) {
          // ignore: avoid_print
          print('CAT     ${track.title} - ${track.artist} id=${track.songId}');
        }
      }
    }

    await source.dispose();
    tempDir.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 6)));
}
