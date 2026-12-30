import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config/app_config.dart';
import '../../services/diagnostics_service.dart';
import '../../services/local_library_service.dart';
import '../../services/log_service.dart';
import '../../sources/source_store.dart';
import '../widgets/settings_tiles.dart';
import '../widgets/toast.dart';
import 'log_viewer_page.dart';

/// 设置 → 诊断：状态总览、历史异常退出、诊断包导出，以及运行日志。
///
/// 只做本地导出：出问题时用户点一下「导出诊断包」，拿到一个 zip，
/// 里面的东西足够定位问题；不发邮件、不自动提 Issue、不经第三方代理上传。
class DiagnosticsBlock extends StatefulWidget {
  const DiagnosticsBlock({super.key});

  @override
  State<DiagnosticsBlock> createState() => _DiagnosticsBlockState();
}

class _DiagnosticsBlockState extends State<DiagnosticsBlock> {
  final DiagnosticsService _service = DiagnosticsService.instance;

  List<AbnormalExit> _exits = const <AbnormalExit>[];
  LogStats? _stats;
  int _sourceCount = 0;
  int _enabledCount = 0;
  bool _busy = false;
  String? _lastExport;

  /// 本地库体积与墓碑观测（2026-12-30 收口：A-3 只观测不清理）。
  bool _libraryReady = false;
  int _libraryBytes = 0;
  int _playlistTombs = 0;
  int _songTombs = 0;
  int _unlikedRecords = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final exits = await _service.readAbnormalExits();
    LogStats? stats;
    try {
      stats = await LogService.instance.getLogStats();
    } catch (_) {}
    var total = 0;
    var enabled = 0;
    try {
      final store = await SourceStore.open();
      final plugins = store.load();
      total = plugins.length;
      enabled = plugins.where((p) => p.enabled).length;
    } catch (_) {}
    var libraryReady = false;
    var libraryBytes = 0;
    var playlistTombs = 0;
    var songTombs = 0;
    var unlikedRecords = 0;
    try {
      final library = LocalLibraryService.instance;
      await library.ensureLoaded();
      libraryBytes = library.libraryPayloadBytes;
      playlistTombs = library.playlistTombstoneCount;
      songTombs = library.songTombstoneCount;
      unlikedRecords = library.unlikedRecordCount;
      libraryReady = true;
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _exits = exits;
      _stats = stats;
      _sourceCount = total;
      _enabledCount = enabled;
      _libraryReady = libraryReady;
      _libraryBytes = libraryBytes;
      _playlistTombs = playlistTombs;
      _songTombs = songTombs;
      _unlikedRecords = unlikedRecords;
    });
  }

  Future<void> _exportBundle() async {
    setState(() => _busy = true);
    try {
      final file = await _service.exportBundle();
      if (!mounted) return;
      setState(() => _lastExport = file.path);
      Toast.success('诊断包已导出：${_fileLabel(file.path)}');
    } catch (error) {
      if (mounted) Toast.error('导出失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyReport() async {
    try {
      final report = await _service.buildReport();
      await Clipboard.setData(ClipboardData(text: report));
      if (mounted) Toast.success('诊断报告已复制，可直接粘贴到群里');
    } catch (error) {
      if (mounted) Toast.error('复制失败：$error');
    }
  }

  Future<void> _clearExits() async {
    await _service.clearAbnormalExits();
    await _load();
    if (mounted) Toast.success('异常退出记录已清空');
  }

  Future<void> _revealExport() async {
    final path = _lastExport;
    if (path == null) return;
    try {
      await Process.run('explorer', <String>['/select,', path]);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final stats = _stats;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SettingsCard(
          children: <Widget>[
            SettingsTile(
              icon: Icons.memory_rounded,
              title:
                  '${AppConfig.appName} ${AppConfig.appVersion}'
                  '（构建 ${AppConfig.appVersionCode}）',
              subtitle: kIsWeb
                  ? 'Web 预览版'
                  : '${Platform.operatingSystem} · ${Platform.operatingSystemVersion}',
              onTap: null,
            ),
            const SettingsDivider(),
            SettingsTile(
              icon: Icons.timer_outlined,
              title: '本次已运行 ${_runtime()}',
              subtitle: _exits.isEmpty
                  ? '没有异常退出记录'
                  : '历史异常退出 ${_exits.length} 次，最新一次 ${_fmt(_exits.first.lastSeenAt)}',
              onTap: null,
            ),
            const SettingsDivider(),
            SettingsTile(
              icon: Icons.hub_rounded,
              title: '音源 $_enabledCount 启用 / $_sourceCount 已装',
              subtitle: '导出诊断包只带音源清单，不带插件脚本本身',
              onTap: null,
            ),
            const SettingsDivider(),
            SettingsTile(
              icon: Icons.inventory_2_outlined,
              title: _libraryReady
                  ? '本地库 ${_bytes(_libraryBytes)}'
                        ' · 墓碑 ${_playlistTombs + _songTombs} 条'
                  : '本地库',
              subtitle: _libraryReady
                  ? '歌单墓碑 $_playlistTombs · 曲目墓碑 $_songTombs'
                        ' · 取消收藏记录 $_unlikedRecords；'
                        '墓碑只观测不清理（触发线：同步文件 >1MB 且墓碑占比 >30%）'
                  : '本地库还没读出来，稍后重进本页再看',
              onTap: null,
            ),
            const SettingsDivider(),
            SettingsTile(
              icon: Icons.receipt_long_rounded,
              title: stats == null
                  ? '运行日志'
                  : '运行日志 ${stats.formattedSize} · ${stats.fileCount} 个文件',
              subtitle: '保留 7 天，单个文件超过 5MB 自动滚动',
              onTap: null,
            ),
          ],
        ),
        const SizedBox(height: 16),
        SettingsCard(
          children: <Widget>[
            SettingsTile(
              icon: Icons.archive_outlined,
              title: '导出诊断包',
              subtitle: _lastExport == null
                  ? '一个 zip：报告、近期日志、系统崩溃记录、脱敏后的设置'
                  : '上次导出：${_fileLabel(_lastExport!)}',
              loading: _busy,
              onTap: _busy ? null : _exportBundle,
            ),
            const SettingsDivider(),
            SettingsTile(
              icon: Icons.copy_all_rounded,
              title: '复制诊断报告',
              subtitle: '只有文字，粘贴到聊天里即可',
              onTap: _copyReport,
            ),
            if (_lastExport != null) ...[
              const SettingsDivider(),
              SettingsTile(
                icon: Icons.folder_open_rounded,
                title: '打开所在文件夹',
                subtitle: _dirLabel(_lastExport!),
                onTap: _revealExport,
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SettingsCard(
          children: <Widget>[
            SettingsTile(
              icon: Icons.history_rounded,
              title: '历史异常退出',
              subtitle: _exits.isEmpty
                  ? '没有记录：每次都是正常关闭'
                  : '最多记 20 条，含启动时间、最后活动时间与运行时长',
              onTap: null,
            ),
            if (_exits.isNotEmpty) ...[
              const SettingsDivider(),
              for (final exit in _exits.take(5)) _exitRow(context, exit),
              if (_exits.length > 1) const SettingsDivider(),
              SettingsTile(
                icon: Icons.delete_sweep_outlined,
                iconColor: colorScheme.error,
                title: '清空记录',
                subtitle: '只删本地记录，不影响日志',
                onTap: _clearExits,
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
          child: Row(
            children: <Widget>[
              Text(
                '运行日志',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '卡住或崩了先看这里，日志就在本机，不上传',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        const LogViewerPage(embedded: true),
      ],
    );
  }

  Widget _exitRow(BuildContext context, AbnormalExit exit) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(50, 8, 14, 8),
      child: Row(
        children: <Widget>[
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colorScheme.error.withValues(alpha: .75),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${_fmt(exit.startedAt)} 启动 · 运行 ${_runtimeOf(exit.ran)}',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '最后活动 ${_fmt(exit.lastSeenAt)} · v${exit.version}',
                  style: TextStyle(
                    fontSize: 11,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _runtime() {
    final start = _service.sessionStart;
    if (start == null) return '未知';
    return _runtimeOf(DateTime.now().difference(start));
  }

  String _runtimeOf(Duration duration) {
    if (duration.inMinutes < 1) return '${duration.inSeconds} 秒';
    if (duration.inHours < 1) return '${duration.inMinutes} 分钟';
    return '${duration.inHours} 小时 ${duration.inMinutes % 60} 分钟';
  }

  String _fmt(DateTime time) =>
      '${time.month}/${time.day} ${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}';

  String _fileLabel(String path) => path.split(Platform.pathSeparator).last;

  /// 体积给人看的单位（KB 以下直接按 B 显示，避免"0.0 KB"看着像没数据）。
  String _bytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
    return '${(kb / 1024).toStringAsFixed(2)} MB';
  }

  String _dirLabel(String path) {
    final parts = path.split(Platform.pathSeparator);
    if (parts.length < 2) return path;
    return parts.sublist(parts.length - 2).join(Platform.pathSeparator);
  }
}
