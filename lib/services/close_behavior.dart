import 'package:shared_preferences/shared_preferences.dart';

/// 点窗口关闭按钮时的行为。
///
/// 三种习惯都要照顾：有的人关了就是想退出，有的人要放在托盘里继续听，
/// 还有的人希望每次自己决定（所以 [ask] 是默认值）。
enum CloseBehavior { ask, quit, tray }

/// 关闭行为的读写。键名带版本号，方便以后改语义时不误读旧值。
class CloseBehaviorStore {
  const CloseBehaviorStore._();

  static const String prefsKey = 'window.closeBehavior.v1';

  static Future<CloseBehavior> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null) return CloseBehavior.ask;
      return CloseBehavior.values.firstWhere(
        (value) => value.name == raw,
        orElse: () => CloseBehavior.ask,
      );
    } catch (_) {
      return CloseBehavior.ask;
    }
  }

  static Future<void> save(CloseBehavior behavior) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, behavior.name);
  }

  static String labelOf(CloseBehavior behavior) {
    switch (behavior) {
      case CloseBehavior.ask:
        return '每次询问';
      case CloseBehavior.quit:
        return '直接退出';
      case CloseBehavior.tray:
        return '最小化到托盘';
    }
  }

  static String hintOf(CloseBehavior behavior) {
    switch (behavior) {
      case CloseBehavior.ask:
        return '弹窗三选一，可勾选「记住我的选择」';
      case CloseBehavior.quit:
        return '点关闭立即停止播放并退出';
      case CloseBehavior.tray:
        return '窗口收进托盘，音乐继续播放';
    }
  }
}
