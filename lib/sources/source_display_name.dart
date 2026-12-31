/// 音源名字的「显示名」精简：只影响 UI 上那一串 chip 的字，
/// 不改插件里的原始 name，也不影响任何取数逻辑。
///
/// 起因（2026-12-31）：发现页顶上的源 chip 直接把插件的 `name` 原样铺出来，
/// 于是出现「【推荐】酷我(念心音源)」「migu(Domdkw)」「one-酷我」这种，
/// 一行放不下几个、还得横滚。精简规则见 [shortSourceName]。
library;

/// 平台名归一：插件里常见的英文/别名 → 中文平台名。
const Map<String, String> _platformAlias = <String, String>{
  'migu': '咪咕',
  'migu music': '咪咕',
  '163': '网易',
  'netease': '网易',
  'neteasemusic': '网易',
  'wangyi': '网易',
  'cloudmusic': '网易',
  'qq': 'QQ',
  'qqmusic': 'QQ',
  'kugou': '酷狗',
  'kuwo': '酷我',
  'qishui': '汽水',
  'soda': '汽水',
  'bilibili': 'B站',
};

/// 通用后缀：结尾是这些词的直接去掉（「华为音乐」→「华为」）。
const List<String> _genericSuffixes = <String>[
  '音乐',
  '音源',
  'Music',
  'music',
  'MUSIC',
];

/// 单个源的精简名（不考虑重名）。
///
/// 规则顺序：
/// 1. 去掉开头的【推荐】【备用】这类方括号前缀；
/// 2. 去掉开头的 `one-` / `One_` 前缀；
/// 3. 拆出结尾括号里的备注，主名单独处理；
/// 4. 主名命中 [_platformAlias] 就换成中文平台名；
/// 5. 主名以 [_genericSuffixes] 结尾就去掉后缀；
/// 6. 备注只留前 2 个字，重新拼成 `主名(备注)`。
String shortSourceName(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return raw;

  // 1. 【推荐】/【备用】/［推荐］
  text = text.replaceFirst(RegExp(r'^[【\[](?:[^】\]]*)[】\]]\s*'), '');

  // 2. one- / One- / one_
  text = text.replaceFirst(RegExp(r'^one[-_\s]+', caseSensitive: false), '');

  // 3. 结尾括号里的备注
  String? note;
  final match = RegExp(r'^(.*?)[（(]\s*([^)）]*)\s*[)）]\s*$').firstMatch(text);
  if (match != null) {
    text = match.group(1)!.trim();
    final rawNote = match.group(2)!.trim();
    if (rawNote.isNotEmpty) note = rawNote;
  }

  // 4. 平台名归一
  final lower = text.toLowerCase();
  if (_platformAlias.containsKey(lower)) {
    text = _platformAlias[lower]!;
  } else {
    // 5. 通用后缀
    for (final suffix in _genericSuffixes) {
      if (text.length > suffix.length && text.endsWith(suffix)) {
        text = text.substring(0, text.length - suffix.length).trim();
        break;
      }
    }
  }

  if (text.isEmpty) text = raw.trim();

  // 6. 备注：中文备注只留前 2 字（「念心音源」→「念心」）；
  //    英文/数字是源的标识（「Domdkw」），截了就看不出是哪个源，原样保留。
  if (note != null) {
    final hasCjk = RegExp(r'[\u4e00-\u9fa5]').hasMatch(note);
    final short = hasCjk && note.length > 2 ? note.substring(0, 2) : note;
    return '$text($short)';
  }
  return text;
}

/// 一批源的精简名，按输入顺序返回，并处理重名。
///
/// 重名规则（2026-12-31 拍板）：
/// - 主名唯一 → 用干净名字（「酷我」「咪咕」「华为」）；
/// - 主名撞了、但其中一个带备注 → 各自不同，不用再区分
///   （「酷我」和「酷我(念心)」）；
/// - 连备注都一样、或两个都没有备注 → 后来那个加 `·2`、`·3`。
List<String> shortSourceNames(List<String> rawNames) {
  final shorts = rawNames.map(shortSourceName).toList(growable: false);
  final out = List<String>.from(shorts);

  String cleanOf(String name) {
    final index = name.indexOf('(');
    return index < 0 ? name : name.substring(0, index);
  }

  final groups = <String, List<int>>{};
  for (var i = 0; i < shorts.length; i++) {
    groups.putIfAbsent(cleanOf(shorts[i]), () => <int>[]).add(i);
  }

  for (final entry in groups.entries) {
    final indexes = entry.value;
    if (indexes.length < 2) continue;
    final seen = <String, int>{};
    for (final i in indexes) {
      final name = shorts[i];
      final count = (seen[name] ?? 0) + 1;
      seen[name] = count;
      if (count > 1) out[i] = '$name·$count';
    }
  }
  return out;
}
