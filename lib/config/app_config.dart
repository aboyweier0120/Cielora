/// 应用级常量与运行时配置。
///
/// Cielora 按 TVBox 式「空壳」分发：**不内置任何音乐接口**。内容全部来自用户
/// 自己导入的音源插件；本地音乐不依赖任何网络接口。
class AppConfig {
  const AppConfig._();

  static const appName = 'Cielora';

  /// 显示用版本号。**唯一真源是 `pubspec.yaml` 的 `version:`**：每次升版本，
  /// 这两个常量必须跟着改，`test/app_version_test.dart` 会在 CI 里把两边比一遍，
  /// 漂了就红（2026-12-30 修：诊断页曾长期显示 0.1.0 而 pubspec 已到 0.2.x）。
  static const appVersion = '0.2.19';
  static const appVersionCode = '21';

  /// 内置接口地址：**默认留空**。
  ///
  /// 只有开发者自编译时才用 `--dart-define=KA_MUSIC_API_BASE_URL=...` 打开
  /// 这条遗留通道，用来对比插件通道的差异；正式分发版本永远是空壳。
  static const apiBaseUrl = String.fromEnvironment('KA_MUSIC_API_BASE_URL');

  /// 网易云遗留接口，同样默认留空。
  static const neteaseApiBaseUrl = String.fromEnvironment(
    'KA_MUSIC_NETEASE_API_BASE_URL',
  );

  /// 是否配置了内置接口（默认 false：空壳形态）。
  static bool get hasBuiltinApi => apiBaseUrl.trim().isNotEmpty;

  static final neteaseApi = neteaseApiBaseUrl.trim().isEmpty
      ? null
      : Uri.parse(neteaseApiBaseUrl.trim());

  static const debugLyrics = bool.fromEnvironment(
    'KA_MUSIC_DEBUG_LYRICS',
    defaultValue: true,
  );

  // ===== 缓存与下载配置 =====
  /// 数据缓存目录名 / 下载目录名 / 播放缓存目录名
  static const cacheDirName = 'ka_music_cache';
  static const downloadDirName = 'Cielora';
  static const playCacheDirName = 'ka_music_play_cache';

  /// 数据缓存 TTL（分级）
  static const homeCacheTtl = Duration(minutes: 30); // 首页推荐
  static const playlistDetailTtl = Duration(hours: 24); // 歌单/专辑详情
  static const libraryTtl = Duration(minutes: 30); // 个人歌单与收藏
  static const userProfileTtl = Duration(hours: 24); // 用户信息与会员资料

  /// 播放缓存大小上限（超过则按 LRU 清理），下载不设上限（用户主动管理）
  static const playCacheMaxBytes = 300 * 1024 * 1024; // 300MB（有损缓存池）

  /// 无损播放缓存独立预算（P2）。无损单曲 30~50MB，与有损共用 300MB
  /// 会把有损缓存挤空，因此单独给一池、独立淘汰。
  static const playLosslessCacheMaxBytes = 800 * 1024 * 1024; // 800MB

  /// 下载并发数
  static const maxConcurrentDownloads = 3;

  static Uri apiUri(String path, [Map<String, Object?> query = const {}]) {
    if (!hasBuiltinApi) {
      throw StateError('未配置内置接口：Cielora 不内置任何音乐接口');
    }
    final base = Uri.parse(apiBaseUrl.trim());
    if (base.host.isEmpty) {
      throw StateError('未配置内置接口：Cielora 不内置任何音乐接口');
    }
    final cleanPath = path.startsWith('/') ? path.substring(1) : path;
    final normalizedBasePath = base.path.endsWith('/')
        ? base.path
        : '${base.path}/';

    return base.replace(
      path: '$normalizedBasePath$cleanPath',
      queryParameters: {
        for (final entry in query.entries)
          if (entry.value != null && entry.value.toString().isNotEmpty)
            entry.key: entry.value.toString(),
      },
    );
  }
}
