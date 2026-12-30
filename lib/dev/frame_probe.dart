// 帧耗时探针（仅诊断构建开启，正式包不写文件、不注册回调）。
//
// 用法：`flutter build windows --release --dart-define=FRAME_PROBE=true`
// 产物启动后，屏幕上每次导航/进页都会把逐帧的 build / raster 耗时追加写入
// `frame_probe.log`（仓库根目录）。用 `--dart-define` 不带这个键构建时，
// const bool.fromEnvironment 为 false，整段逻辑被 tree-shake 掉。
import 'dart:io';

import 'package:flutter/scheduler.dart';

const bool frameProbeEnabled = bool.fromEnvironment('FRAME_PROBE');

/// 逐帧日志路径。放仓库根目录，方便构建前后用同一份脚本对比。
const String frameProbePath = r'D:\dev\Cielora\frame_probe.log';

/// 追加一行自定义事件（如「push → 首帧」延迟），诊断构建之外是空操作。
void probeLog(String line) {
  if (!frameProbeEnabled) return;
  File(frameProbePath).writeAsStringSync(
    '${DateTime.now().toIso8601String()} EVENT $line\n',
    mode: FileMode.append,
  );
}

void startFrameProbe() {
  if (!frameProbeEnabled) return;
  final file = File(frameProbePath);
  file.writeAsStringSync('probe start ${DateTime.now().toIso8601String()}\n');
  var pending = StringBuffer();
  var lastFlush = DateTime.now();
  SchedulerBinding.instance.addTimingsCallback((frames) {
    for (final f in frames) {
      pending.writeln(
        '${DateTime.now().toIso8601String()} '
        'build=${f.buildDuration.inMicroseconds} '
        'raster=${f.rasterDuration.inMicroseconds} '
        'total=${f.totalSpan.inMicroseconds}',
      );
    }
    // 每 8 帧落一次盘，避免探针自己成为瓶颈；退出前 Flush 由最后一批兜住。
    final now = DateTime.now();
    if (pending.length > 0 && now.difference(lastFlush).inMilliseconds > 120) {
      file.writeAsStringSync(pending.toString(), mode: FileMode.append);
      pending = StringBuffer();
      lastFlush = now;
    }
  });
}
