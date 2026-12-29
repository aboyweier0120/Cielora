import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 「点一下歌曲行到底是选中还是播放」的全站口径（用户 2026-12-29 定稿）。
///
/// 三条规则：
/// 1. **移动端永远单击播放**——手指没有 hover，双击只会让人以为点不动；
/// 2. **桌面端默认双击播放**，单击只把这一行标成选中：列表里点一下就想切歌
///    太容易误触，双击给一层「确认」；
/// 3. 桌面端在「设置 → 播放 → 单击播放」里可以把第 2 条关掉，回到单击播放。
///
/// 只影响「点整行」这一种语义；行尾的播放键、播放全部、播放条上的按钮
/// 依旧是一次点击就生效（那是明确的动作按钮，不是误触）。
class PlaybackTapSettings {
  PlaybackTapSettings();

  static final PlaybackTapSettings instance = PlaybackTapSettings();

  static const String _singleTapKey = 'player.single_tap_play';

  /// 桌面端「单击播放」开关，默认关（= 双击播放）。
  final ValueNotifier<bool> singleTapPlay = ValueNotifier<bool>(false);

  Future<void>? _loading;

  /// 应用启动时调用一次，可重复调用。
  Future<void> init() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      singleTapPlay.value = prefs.getBool(_singleTapKey) ?? false;
    } catch (_) {
      // 读失败就按默认「双击播放」走，不影响可用性。
      singleTapPlay.value = false;
    }
  }

  Future<void> setSingleTapPlay(bool value) async {
    singleTapPlay.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_singleTapKey, value);
    } catch (_) {
      // 落盘失败只影响下次启动的默认值，本次会话仍然按新值工作。
    }
  }

  /// 当前平台点行要不要「双击才播」。
  bool get desktopDoubleTap {
    if (singleTapPlay.value) return false;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
      case TargetPlatform.iOS:
      case TargetPlatform.fuchsia:
        return false;
      default:
        return true;
    }
  }
}
