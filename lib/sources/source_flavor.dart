import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'plugin_manifest.dart';

/// 源的内容属性：是「听歌的源」还是「非音乐的源」。
///
/// 做这个区分只有一个目的：让软件专注它该做的事——放歌。
/// MusicFree 生态里混着大量 DJ 串烧、电台、听书、相声、课程类插件，
/// 它们既能被搜索命中又基本取不到音乐地址，会拖慢搜索、把结果搞乱。
enum SourceFlavor { music, nonMusic }

/// 判定结论：属性 + 一句能显示给用户的原因 + 是否是用户手动改判。
typedef SourceFlavorInfo = ({SourceFlavor flavor, String reason, bool manual});

/// 音源分类器。
///
/// 判定顺序（先具体后笼统，避免 DJ 源因为「声明支持酷我」被误判成音乐源）：
/// 1. 用户手动改判（最高优先级，覆盖一切）
/// 2. 名称命中「救回白名单」（轻音乐、纯音乐、古典、伴奏…）
/// 3. 名称命中「非音乐词表」（DJ、串烧、电台、听书、课程…）
/// 4. 声明了六大音乐平台之一 → 音乐源
/// 5. 其余按音乐源处理（宁可放过，不误关）
class SourceFlavorClassifier {
  const SourceFlavorClassifier._();

  /// 手动改判的存储键：{ sourceId: 'music' | 'nonMusic' }
  static const String _key = 'sources.flavor.v1';

  static Map<String, SourceFlavor> _overrides = <String, SourceFlavor>{};
  static bool _loaded = false;

  /// 名称里出现这些词，就不该当音乐源（不区分大小写的 ASCII 词先转小写）。
  static const List<String> _nonMusicWords = <String>[
    'dj',
    'mix',
    '串烧',
    '慢摇',
    '喊麦',
    '车载',
    '夜店',
    '舞曲',
    '电台',
    '广播',
    '听书',
    '有声',
    '小说',
    '评书',
    '相声',
    '评弹',
    '脱口秀',
    '播客',
    '故事',
    '课程',
    '课堂',
    '教育',
    '英语',
    '日语',
    '胎教',
    '助眠',
    '白噪',
    'asrm',
    'asmr',
    '佛经',
    '佛乐',
    '禅',
    '戏曲',
    '京剧',
    '越剧',
    '黄梅',
    '天气',
    'cctv',
  ];

  /// 名称里出现这些词，即使命中了上面的词表也按音乐源处理。
  static const List<String> _musicWords = <String>[
    '轻音乐',
    '纯音乐',
    '钢琴',
    '古典',
    'bgm',
    '伴奏',
    'hifi',
    '无损',
    '母带',
    'hires',
  ];

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      _overrides = <String, SourceFlavor>{};
      decoded.forEach((key, value) {
        final flavor = _parseFlavor(value);
        if (flavor != null) _overrides[key.toString()] = flavor;
      });
    } catch (_) {
      // 存储损坏就当没有改判，不影响使用。
    }
  }

  /// 清空内存缓存，测试和「重新加载」时用。
  static void resetCache() {
    _loaded = false;
    _overrides = <String, SourceFlavor>{};
  }

  static SourceFlavor? overrideOf(String sourceId) => _overrides[sourceId];

  /// 写入（或清除）手动改判。传 null 表示恢复自动判定。
  static Future<void> setOverride(String sourceId, SourceFlavor? flavor) async {
    await load();
    if (flavor == null) {
      _overrides.remove(sourceId);
    } else {
      _overrides[sourceId] = flavor;
    }
    final prefs = await SharedPreferences.getInstance();
    if (_overrides.isEmpty) {
      await prefs.remove(_key);
      return;
    }
    await prefs.setString(
      _key,
      jsonEncode(<String, String>{
        for (final entry in _overrides.entries) entry.key: entry.value.name,
      }),
    );
  }

  static SourceFlavorInfo of(PluginManifest manifest) {
    final override = _overrides[manifest.id];
    if (override != null) {
      return (
        flavor: override,
        reason: override == SourceFlavor.nonMusic ? '你手动标为非音乐源' : '你手动标为音乐源',
        manual: true,
      );
    }

    // 洛雪脚本只做取链，不参与搜索，天然算音乐侧的取链源。
    if (manifest.isLxScript) {
      return (flavor: SourceFlavor.music, reason: '洛雪取链脚本', manual: false);
    }

    final name = manifest.name.toLowerCase();
    for (final word in _musicWords) {
      if (name.contains(word)) {
        return (
          flavor: SourceFlavor.music,
          reason: '名称含「$word」，看起来是音乐源',
          manual: false,
        );
      }
    }
    for (final word in _nonMusicWords) {
      if (name.contains(word)) {
        return (
          flavor: SourceFlavor.nonMusic,
          reason: '名称含「$word」，多半是电台/听书/DJ 一类',
          manual: false,
        );
      }
    }
    if (manifest.platforms.isNotEmpty) {
      final labels = manifest.platforms.map((p) => p.label).take(3).join('、');
      return (flavor: SourceFlavor.music, reason: '声明支持$labels', manual: false);
    }
    return (
      flavor: SourceFlavor.music,
      reason: '没有明显非音乐特征，先按音乐源处理',
      manual: false,
    );
  }

  static bool isMusic(PluginManifest manifest) =>
      of(manifest).flavor == SourceFlavor.music;

  static SourceFlavor? _parseFlavor(Object? raw) {
    switch (raw?.toString()) {
      case 'music':
        return SourceFlavor.music;
      case 'nonMusic':
      case 'non_music':
        return SourceFlavor.nonMusic;
      default:
        return null;
    }
  }
}
