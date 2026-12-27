// 跨平台兜底探针：复现「网易云曲子取链失败」的真实场景，验证能否自动
// 换到别的平台的源把同一首歌播起来。
//
// 用法（PowerShell）：
//   $env:LIBQUICKJSC_TEST_PATH='...\quickjs_c_bridge_plugin.dll'
//   $env:SONORA_PROBE_DIR='D:\dev\cielora-probe'      # 里面有 wy.js / qs.js
//   $env:SONORA_PROBE_QUERY='独家记忆'
//   flutter test test/real_cross_platform_probe_test.dart
//
// 不是回归测试，只在显式设置环境变量时执行。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:cielora/sources/plugin_manifest.dart';
import 'package:cielora/sources/source_manager.dart';
import 'package:cielora/sources/source_store.dart';
import 'package:cielora/sources/track_ref.dart';

void main() {
  final dirPath = Platform.environment['SONORA_PROBE_DIR'];
  final dllPath = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  if (dirPath == null || dirPath.isEmpty || !Directory(dirPath).existsSync()) {
    return;
  }
  if (dllPath == null || dllPath.isEmpty || !File(dllPath).existsSync()) {
    return;
  }
  final query = Platform.environment['SONORA_PROBE_QUERY'] ?? '独家记忆';
  final fromSource = Platform.environment['SONORA_PROBE_FROM'] ?? 'wy';

  test('跨平台兜底探针', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = await SourceStore.open();
    final tempDir = await Directory.systemTemp.createTemp('cielora_xprobe_');

    for (final name in <String>['wy', 'qs']) {
      final file = File('$dirPath/$name.js');
      if (!file.existsSync()) continue;
      final script = file.readAsStringSync();
      await store.importManifest(
        PluginManifest.forMusicFreeScript(
          id: 'mf_$name',
          name: name,
          script: script,
        ),
      );
    }

    final logs = <String>[];
    final manager = SourceManager(
      store: store,
      pluginStorageRoot: tempDir.path,
      onLog: (level, message) {
        if (logs.length < 40) logs.add('[$level] $message');
      },
    );
    await manager.reload();
    // ignore: avoid_print
    print('XPROBE 已装载 ${manager.sources.length} 个源');

    final result = await manager.search(query);
    // ignore: avoid_print
    print('XPROBE 搜索「$query」共 ${result.tracks.length} 条');

    TrackRef? picked;
    final wantArtist = Platform.environment['SONORA_PROBE_ARTIST'] ?? '';
    final wantTitle = Platform.environment['SONORA_PROBE_TITLE'] ?? '';
    for (final track in result.tracks) {
      if (track.sourceId != 'mf_$fromSource') continue;
      if (wantTitle.isNotEmpty && !track.title.contains(wantTitle)) continue;
      if (wantArtist.isNotEmpty && !track.artist.contains(wantArtist)) continue;
      picked = track;
      break;
    }
    if (picked == null) {
      for (final track in result.tracks) {
        // ignore: avoid_print
        print('XPROBE 候选: ${track.platform.key} ${track.title}/${track.artist} '
            '@${track.sourceId}');
      }
      fail('没有拿到 mf_$fromSource 的曲目');
    }
    // ignore: avoid_print
    print('XPROBE 起点: ${picked!.platform.key} ${picked!.title}/${picked!.artist} '
        '@${picked!.sourceId} fp=${picked!.fingerprint}');

    final started = DateTime.now();
    try {
      final resolved = await manager.resolve(picked!);
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      final head = resolved.url.length > 80
          ? resolved.url.substring(0, 80)
          : resolved.url;
      // ignore: avoid_print
      print('XPROBE RESULT ok ${resolved.quality.key} ${elapsed}ms $head');
    } catch (error) {
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      // ignore: avoid_print
      print('XPROBE RESULT fail ${elapsed}ms $error');
    }
    for (final log in logs) {
      // ignore: avoid_print
      print('    LOG $log');
    }

    await manager.disposeAll();
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  }, timeout: const Timeout(Duration(minutes: 5)));
}
