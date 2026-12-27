// 真实插件批量探针：把一个目录下的所有 MusicFree .js 插件轮流跑一遍，
// 输出「能不能搜索 / 能不能取到播放地址 / 能不能取歌词」，用于挑出可用的协议范本。
//
// 用法（PowerShell）：
//   $env:LIBQUICKJSC_TEST_PATH='D:\dev\Cielora\build\windows\x64\runner\Release\quickjs_c_bridge_plugin.dll'
//   $env:SONORA_PROBE_DIR='D:\dev\cielora-probe'
//   $env:SONORA_PROBE_QUERY='晴天'
//   flutter test test/real_plugin_batch_probe_test.dart
//
// 不是回归测试，只在显式设置 SONORA_PROBE_DIR 时执行。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
import 'package:cielora/sources/plugin_manifest.dart';

void main() {
  final dirPath = Platform.environment['SONORA_PROBE_DIR'];
  final dllPath = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  if (dirPath == null || dirPath.isEmpty || !Directory(dirPath).existsSync()) {
    return;
  }
  if (dllPath == null || dllPath.isEmpty || !File(dllPath).existsSync()) {
    return;
  }
  final query = Platform.environment['SONORA_PROBE_QUERY'] ?? '晴天';
  final only = Platform.environment['SONORA_PROBE_ONLY'];

  final files = Directory(dirPath)
      .listSync()
      .whereType<File>()
      .where((f) => f.path.toLowerCase().endsWith('.js'))
      .where((f) => only == null || only.isEmpty
          ? true
          : f.path.toLowerCase().endsWith('${only.toLowerCase()}.js'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  test('批量真实插件探针', () async {
    final summary = <String>[];
    for (final file in files) {
      final name = file.uri.pathSegments.last;
      final script = file.readAsStringSync();
      final tempDir = await Directory.systemTemp.createTemp('cielora_probe_');
      final logs = <String>[];
      final source = MusicFreeSource(
        manifest: PluginManifest.forMusicFreeScript(
          id: 'mf_${name.replaceAll('.js', '')}',
          name: name,
          script: script,
        ),
        script: script,
        storageRoot: tempDir.path,
        onLog: (level, message) {
          if (logs.length < 120) logs.add('[$level] $message');
        },
      );

      var initState = 'fail';
      var searchState = '-';
      var resolveState = '-';
      var lyricState = '-';
      var detail = '';

      try {
        await source.init();
        initState = 'ok(${source.platformRaw})';
        final platform = source.platforms.first;
        try {
          final result = await source.search(platform, query);
          searchState = 'ok(${result.tracks.length})';
          if (result.tracks.isNotEmpty) {
            final first = result.tracks.first;
            try {
              final resolved = await source.resolve(
                first.platform,
                first,
                first.bestQuality ?? first.qualities.last,
              );
              final head = resolved.url.length > 60
                  ? resolved.url.substring(0, 60)
                  : resolved.url;
              resolveState = 'ok(${resolved.quality.key})';
              detail = '$head | ${first.title}/${first.artist}';
            } catch (error) {
              resolveState = 'fail';
              detail = _oneLine('$error');
            }
            try {
              final lyric = await source.lyric(first.platform, first);
              lyricState = lyric?.lrc == null ? 'empty' : 'ok(${lyric!.lrc!.length})';
            } catch (error) {
              lyricState = 'fail';
            }
          }
        } catch (error) {
          searchState = 'fail';
          detail = _oneLine('$error');
        }
      } catch (error) {
        detail = _oneLine('$error');
      }

      final line = 'PROBE ${name.padRight(10)} init=$initState search=$searchState '
          'resolve=$resolveState lyric=$lyricState $detail';
      summary.add(line);
      // ignore: avoid_print
      print(line);
      for (final log in logs) {
        // ignore: avoid_print
        print('    LOG $log');
      }
      await source.dispose();
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
    // ignore: avoid_print
    print('PROBE 汇总 ${summary.length} 个插件');
  }, timeout: const Timeout(Duration(minutes: 8)));
}

String _oneLine(String text) {
  final flat = text.replaceAll('\n', ' ⏎ ').replaceAll(RegExp(r'\s+'), ' ');
  return flat.length > 220 ? flat.substring(0, 220) : flat;
}
