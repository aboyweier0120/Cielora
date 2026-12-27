// 能力探针：看单个真实插件到底实现了哪些方法（榜单/歌单/歌手/专辑/推荐），
// 并对每个方法做一次试跑，用来确认 M1-4 要接的接口是否有真实数据。
//
// 用法：
//   $env:LIBQUICKJSC_TEST_PATH='...quickjs_c_bridge_plugin.dll'
//   $env:SONORA_PROBE_PLUGIN='D:\dev\cielora-probe\qs.js'
//   flutter test test/real_plugin_capability_probe_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cielora/sources/musicfree/musicfree_source.dart';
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

  test('插件能力探针', () async {
    final script = File(pluginPath).readAsStringSync();
    final tempDir = await Directory.systemTemp.createTemp('cielora_cap_');
    final source = MusicFreeSource(
      manifest: PluginManifest.forMusicFreeScript(
        id: 'mf_cap',
        name: 'cap',
        script: script,
      ),
      script: script,
      storageRoot: tempDir.path,
      onLog: (level, message) {
        if (level == 'error' || level == 'warn') {
          // ignore: avoid_print
          print('CAP LOG [$level] $_flat(message)');
        }
      },
    );
    await source.init();
    // ignore: avoid_print
    print('CAP 插件 ${source.name} platform=${source.platformRaw} v=${source.version}');

    final keys = await source.probeExports();
    // ignore: avoid_print
    print('CAP 导出方法 ${keys.join(", ")}');

    Future<String> run(String label, String body) async {
      final text = await source.evalProbeAsync(body);
      // ignore: avoid_print
      print('CAP $label => ${_flat(text)}');
      return text;
    }

    final topLists = await run(
      'getTopLists',
      'return await __pluginExports.getTopLists();',
    );
    final firstTop = _firstIdFromTopLists(topLists);
    if (firstTop != null) {
      await run(
        'getTopListDetail',
        'return await __pluginExports.getTopListDetail(${jsonEncode(firstTop)});',
      );
    }

    await run(
      'getRecommendSheetTags',
      'return await __pluginExports.getRecommendSheetTags();',
    );

    final artistSearch = await run(
      'search(歌手)',
      'return await __pluginExports.search(${jsonEncode('周杰伦')}, 1, "artist");',
    );
    final artistId = _firstItemId(artistSearch);
    if (artistId != null) {
      await run(
        'getArtistWorks',
        'return await __pluginExports.getArtistWorks({"platform":"汽水","id":${jsonEncode(artistId)}}, "music", 1);',
      );
    }

    final sheetSearch = await run(
      'search(歌单)',
      'return await __pluginExports.search(${jsonEncode('周杰伦')}, 1, "sheet");',
    );
    final sheetId = _firstItemId(sheetSearch);
    if (sheetId != null) {
      await run(
        'getMusicSheetInfo',
        'return await __pluginExports.getMusicSheetInfo({"platform":"汽水","id":${jsonEncode(sheetId)}}, 1);',
      );
    }

    final albumSearch = await run(
      'search(专辑)',
      'return await __pluginExports.search(${jsonEncode('周杰伦')}, 1, "album");',
    );
    final albumId = _firstItemId(albumSearch);
    if (albumId != null) {
      await run(
        'getAlbumInfo',
        'return await __pluginExports.getAlbumInfo({"platform":"汽水","id":${jsonEncode(albumId)}});',
      );
    }

    // 最后确认「能搜能播」：搜音乐 → 取址 → 用 Range 请求打一下 CDN
    final musicSearch = await run(
      'search(音乐)',
      'return await __pluginExports.search(${jsonEncode('晴天')}, 1, "music");',
    );
    final firstMusic = _firstMusic(musicSearch);
    if (firstMusic != null) {
      final media = await run(
        'getMediaSource',
        'return await __pluginExports.getMediaSource(${jsonEncode(firstMusic)}, "standard");',
      );
      final url = _urlOf(media);
      if (url != null) {
        // ignore: avoid_print
        print('CAP 实际拉流 ${await _probeAudio(url)}');
      }
    }

    await source.dispose();
    tempDir.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 8)));
}

Future<String> _probeAudio(String url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final uri = Uri.parse(url);
    final req = await client.getUrl(uri);
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-2047');
    final resp = await req.close();
    final bytes = await resp.fold<int>(0, (sum, chunk) => sum + chunk.length);
    return 'status=${resp.statusCode} type=${resp.headers.contentType} '
        'bytes=${bytes} len=${resp.headers.contentLength}';
  } catch (error) {
    return '拉流失败: $error';
  } finally {
    client.close(force: true);
  }
}

Map<String, Object?>? _firstMusic(String json) {
  if (json.isEmpty || json.startsWith('ERR') || json == 'TIMEOUT') return null;
  try {
    final data = jsonDecode(json);
    if (data is Map) {
      final inner = data['data'];
      if (inner is List && inner.isNotEmpty && inner.first is Map) {
        return Map<String, Object?>.from(inner.first as Map);
      }
    }
  } catch (_) {}
  return null;
}

String? _urlOf(String json) {
  if (json.isEmpty || json.startsWith('ERR') || json == 'TIMEOUT') return null;
  try {
    final data = jsonDecode(json);
    if (data is Map && data['url'] is String) return data['url'] as String;
  } catch (_) {}
  return null;
}

String _flat(String text) {
  final one = text.replaceAll('\n', ' ⏎ ').replaceAll(RegExp(r'\s+'), ' ');
  return one.length > 300 ? one.substring(0, 300) : one;
}

String? _firstIdFromTopLists(String json) {
  if (json.isEmpty || json == 'null' || json.startsWith('ERR') || json == 'TIMEOUT') {
    return null;
  }
  try {
    final data = jsonDecode(json);
    if (data is! List || data.isEmpty) return null;
    final group = data.first;
    if (group is! Map) return null;
    final list = group['data'];
    if (list is List && list.isNotEmpty) {
      final item = list.first;
      if (item is Map && item['id'] != null) return '${item['id']}';
    }
  } catch (_) {}
  return null;
}

String? _firstItemId(String json) {
  if (json.isEmpty || json == 'null' || json.startsWith('ERR') || json == 'TIMEOUT') {
    return null;
  }
  try {
    final data = jsonDecode(json);
    if (data is Map) {
      final inner = data['data'];
      if (inner is List && inner.isNotEmpty) {
        final item = inner.first;
        if (item is Map && item['id'] != null) return '${item['id']}';
      }
    }
  } catch (_) {}
  return null;
}
