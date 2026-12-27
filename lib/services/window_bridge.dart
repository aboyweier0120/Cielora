import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// 桌面窗口的原生桥：标题栏配色、收进托盘、真正退出、关闭拦截。
///
/// 原生实现见 `windows/runner/flutter_window.cpp`，通道名 `cielora/window`。
/// 非 Windows 平台全部降级成空操作，不影响移动端与 macOS 的现有行为。
class WindowBridge {
  const WindowBridge._();

  static const MethodChannel _channel = MethodChannel('cielora/window');
  static bool _installed = false;

  /// 未支持原生桥的平台（macOS / 移动端）：关闭按钮走系统默认。
  static bool get isSupported => !kIsWeb && Platform.isWindows;

  /// 用户点了窗口右上角关闭时触发；由应用根组件决定隐藏还是退出。
  static Future<void> Function()? onCloseRequested;

  /// 托盘菜单指令：'show' 恢复窗口，'quit' 真正退出。
  static void Function(String command)? onTrayCommand;

  static Future<void> install() async {
    if (!isSupported || _installed) return;
    _installed = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onCloseRequested':
          final handler = onCloseRequested;
          if (handler != null) await handler();
          return null;
        case 'onTrayCommand':
          final command = call.arguments;
          if (command is String) onTrayCommand?.call(command);
          return null;
      }
      return null;
    });
  }

  /// 让系统标题栏与边框跟随应用内主题，避免 Windows 用强调色（红蓝）画一圈边框。
  static Future<void> setFrameTheme({required bool dark}) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('setFrameTheme', dark);
    } catch (_) {
      // 老系统或通道未就绪时静默跳过，不影响使用。
    }
  }

  /// 隐藏主窗口并驻留托盘，音乐继续播放。
  static Future<void> hideToTray() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('hideToTray');
    } catch (_) {}
  }

  /// 从托盘恢复窗口。
  static Future<void> showWindow() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('showWindow');
    } catch (_) {}
  }

  /// 绕过关闭拦截，真正结束进程。
  static Future<void> quitApp() async {
    if (!isSupported) {
      exit(0);
    }
    try {
      await _channel.invokeMethod<void>('quitApp');
    } catch (_) {
      exit(0);
    }
  }
}
