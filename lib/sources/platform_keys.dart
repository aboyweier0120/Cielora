/// 平台与音质标识。
///
/// 取值刻意与洛雪音乐（LX Music）音源协议完全一致：
/// - 平台：`kw` 酷我 / `kg` 酷狗 / `tx` QQ音乐 / `wy` 网易云 / `mg` 咪咕 / `local` 本地
/// - 音质：`128k` / `320k` / `flac` / `flac24bit`
///
/// 这样社区里现成的洛雪音源脚本不需要改动就能被Cielora的插件宿主加载。
library;

/// 音乐平台标识。
enum PlatformKey {
  kw('kw', '酷我'),
  kg('kg', '酷狗'),
  tx('tx', 'QQ音乐'),
  wy('wy', '网易云'),

  /// 汽水音乐（抖音系）。
  ///
  /// 洛雪协议里没有这个平台，`sd` 是 Cielora 的扩展键：社区脚本解析不了会
  /// 直接忽略，不会影响既有插件；自研插件可以用它声明汽水音源。
  sd('sd', '汽水'),
  mg('mg', '咪咕'),
  local('local', '本地'),

  /// 插件自报的平台不在已知清单里时的兜底。
  ///
  /// MusicFree 插件的 `platform` 是自由字符串（bilibili、ali、yt 都可能出现），
  /// 枚举装不下；原始串保留在 `TrackRef.extra['mfPlatform']`，不会丢信息。
  other('other', '其他平台');

  const PlatformKey(this.key, this.label);

  /// Cielora 的默认音源优先级：网易云 → QQ音乐 → 汽水 → 其余。
  ///
  /// 多源聚合搜索时按这个顺序展示，同类歌曲优先让用户看到主推平台的结果。
  static const List<PlatformKey> priorityOrder = <PlatformKey>[
    wy,
    tx,
    sd,
    kg,
    kw,
    mg,
    local,
    other,
  ];

  /// 数值越小越靠前。
  int get priority {
    final index = priorityOrder.indexOf(this);
    return index < 0 ? priorityOrder.length : index;
  }

  /// 协议层的平台标识，必须与洛雪保持一致。
  final String key;

  /// 界面上展示的中文名。
  final String label;

  /// 解析单个平台标识，无法识别时返回 null。
  static PlatformKey? tryParse(Object? raw) {
    final text = raw?.toString().trim().toLowerCase();
    if (text == null || text.isEmpty) return null;
    for (final platform in PlatformKey.values) {
      if (platform.key == text) return platform;
    }
    return null;
  }

  /// 解析平台列表，忽略无法识别的项。
  static Set<PlatformKey> parseAll(Object? raw) {
    if (raw == null) return <PlatformKey>{};
    final result = <PlatformKey>{};
    if (raw is Iterable) {
      for (final item in raw) {
        final platform = tryParse(item);
        if (platform != null) result.add(platform);
      }
      return result;
    }
    for (final part in raw.toString().split(RegExp(r'[,;|/\s]+'))) {
      final platform = tryParse(part);
      if (platform != null) result.add(platform);
    }
    return result;
  }
}

/// 音质档位。
///
/// [rank] 越大音质越高，用于解析失败时逐级降级。
enum Quality {
  q128('128k', '标准', 1),
  q320('320k', '高品', 2),
  flac('flac', '无损', 3),
  flac24bit('flac24bit', 'Hi-Res', 4);

  const Quality(this.key, this.label, this.rank);

  /// 协议层的音质标识，必须与洛雪保持一致。
  final String key;

  /// 界面展示名。
  final String label;

  /// 音质等级，数值越大越好。
  final int rank;

  static Quality? tryParse(Object? raw) {
    final text = raw?.toString().trim().toLowerCase();
    if (text == null || text.isEmpty) return null;
    for (final quality in Quality.values) {
      if (quality.key == text) return quality;
    }
    return null;
  }

  static Set<Quality> parseAll(Object? raw) {
    if (raw == null) return <Quality>{};
    final result = <Quality>{};
    if (raw is Iterable) {
      for (final item in raw) {
        final quality = tryParse(item);
        if (quality != null) result.add(quality);
      }
      return result;
    }
    for (final part in raw.toString().split(RegExp(r'[,;|/\s]+'))) {
      final quality = tryParse(part);
      if (quality != null) result.add(quality);
    }
    return result;
  }

  /// 从当前音质开始逐级降级的尝试顺序，例如 `flac24bit`
  /// 得到 `[flac24bit, flac, 320k, 128k]`。
  List<Quality> downgradeChain() {
    final chain = Quality.values.where((q) => q.rank <= rank).toList()
      ..sort((a, b) => b.rank.compareTo(a.rank));
    return chain;
  }
}
