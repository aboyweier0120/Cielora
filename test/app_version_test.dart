import 'dart:io';

import 'package:cielora/config/app_config.dart';
import 'package:flutter_test/flutter_test.dart';

/// 版本号唯一真源守门（2026-12-30）。
///
/// 背景：诊断页的「Cielora X（构建 Y）」读的是 `AppConfig.appVersion/appVersionCode`，
/// 而这两个常量长期没跟 `pubspec.yaml` 的 `version:` 一起改 —— 实机看到
/// 「Cielora 0.1.0（构建 1）」而 pubspec 已经是 0.2.x，属于"文档/界面与真实构建
/// 对不上"的典型。这里在 CI 里把两边比一遍，漂了就直接红，不靠记性。
void main() {
  test('AppConfig 的版本号必须与 pubspec.yaml 的 version 一致', () {
    final pubspec = File('pubspec.yaml');
    expect(pubspec.existsSync(), isTrue, reason: '测试必须在项目根目录跑');

    final line = pubspec
        .readAsLinesSync()
        .firstWhere(
          (l) => l.startsWith('version:'),
          orElse: () => throw StateError('pubspec.yaml 里没有 version: 行'),
        )
        .trim();
    // version: 0.2.4+6
    final raw = line.substring('version:'.length).trim();
    final parts = raw.split('+');
    expect(parts.length, 2, reason: 'pubspec 的 version 要写成 X.Y.Z+N');

    expect(
      AppConfig.appVersion,
      parts[0],
      reason: '升版本时忘了改 AppConfig.appVersion，诊断页会显示旧版本',
    );
    expect(
      AppConfig.appVersionCode,
      parts[1],
      reason: '升版本时忘了改 AppConfig.appVersionCode',
    );
  });
}
