// 机制验证：能否把 Dart 闭包以「同步函数」的形式注入 JS 全局。
//
// 这条路子通了，crypto-js / 编码这类纯计算依赖就不必用 JS 重写，
// 直接调 Dart 的 crypto 包即可（同步返回，插件里 `CryptoJS.MD5(x).toString()` 才成立）。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quickjs_engine/quickjs_engine.dart';

void main() {
  final dllPath = Platform.environment['LIBQUICKJSC_TEST_PATH'];
  if (dllPath == null || dllPath.isEmpty || !File(dllPath).existsSync()) {
    return;
  }

  test('Dart 闭包能以同步函数注入 JS', () {
    final rt = QuickJsRuntime2(stackSize: 2 * 1024 * 1024);
    final setToGlobal = rt.localContext['setToGlobalObject'];
    expect(setToGlobal, isA<JSInvokable>());

    (setToGlobal as JSInvokable).invoke(<Object?>[
      '__cieloraAdd',
      (num a, num b) => a + b,
    ]);

    final result = rt.evaluate('__cieloraAdd(20, 22)');
    expect(result.isError, isFalse);
    // ignore: avoid_print
    print('SYNC BRIDGE result=${result.stringResult} raw=${result.rawResult}');
    expect(result.stringResult.contains('42'), isTrue);

    final text = rt.evaluate('"前缀" + __cieloraAdd(1, 2)');
    // ignore: avoid_print
    print('SYNC BRIDGE string=${text.stringResult}');
    expect(text.stringResult.contains('前缀3'), isTrue);

    rt.dispose();
  });
}
