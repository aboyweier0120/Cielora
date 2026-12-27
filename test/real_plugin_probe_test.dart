// 真实插件探针：把指定 .js 插件跑进 Cielora 的插件运行时，逐步暴露缺口。
//
// 用法（PowerShell）：
//   $env:LIBQUICKJSC_TEST_PATH='D:\dev\Cielora\build\windows\x64\runner\Release\quickjs_c_bridge_plugin.dll'
//   $env:SONORA_PROBE_PLUGIN='D:\dev\cielora-probe\wy.js'
//   $env:SONORA_PROBE_QUERY='晴天'
//   flutter test test/real_plugin_probe_test.dart
//
// 这不是回归测试，只在显式设置 SONORA_PROBE_PLUGIN 时执行。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/music_source.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/platform_keys.dart';
import 'package:cielora/sources/plugin_manifest.dart';

void main() {
  final pluginPath = Platform.environment['SONORA_PROBE_PLUGIN'];
  final dllPath = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  if (pluginPath == null || pluginPath.isEmpty || !File(pluginPath).existsSync()) {
    return;
  }
  if (dllPath == null || dllPath.isEmpty || !File(dllPath).existsSync()) {
    return;
  }

  final query = Platform.environment['SONORA_PROBE_QUERY'] ?? '晴天';

  test('真实插件探针', () async {
    final script = File(pluginPath).readAsStringSync();
    // ignore: avoid_print
    print('PROBE 插件大小 ${script.length} 字符');

    final tempDir = await Directory.systemTemp.createTemp('cielora_probe_');
    final logs = <String>[];
    final source = MusicFreeSource(
      manifest: PluginManifest.forMusicFreeScript(
        id: 'mf_probe',
        name: 'probe',
        script: script,
      ),
      script: script,
      storageRoot: tempDir.path,
      onLog: (level, message) {
        if (logs.length < 40) logs.add('[$level] $message');
        // ignore: avoid_print
        print('PROBE LOG [$level] $message');
      },
    );

    try {
      await source.init();
      // ignore: avoid_print
      print('PROBE 初始化成功 platform=${source.platformRaw} name=${source.name} '
          'version=${source.version} author=${source.author}');
    } catch (error) {
      // ignore: avoid_print
      print('PROBE 初始化失败: $error');
      for (final line in logs) {
        // ignore: avoid_print
        print('PROBE LOG $line');
      }
      await source.dispose();
      tempDir.deleteSync(recursive: true);
      fail('init failed: $error');
      return;
    }

    final platform = source.platforms.first;
    try {
      final result = await source.search(platform, query);
      // ignore: avoid_print
      print('PROBE 搜索命中 ${result.tracks.length} 条 hasMore=${result.hasMore}');
      for (final track in result.tracks.take(3)) {
        // ignore: avoid_print
        print('PROBE   ${track.title} - ${track.artist} '
            'id=${track.songId} platform=${track.platform.key}');
      }
      if (result.tracks.isNotEmpty) {
        final first = result.tracks.first;
        try {
          final resolved = await source.resolve(
            first.platform,
            first,
            first.bestQuality ?? Quality.q320,
          );
          final head = resolved.url.length > 120
              ? resolved.url.substring(0, 120)
              : resolved.url;
          // ignore: avoid_print
          print('PROBE 取链成功 quality=${resolved.quality.key} '
              'headers=${resolved.headers.keys.toList()} url=$head');
        } catch (error) {
          // ignore: avoid_print
          print('PROBE 取链失败: $error');
        }
        try {
          final lyric = await source.lyric(PlatformKey.wy, first);
          // ignore: avoid_print
          print('PROBE 歌词 ${lyric == null ? '空' : '长度 ${lyric.lrc?.length ?? 0}'}');
        } catch (error) {
          // ignore: avoid_print
          print('PROBE 歌词失败: $error');
        }
      }
    } catch (error) {
      // ignore: avoid_print
      print('PROBE 搜索失败: $error');
    }

    for (final line in logs) {
      // ignore: avoid_print
      print('PROBE LOG $line');
    }
    await source.dispose();
    tempDir.deleteSync(recursive: true);
  });
}
