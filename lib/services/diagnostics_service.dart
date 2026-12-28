import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../config/app_config.dart';
import '../sources/source_flavor.dart';
import '../sources/source_store.dart';
import 'log_service.dart';

/// 一次「没正常结束」的会话记录。
class AbnormalExit {
  const AbnormalExit({
    required this.startedAt,
    required this.lastSeenAt,
    required this.version,
    required this.os,
  });

  final DateTime startedAt;
  final DateTime lastSeenAt;
  final String version;
  final String os;

  Duration get ran => lastSeenAt.difference(startedAt);

  Map<String, Object?> toJson() => <String, Object?>{
    'startedAt': startedAt.toIso8601String(),
    'lastSeenAt': lastSeenAt.toIso8601String(),
    'version': version,
    'os': os,
  };

  static AbnormalExit? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final started = DateTime.tryParse('${raw['startedAt']}');
    final lastSeen = DateTime.tryParse('${raw['lastSeenAt']}');
    if (started == null || lastSeen == null) return null;
    return AbnormalExit(
      startedAt: started,
      lastSeenAt: lastSeen,
      version: '${raw['version'] ?? '未知'}',
      os: '${raw['os'] ?? '未知'}',
    );
  }
}

/// 诊断中枢：会话哨兵 + 诊断报告 + 诊断包导出。
///
/// 定位：用户拿到的是「一个 zip 里全都有」的东西，拿去发给会看日志的人
/// 就能开始定位问题，不需要用户自己去翻 AppData。
///
/// 只做本地导出（L1）：不发邮件、不自动提 Issue、不经第三方代理上传。
class DiagnosticsService {
  DiagnosticsService._();

  static final DiagnosticsService instance = DiagnosticsService._();

  static const int _maxExits = 20;
  static const int _maxLogFiles = 12;
  static const int _maxLogBytes = 5 * 1024 * 1024;

  /// 本次会话的状态文件：启动写入，正常退出删除。启动时发现残留即上一次异常。
  File? _sessionFile;
  DateTime? _sessionStart;

  Directory? _root;

  /// 本次会话开始时间（诊断页显示「已运行多久」用）。
  DateTime? get sessionStart => _sessionStart;

  Future<Directory> _rootDir() async {
    final cached = _root;
    if (cached != null) return cached;
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}diagnostics');
    if (!await dir.exists()) await dir.create(recursive: true);
    _root = dir;
    return dir;
  }

  File _exitsFile(Directory root) =>
      File('${root.path}${Platform.pathSeparator}exits.json');

  /// 上次会话的日志尾巴，卡死时进程被杀也能留一份现场。
  File _tailFile(Directory root) =>
      File('${root.path}${Platform.pathSeparator}last-session-tail.log');

  // ------------------------------------------------------------ 会话哨兵

  /// 启动时调用一次：先判定上次是否异常结束，再写本次会话标记。
  Future<void> beginSession() async {
    try {
      final root = await _rootDir();
      final file = File('${root.path}${Platform.pathSeparator}session.json');
      if (await file.exists()) {
        // 记录失败也要继续往下写本次标记，否则后面每次启动都会误报。
        try {
          await _recordAbnormalExit(root, file);
        } catch (_) {}
      }
      _sessionStart = DateTime.now();
      await file.writeAsString(
        jsonEncode(<String, Object?>{
          'startedAt': _sessionStart!.toIso8601String(),
          'lastSeenAt': _sessionStart!.toIso8601String(),
          'version': AppConfig.appVersion,
          'os':
              '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
        }),
      );
      _sessionFile = file;
      // 上一次跑挂时，把最新日志的尾巴单独留一份，改名更好找现场。
      await _snapshotLogTail(root);
    } catch (_) {
      // 诊断本身不能影响启动。
    }
  }

  /// 心跳：定期把 lastSeenAt 往后推，异常退出时能算出「跑到多久死的」。
  Future<void> heartbeat() async {
    final file = _sessionFile;
    final start = _sessionStart;
    if (file == null || start == null) return;
    try {
      if (!await file.exists()) return;
      await file.writeAsString(
        jsonEncode(<String, Object?>{
          'startedAt': start.toIso8601String(),
          'lastSeenAt': DateTime.now().toIso8601String(),
          'version': AppConfig.appVersion,
          'os':
              '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
        }),
      );
    } catch (_) {}
  }

  /// 正常退出时调用：删掉会话标记，并把日志尾巴存一份到 diagnostics。
  Future<void> endSession({bool clean = true}) async {
    try {
      final root = await _rootDir();
      if (clean) {
        final file = _sessionFile;
        if (file != null && await file.exists()) await file.delete();
      }
      await _snapshotLogTail(root);
      _sessionFile = null;
      _sessionStart = null;
    } catch (_) {}
  }

  Future<void> _recordAbnormalExit(Directory root, File sessionFile) async {
    try {
      final raw = jsonDecode(await sessionFile.readAsString());
      final exit = AbnormalExit.fromJson(raw);
      if (exit == null) return;
      final list = List<AbnormalExit>.of(await readAbnormalExits());
      list.insert(0, exit);
      final kept = list.take(_maxExits).toList();
      await _exitsFile(
        root,
      ).writeAsString(jsonEncode(kept.map((e) => e.toJson()).toList()));
    } catch (_) {
    } finally {
      try {
        await sessionFile.delete();
      } catch (_) {}
    }
  }

  /// 历史异常退出记录，最新在前。
  Future<List<AbnormalExit>> readAbnormalExits() async {
    try {
      final root = await _rootDir();
      final file = _exitsFile(root);
      if (!await file.exists()) return const <AbnormalExit>[];
      final raw = jsonDecode(await file.readAsString());
      if (raw is! List) return const <AbnormalExit>[];
      return raw
          .map(AbnormalExit.fromJson)
          .whereType<AbnormalExit>()
          .toList(growable: false);
    } catch (_) {
      return const <AbnormalExit>[];
    }
  }

  Future<void> clearAbnormalExits() async {
    try {
      final root = await _rootDir();
      final file = _exitsFile(root);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> _snapshotLogTail(Directory root) async {
    try {
      final logDir = LogService.instance.logDirectory;
      if (logDir == null) return;
      final files = await _logFiles(logDir);
      if (files.isEmpty) return;
      final latest = files.first;
      final text = await _readTail(latest, 500);
      await _tailFile(root).writeAsString(text);
    } catch (_) {}
  }

  // ------------------------------------------------------------ 报告

  /// 诊断报告（Markdown）：出问题时用户只要把这份贴出来就够定位大半。
  Future<String> buildReport() async {
    final buffer = StringBuffer();
    final now = DateTime.now();
    final exits = await readAbnormalExits();
    final logDir = LogService.instance.logDirectory;
    final logs = logDir == null ? const <File>[] : await _logFiles(logDir);

    buffer.writeln('# Cielora 诊断报告');
    buffer.writeln();
    buffer.writeln('- 生成时间：${_fmt(now)}');
    buffer.writeln('- 版本：${AppConfig.appVersion}');
    buffer.writeln(
      '- 系统：${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    );
    buffer.writeln('- Dart：${Platform.version}');
    buffer.writeln('- CPU 核心：${Platform.numberOfProcessors}');
    buffer.writeln('- 进程内存：${_mb(ProcessInfo.currentRss)}');
    buffer.writeln('- 本次会话开始：${_fmt(_sessionStart)}');
    buffer.writeln('- 日志文件：${logs.length} 个');
    buffer.writeln(
      '- 上次是否异常退出：${exits.isEmpty ? '没有记录' : '有 ${exits.length} 条历史记录'}',
    );
    buffer.writeln();

    buffer.writeln('## 最近的异常退出');
    if (exits.isEmpty) {
      buffer.writeln('暂无。');
    } else {
      for (final exit in exits.take(5)) {
        buffer.writeln(
          '- ${_fmt(exit.startedAt)} 启动，最后活动 ${_fmt(exit.lastSeenAt)}，'
          '运行 ${_duration(exit.ran)}，版本 ${exit.version}',
        );
      }
    }
    buffer.writeln();

    buffer.writeln('## 音源概要');
    try {
      final summary = await _sourceSummary();
      buffer.writeln(summary);
    } catch (error) {
      buffer.writeln('读取音源概要失败：$error');
    }
    buffer.writeln();

    buffer.writeln('## 最近日志（尾部 200 行，已滤掉每 200ms 的取链开关判定）');
    buffer.writeln('```');
    final tail = await LogService.instance.exportLogsText(maxLines: 600);
    final kept = const LineSplitter()
        .convert(tail)
        .where((line) => !line.contains('[Cielora][gate]'))
        .toList();
    final start = kept.length <= 200 ? 0 : kept.length - 200;
    buffer.writeln(kept.sublist(start).join('\n').trim());
    buffer.writeln('```');
    buffer.writeln();

    buffer.writeln('## 复现步骤（请补充）');
    buffer.writeln('1. ');
    buffer.writeln('2. ');
    buffer.writeln('3. ');
    return buffer.toString();
  }

  Future<String> _sourceSummary() async {
    final store = await SourceStore.open();
    final plugins = store.load();
    if (plugins.isEmpty) return '还没有导入任何音源。';
    final enabled = plugins.where((p) => p.enabled).toList();
    final music = enabled
        .where(
          (p) =>
              SourceFlavorClassifier.of(p.manifest).flavor !=
              SourceFlavor.nonMusic,
        )
        .length;
    final buffer = StringBuffer()
      ..writeln('- 已安装 ${plugins.length} 个，启用 ${enabled.length} 个')
      ..writeln('- 启用中：音乐 $music 个 · 非音乐 ${enabled.length - music} 个')
      ..writeln('- 清单：');
    for (final plugin in plugins) {
      final flavor = SourceFlavorClassifier.of(plugin.manifest);
      buffer.writeln(
        '  - ${plugin.manifest.name}（${plugin.manifest.isLxScript ? '洛雪' : 'MusicFree'}'
        ' v${plugin.manifest.version}，${plugin.enabled ? '启用' : '关闭'}'
        '${flavor.flavor == SourceFlavor.nonMusic ? '，非音乐' : ''}）',
      );
    }
    return buffer.toString().trim();
  }

  // ------------------------------------------------------------ 诊断包

  /// 导出诊断包，返回 zip 路径。
  ///
  /// 目录结构（拿到手就能直接读）：
  ///   report.md / logs/ / crash/ / state/ / manifest.json
  Future<File> exportBundle({bool includePrefs = true}) async {
    final root = await _rootDir();
    await LogService.instance.flush();
    await heartbeat();

    final now = DateTime.now();
    final stamp =
        '${now.year}${_two(now.month)}${_two(now.day)}-${_two(now.hour)}${_two(now.minute)}';
    final name = 'cielora-diagnostics-${AppConfig.appVersion}-$stamp';
    final archive = Archive();

    Future<void> addText(String path, String text) async {
      final bytes = utf8.encode(text);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    // 1. 报告
    final report = await buildReport();
    await addText('report.md', report);

    // 2. 日志：近 3 天、单文件最多 5MB，外加上次会话尾巴
    final logDir = LogService.instance.logDirectory;
    final logFiles = logDir == null ? const <File>[] : await _logFiles(logDir);
    var added = 0;
    for (final file in logFiles) {
      if (added >= _maxLogFiles) break;
      try {
        final bytes = await _readHead(file, _maxLogBytes);
        archive.addFile(
          ArchiveFile('logs/${_basename(file.path)}', bytes.length, bytes),
        );
        added++;
      } catch (_) {}
    }
    final tailFile = _tailFile(root);
    if (await tailFile.exists()) {
      final bytes = await tailFile.readAsBytes();
      archive.addFile(
        ArchiveFile('logs/previous-session-tail.log', bytes.length, bytes),
      );
    }

    // 3. Windows 事件日志里的本进程崩溃/挂起
    final events = await _windowsEvents();
    await addText('crash/windows-events.txt', events);

    // 4. 状态：音源清单（不含脚本正文）与偏好（脱敏）
    try {
      final plugins = (await SourceStore.open()).load();
      final state = plugins
          .map(
            (p) => <String, Object?>{
              'id': p.id,
              'name': p.manifest.name,
              'version': p.manifest.version,
              'kind': p.manifest.isLxScript ? 'lx' : 'musicfree',
              'enabled': p.enabled,
              'flavor': SourceFlavorClassifier.of(p.manifest).flavor.name,
            },
          )
          .toList();
      await addText(
        'state/sources.json',
        const JsonEncoder.withIndent('  ').convert(state),
      );
    } catch (_) {}

    if (includePrefs) {
      await addText('state/prefs.json', await _maskedPrefs());
    }

    final exits = await readAbnormalExits();
    await addText(
      'state/abnormal-exits.json',
      const JsonEncoder.withIndent(
        '  ',
      ).convert(exits.map((e) => e.toJson()).toList()),
    );

    // 5. 清单 + sha256（用 jsonEncode 生成，系统串里的引号不会把 JSON 打坏）
    final files = <Map<String, Object?>>[];
    for (final file in archive.files.where((f) => f.isFile)) {
      final content = file.content;
      files.add(<String, Object?>{
        'path': file.name,
        'bytes': content.length,
        'sha256': sha256.convert(content).toString(),
      });
    }
    final manifest = <String, Object?>{
      'app': AppConfig.appName,
      'version': AppConfig.appVersion,
      'generatedAt': now.toIso8601String(),
      'os': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'files': files,
    };
    await addText(
      'manifest.json',
      const JsonEncoder.withIndent('  ').convert(manifest),
    );

    final zipBytes = ZipEncoder().encode(archive);
    final outDir = await _exportDirectory();
    final out = File('${outDir.path}${Platform.pathSeparator}$name.zip');
    await out.writeAsBytes(zipBytes);
    return out;
  }

  /// 导出位置：优先用户「下载」目录，退到 AppData。
  Future<Directory> _exportDirectory() async {
    try {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) {
        final dir = Directory(
          '${downloads.path}${Platform.pathSeparator}Cielora Diagnostics',
        );
        if (!await dir.exists()) await dir.create(recursive: true);
        return dir;
      }
    } catch (_) {}
    final root = await _rootDir();
    final dir = Directory('${root.path}${Platform.pathSeparator}exports');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 偏好脱敏：URL 去掉查询串，token/密钥类字段打码。
  Future<String> _maskedPrefs() async {
    try {
      final base = await getApplicationSupportDirectory();
      final file = File(
        '${base.path}${Platform.pathSeparator}shared_preferences.json',
      );
      if (!await file.exists()) return '{}';
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return '{}';
      final masked = <String, Object?>{};
      for (final entry in raw.entries) {
        final key = '${entry.key}';
        final value = entry.value;
        // 插件清单动辄几十万字，诊断包里已经有 sources.json，这里只留小项。
        if (value is String && value.length > 8000) {
          masked[key] = '<omitted ${value.length} chars>';
          continue;
        }
        if (value is String && value.isNotEmpty) {
          final lower = key.toLowerCase();
          if (lower.contains('token') ||
              lower.contains('secret') ||
              lower.contains('password') ||
              lower.contains('cookie')) {
            masked[key] = '<masked>';
            continue;
          }
          if (value.startsWith('http') || value.startsWith('https')) {
            masked[key] = _stripQuery(value);
            continue;
          }
        }
        masked[key] = value;
      }
      return const JsonEncoder.withIndent('  ').convert(masked);
    } catch (_) {
      return '{}';
    }
  }

  String _stripQuery(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    if (uri.query.isEmpty) return url;
    return uri.replace(query: '…').toString();
  }

  /// 从 Windows 事件日志捞本进程的崩溃与挂起（1000 崩溃 / 1001 错误报告 / 1002 挂起）。
  ///
  /// wevtutil 的文本输出跟随控制台代码页（中文系统是 GBK），直接用 utf8 解会炸，
  /// 所以走 PowerShell 并把输出强制成 UTF-8；拿不到就跑 wevtutil 兜底。
  Future<String> _windowsEvents() async {
    if (!Platform.isWindows) return '仅 Windows 会采集系统事件日志。';
    final exe = Platform.resolvedExecutable.split(Platform.pathSeparator).last;
    const script = r'''
$OutputEncoding = [Console]::OutputEncoding = [Text.Encoding]::UTF8
$items = Get-WinEvent -FilterHashtable @{LogName='Application'; Id=1000,1001,1002} -MaxEvents 20 -ErrorAction SilentlyContinue
foreach ($item in $items) {
  '== {0} | Id={1} | {2} ==' -f $item.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'), $item.Id, $item.ProviderName
  ($item.Message -split "`r?`n" | Where-Object { $_ -match 'cielora|Cielora|挂起|AppHang|异常|Exception|Faulting' } | Select-Object -First 8) -join "`n"
  ''
}
''';
    try {
      final result = await Process.run(
        'powershell',
        <String>['-NoProfile', '-NonInteractive', '-Command', script],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      final text = '${result.stdout}'.trim();
      if (text.isEmpty) return '事件日志里没有崩溃/挂起记录。';
      final relevant =
          text.contains(exe) || text.toLowerCase().contains('cielora')
          ? text
          : '（最近 20 条崩溃/挂起事件里没有出现 $exe）\n\n$text';
      return '进程：$exe\n\n$relevant';
    } catch (error) {
      return await _windowsEventsFallback(exe, '$error');
    }
  }

  Future<String> _windowsEventsFallback(String exe, String reason) async {
    try {
      final result = await Process.run('wevtutil', <String>[
        'qe',
        'Application',
        '/q:*[System[(EventID=1000 or EventID=1001 or EventID=1002)]]',
        '/f:text',
        '/c:20',
        '/rd:true',
      ]);
      final bytes = result.stdout is List<int>
          ? result.stdout as List<int>
          : <int>[];
      final text = utf8.decode(bytes, allowMalformed: true).trim();
      if (text.isEmpty) return '事件日志里没有崩溃/挂起记录。';
      return '（PowerShell 采集失败：$reason，以下为 wevtutil 原文，可能有个别乱码）\n'
          '进程：$exe\n\n$text';
    } catch (error) {
      return '读取事件日志失败：$reason / $error';
    }
  }

  // ------------------------------------------------------------ 工具

  Future<List<File>> _logFiles(Directory dir) async {
    try {
      final files = await dir
          .list()
          .where((e) => e is File && e.path.endsWith('.log'))
          .cast<File>()
          .toList();
      files.sort(
        (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
      );
      final threshold = DateTime.now().subtract(const Duration(days: 3));
      return files
          .where((f) => f.statSync().modified.isAfter(threshold))
          .toList();
    } catch (_) {
      return const <File>[];
    }
  }

  Future<List<int>> _readHead(File file, int maxBytes) async {
    final bytes = await file.readAsBytes();
    if (bytes.length <= maxBytes) return bytes;
    return bytes.sublist(0, maxBytes);
  }

  Future<String> _readTail(File file, int lines) async {
    final text = await file.readAsString();
    final all = const LineSplitter().convert(text);
    final start = all.length <= lines ? 0 : all.length - lines;
    return all.sublist(start).join('\n');
  }

  String _basename(String path) => path.split(Platform.pathSeparator).last;

  String _two(int value) => value.toString().padLeft(2, '0');

  String _mb(int bytes) => '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

  String _fmt(DateTime? time) {
    if (time == null) return '未知';
    return '${time.year}-${_two(time.month)}-${_two(time.day)} '
        '${_two(time.hour)}:${_two(time.minute)}:${_two(time.second)}';
  }

  String _duration(Duration duration) {
    if (duration.inMinutes < 1) return '${duration.inSeconds} 秒';
    if (duration.inHours < 1) return '${duration.inMinutes} 分钟';
    return '${duration.inHours} 小时 ${duration.inMinutes % 60} 分钟';
  }
}
