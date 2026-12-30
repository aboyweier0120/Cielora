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

  /// 是否真的跑过一次搬迁（供诊断页/日志展示）。
  static bool migratedThisRun = false;

  static Future<void> runIfNeeded() async {
    // 只有 Windows 的目录名跟着 CompanyName 走；其它端没有存量用户，
    // 也没有旧目录，直接跳过，免得在 macOS/iOS 上误判。
    if (kIsWeb || !Platform.isWindows) return;

    try {
      final supportDir = await getApplicationSupportDirectory();
      final newDir = supportDir.path;
      final roaming = Directory(newDir).parent.parent.path;
      final oldDir = '$roaming\\$legacyCompany\\$productName';

      final marker = File('$newDir\\$markerFileName');
      if (marker.existsSync()) return;

      final old = Directory(oldDir);
      if (!old.existsSync()) return;

      // 新目录已经有 prefs 说明用户已经在新版本里用过并产生了数据，
      // 这时候再复制会把老状态覆盖回来，只补不覆盖即可。
      final copied = await _copyTree(old, Directory(newDir));
      await marker.writeAsString(
        'from=$oldDir\nat=${DateTime.now().toIso8601String()}\nfiles=$copied\n',
      );
      migratedThisRun = true;
      debugPrint(
        '[Cielora][migration] 已从 $oldDir 搬迁 $copied 个文件到 $newDir',
      );
    } catch (error) {
      // 搬迁失败不能拦住启动：最坏情况只是看不到老数据。
      debugPrint('[Cielora][migration] 数据搬迁失败：$error');
    }
  }

  /// 递归复制，`只补不覆盖`：目标已存在的文件保持原样。
  static Future<int> _copyTree(Directory from, Directory to) async {
    var count = 0;
    if (!to.existsSync()) to.createSync(recursive: true);
    for (final entity in from.listSync(followLinks: false)) {
      final name = entity.uri.pathSegments.isEmpty
          ? entity.path.split(Platform.pathSeparator).last
          : entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      final target = '${to.path}\\$name';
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
