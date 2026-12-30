// 播放历史写入成本探针（手工跑，不进 CI）：
//   dart run tool/history_cost_probe.dart
//
// 为什么需要它：`PlaybackHistoryService.record()` 每切一首歌都做
// 「整份 decode → 去重 → insert → 整份 encode → 覆写整个 prefs key」。
// Q1（2026-12-30）把上限定到 1000 的前提是"写入不超过 16ms"，
// 而 1000 条 Song.toCache 里带 coverUrl / artists[].avatarUrl 两条长 URL，
// 体积约 450–600KB；Windows 上 shared_preferences 落盘是**整个 prefs 文件重写**，
// 所以真实成本 = 大 JSON 编码 + 大文件写盘，必须实测而不是估算。
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  // 用法：dart run tool/history_cost_probe.dart [条目数]
  // 默认 1000（Q1 候选上限）；退回候选时再跑一次 500 作对比。
  final entries = args.isEmpty ? 1000 : (int.tryParse(args.first) ?? 1000);
  final song = <String, dynamic>{
    'id': '2400000000',
    'hash': 'ABCDEF0123456789ABCDEF0123456789',
    'title': '一首标题不算短的歌名，用来撑到真实长度',
    'artist': '群星 / 某位歌手 / 另一位',
    'album': '一张专辑的名字',
    'durationMs': 253000,
    'coverUrl':
        'https://p1.music.126.net/xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx/'
            '?param=500y500',
    'source': 'kugou',
    'artists': [
      {
        'id': '1000001',
        'name': '某位歌手',
        'avatarUrl':
            'https://p1.music.126.net/yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy/'
                '?param=200y200',
      },
      {
        'id': '1000002',
        'name': '另一位',
        'avatarUrl':
            'https://p1.music.126.net/zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz/'
                '?param=200y200',
      },
    ],
  };

  final list = <Map<String, dynamic>>[
    for (var i = 0; i < entries; i++)
      <String, dynamic>{...song, 'hash': '${song['hash']}$i'},
  ];

  // ① 编码成本
  final encodeSamples = <int>[];
  String encoded = '';
  for (var i = 0; i < 30; i++) {
    final sw = Stopwatch()..start();
    encoded = jsonEncode(list);
    sw.stop();
    encodeSamples.add(sw.elapsedMicroseconds);
  }

  // ② 解码成本（record() 每次都要整份 decode 一遍旧历史）
  final decodeSamples = <int>[];
  for (var i = 0; i < 30; i++) {
    final sw = Stopwatch()..start();
    final decoded = jsonDecode(encoded) as List;
    sw.stop();
    decodeSamples.add(sw.elapsedMicroseconds);
    if (decoded.length != entries) stderr.writeln('解码条数异常');
  }

  // ③ 覆写成本：先按历史 payload 大小写一个文件，再按 prefs 整文件大小写一次
  final dir = Directory.systemTemp.createTempSync('cielora_cost_');
  final historyFile = File('${dir.path}${Platform.pathSeparator}history.json');
  final prefsSize = _realPrefsSize();
  final prefsPayload = 'x' * prefsSize;

  final historyWrite = <int>[];
  for (var i = 0; i < 30; i++) {
    final sw = Stopwatch()..start();
    historyFile.writeAsStringSync(encoded, flush: true);
    sw.stop();
    historyWrite.add(sw.elapsedMicroseconds);
  }

  final prefsWrite = <int>[];
  if (prefsSize > 0) {
    final prefsFile = File('${dir.path}${Platform.pathSeparator}prefs.json');
    for (var i = 0; i < 30; i++) {
      final sw = Stopwatch()..start();
      prefsFile.writeAsStringSync(prefsPayload, flush: true);
      sw.stop();
      prefsWrite.add(sw.elapsedMicroseconds);
    }
  }
  dir.deleteSync(recursive: true);

  void report(String name, List<int> samples, {int? extra}) {
    if (samples.isEmpty) return;
    final sorted = List<int>.of(samples)..sort();
    final median = sorted[sorted.length ~/ 2];
    final p95 = sorted[(sorted.length * 0.95).floor().clamp(0, sorted.length - 1)];
    stdout.writeln(
      '$name: median=${median}us p95=${p95}us max=${sorted.last}us'
      '${extra == null ? '' : ' (+$extra)'}',
    );
  }

  stdout.writeln('entries=$entries payloadBytes=${utf8.encode(encoded).length}');
  report('encode', encodeSamples);
  report('decode', decodeSamples);
  report('write history payload', historyWrite);
  if (prefsWrite.isNotEmpty) {
    stdout.writeln('real prefs file bytes=$prefsSize');
    report('write whole prefs file', prefsWrite);
  }

  // 合成：record() 的真实耗时 ≈ decode + encode + 整 prefs 文件重写
  final estimate = _median(decodeSamples) +
      _median(encodeSamples) +
      (prefsWrite.isEmpty ? _median(historyWrite) : _median(prefsWrite));
  stdout.writeln('estimated record() total ≈ ${estimate}us '
      '(${(estimate / 1000).toStringAsFixed(2)}ms)');
  stdout.writeln(estimate > 16000 ? '结论：>16ms，应退回 500' : '结论：≤16ms，可保留 1000');
}

int _median(List<int> samples) =>
    (List<int>.of(samples)..sort())[samples.length ~/ 2];

/// 现役数据目录里 shared_preferences.json 的真实大小（拿不到就返回 0）。
int _realPrefsSize() {
  final appData = Platform.environment['APPDATA'];
  if (appData == null) return 0;
  final candidates = <String>[
    '$appData\\io.github.aboyweier0120\\Cielora\\shared_preferences.json',
    '$appData\\io.github.xweier\\Cielora\\shared_preferences.json',
  ];
  for (final path in candidates) {
    final file = File(path);
    if (file.existsSync()) return file.lengthSync();
  }
  return 0;
}
