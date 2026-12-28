import 'music_source.dart';

export 'music_source.dart' show SourceType;

/// 猜一段脚本属于哪一类音源。
///
/// 洛雪脚本是事件式的，必然出现 `globalThis.lx`（或在注入前就引用
/// `EVENT_NAMES` / `lx.request`）；MusicFree 插件是 CommonJS 模块，
/// 只会碰 `module.exports`。清单 JSON 不在这里判断，交给
/// `SourceStore.importFromText` 自己识别。
SourceType guessSourceType(String text) {
  if (text.contains('globalThis.lx') ||
      text.contains('EVENT_NAMES') ||
      text.contains('lx.request')) {
    return SourceType.lxScript;
  }
  return SourceType.musicFree;
}
