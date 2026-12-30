import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 包标识改名后的一次性数据搬迁。
///
/// 2026-12-30 起包标识由 `io.github.xweier.sonora` 定为
/// `io.github.aboyweier0120.cielora`。Windows 侧的应用数据目录由
/// `windows/runner/Runner.rc` 里的 `CompanyName` + `ProductName` 拼出来，所以
/// 目录会从 `%APPDATA%\io.github.xweier\Cielora` 变成
/// `%APPDATA%\io.github.aboyweier0120\Cielora`。
///
/// 老用户的收藏、歌单、播放历史、35 个音源配置都在旧目录的
/// `shared_preferences.json` 与 `kv_cache\`、`logs\` 里。不搬迁的话升级后
/// 界面会「全空」，看起来像数据丢了。
///
/// 做法：首次启动时把旧目录整棵复制到新目录，写一个 marker 防重复；
/// 旧目录只读不动、不删除，出问题还能人工取回。
class LegacyDataMigration {
  const LegacyDataMigration._();

  /// 旧目录的 Company 段（来自改名前 Runner.rc 的 `CompanyName`）。
  static const String legacyCompany = 'io.github.xweier';

  /// 新目录的 Company 段（改名后 Runner.rc 的 `CompanyName`）。
  static const String currentCompany = 'io.github.aboyweier0120';

  /// 产品目录名。改成 Cielora 后一直没变过，这里保持常量便于追溯。
  static const String productName = 'Cielora';

  /// 搬迁完成后写在新目录里的标记文件，避免每次启动重复复制。
  static const String markerFileName = '.legacy-data-migrated';

  /// macOS 侧的旧 Bundle ID：macOS 的 Application Support 目录名就是 Bundle ID，
  /// 改名前后一共出现过这两个（先 Sonora 包，再 Cielora 包），都试一遍，
  /// 不存在的自然跳过。
  static const List<String> legacyMacBundleIds = <String>[
    'io.github.xweier.sonora',
    'io.github.xweier.cielora',
  ];

  /// 是否真的跑过一次搬迁（供诊断页/日志展示）。
  static bool migratedThisRun = false;

  static Future<void> runIfNeeded() async {
    // Windows：目录名跟着 Runner.rc 的 CompanyName 走（%APPDATA%\公司\产品）。
    // macOS：目录名就是 Bundle ID（Application Support/Bundle ID）。
    // 其它端（linux 未发布、iOS 沙盒、Web 无 FS）没有存量旧目录，直接跳过。
    if (kIsWeb || (!Platform.isWindows && !Platform.isMacOS)) return;

    try {
      final supportDir = await getApplicationSupportDirectory();
      final newDir = supportDir.path;
      final marker = File(_join(newDir, markerFileName));
      if (marker.existsSync()) return;

      final candidates = <String>[
        if (Platform.isWindows)
          _join(
            Directory(newDir).parent.parent.path,
            legacyCompany,
            productName,
          ),
        if (Platform.isMacOS)
          for (final bundleId in legacyMacBundleIds)
            _join(Directory(newDir).parent.path, bundleId),
      ];

      for (final oldDir in candidates) {
        final old = Directory(oldDir);
        if (!old.existsSync()) continue;
        // 只补不覆盖：新目录已有 prefs 时不会把老状态覆盖回来。
        final copied = await _copyTree(old, Directory(newDir));
        await marker.writeAsString(
          'from=$oldDir\nat=${DateTime.now().toIso8601String()}\n'
          'files=$copied\n',
        );
        migratedThisRun = true;
        debugPrint(
          '[Cielora][migration] 已从 $oldDir 搬迁 $copied 个文件到 $newDir',
        );
        return;
      }
    } catch (error) {
      // 搬迁失败不能拦住启动：最坏情况只是看不到老数据。
      debugPrint('[Cielora][migration] 数据搬迁失败：$error');
    }
  }

  static String _join(String base, [String? a, String? b]) {
    final sep = Platform.pathSeparator;
    final parts = <String>[base, if (a != null) a, if (b != null) b];
    return parts.join(sep);
  }

  /// 递归复制，`只补不覆盖`：目标已存在的文件保持原样。
  static Future<int> _copyTree(Directory from, Directory to) async {
    var count = 0;
    if (!to.existsSync()) to.createSync(recursive: true);
    for (final entity in from.listSync(followLinks: false)) {
      final name = entity.uri.pathSegments.isEmpty
          ? entity.path.split(Platform.pathSeparator).last
          : entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      final target = _join(to.path, name);
      if (entity is Directory) {
        count += await _copyTree(entity, Directory(target));
      } else if (entity is File) {
        if (File(target).existsSync()) continue;
        await entity.copy(target);
        count += 1;
      }
    }
    return count;
  }
}
