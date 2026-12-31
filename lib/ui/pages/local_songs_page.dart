import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../services/platform_file_dialog.dart';
import '../../core/playback_queue.dart';
import '../../models/music_models.dart';
import '../../services/macos_system_service.dart';
import '../widgets/liquid_glass_ui.dart';
import '../design_tokens.dart';
import '../adaptive_layout.dart';
import '../widgets/app_section.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../../controllers/local_music_controller.dart';
import '../widgets/toast.dart';
import '../widgets/artwork.dart';
import '../widgets/mini_player.dart';
import '../widgets/now_playing_badge.dart';
import '../widgets/play_tap_area.dart';
import '../widgets/song_action_sheets.dart';
import '../widgets/song_actions.dart';
import '../widgets/state_selector.dart';
import '../widgets/status_bar_overlay.dart';

class LocalSongsPage extends StatefulWidget {
  const LocalSongsPage({
    super.key,
    required this.player,
    required this.localMusic,
    this.auth,
    this.embedded = false,
    this.titleInTopBar = false,
    this.dense = false,
  });

  final PlayerController player;
  final LocalMusicController localMusic;
  final AuthController? auth;

  /// 挂在主框架里（左侧导航）时为 true。
  final bool embedded;

  /// 作为内层路由打开时为 true：标题由外壳顶栏显示，页内不再重复（docs §2.5 A2）。
  final bool titleInTopBar;

  /// 作为设置页里的一块内嵌时用紧凑标题，避免标题比分区标题还大。
  final bool dense;

  @override
  State<LocalSongsPage> createState() => _LocalSongsPageState();
}

class _LocalSongsPageState extends State<LocalSongsPage> {
  bool _dragActive = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  List<Song>? _cachedSourceSongs;
  String? _cachedSearchQuery;
  List<Song> _cachedFilteredSongs = const [];

  /// 待确认的删除请求：右键菜单只「问」，确认条才真动手。
  _PendingRemoval? _pendingRemoval;

  void _askRemoveFromLibrary(Song song) {
    setState(() => _pendingRemoval = _PendingRemoval(song, deleteFile: false));
  }

  void _askDeleteFile(Song song) {
    setState(() => _pendingRemoval = _PendingRemoval(song, deleteFile: true));
  }

  Future<void> _confirmRemoval() async {
    final request = _pendingRemoval;
    if (request == null) return;
    setState(() => _pendingRemoval = null);
    final song = request.song;
    if (!request.deleteFile) {
      await widget.localMusic.removeFromLibrary(song);
      if (!mounted) return;
      Toast.success('已从音乐库移除「${song.title}」');
      return;
    }
    final deleted = await widget.localMusic.deleteSongFile(song);
    if (!mounted) return;
    if (deleted) {
      Toast.success('已删除「${song.title}」及本地文件');
    } else {
      Toast.error('没删掉：文件可能正在播放，或被其他程序占用');
    }
  }

  List<Song> _filteredLocalSongs(List<Song> allSongs) {
    if (identical(allSongs, _cachedSourceSongs) &&
        _searchQuery == _cachedSearchQuery) {
      return _cachedFilteredSongs;
    }
    _cachedSourceSongs = allSongs;
    _cachedSearchQuery = _searchQuery;
    if (_searchQuery.isEmpty) {
      _cachedFilteredSongs = allSongs;
    } else {
      _cachedFilteredSongs = allSongs
          .where((song) {
            return song.title.toLowerCase().contains(_searchQuery) ||
                song.artist.toLowerCase().contains(_searchQuery);
          })
          .toList(growable: false);
    }
    return _cachedFilteredSongs;
  }

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    setState(() {
      _searchQuery = _searchController.text.trim().toLowerCase();
    });
  }

  Future<void> _requestPermission() async {
    final downloads = widget.player.downloadController;
    final granted = await widget.localMusic.requestPermission();
    if (granted) await downloads?.rescanDownloads();
    if (!mounted) return;
    if (!granted) {
      Toast.error('未授予音频访问权限');
    } else if (widget.localMusic.scanFailed) {
      Toast.error('已授权，但未能读取本地音乐');
    } else {
      Toast.success('扫描完成');
    }
  }

  Future<void> _playLocalSong(Song song, List<Song> queue) async {
    final pending = widget.player.playSong(song, queue: queue);
    final attempt = widget.player.playAttemptSerial;
    await pending;
    if (!mounted ||
        attempt != widget.player.playAttemptSerial ||
        ModalRoute.of(context)?.isCurrent != true ||
        widget.player.errorMessage?.isNotEmpty != true) {
      return;
    }
    Toast.error('播放失败，本地音频文件可能已被移动、删除或损坏');
  }

  /// 导入单个/多个音频文件（文件选择框与拖拽共用这一段）。
  Future<void> _importAudioFiles({List<String>? droppedPaths}) async {
    var paths = droppedPaths;
    if (paths == null) {
      // file_picker 11.x 返回 FilePickerResult?（12.x 直接返回 List<PlatformFile>），
      // 这里统一摊成文件列表，后续逻辑与版本无关。
      final picked = (await FilePicker.pickFiles(
        dialogTitle: '导入音频文件',
        allowMultiple: true,
        type: FileType.custom,
        allowedExtensions: const [
          'mp3',
          'flac',
          'm4a',
          'm4b',
          'wav',
          'ogg',
          'aac',
          'opus',
          'wma',
          'aiff',
          'aif',
        ],
      ))
          ?.files ??
          const <PlatformFile>[];
      paths = picked.map((file) => file.path).whereType<String>().toList();
    }
    if (paths.isEmpty) return;
    final result = await widget.localMusic.importFiles(paths);
    if (!mounted) return;
    if (result.added == 0) {
      Toast.error(
        '没有可导入的音频文件，支持 ${LocalMusicController.supportedFormatsLabel}',
      );
    } else if (result.skipped > 0) {
      Toast.info('已导入 ${result.added} 首，跳过 ${result.skipped} 个不支持的条目');
    } else {
      Toast.success('已导入 ${result.added} 首');
    }
  }

  Future<void> _addDesktopFolder() async {
    final selected = await PlatformFileDialog.pickDirectory(
      dialogTitle: '选择本地音乐文件夹',
    );
    if (selected == null || selected.trim().isEmpty || !mounted) return;
    final ok = await widget.localMusic.addFolder(selected);
    if (!mounted) return;
    final unavailable = widget.localMusic.unavailableFolders.length;
    if (!ok) {
      Toast.error('扫描目录失败，请确认目录可读');
    } else if (unavailable > 0) {
      Toast.info('已添加目录，仍有 $unavailable 个目录暂不可访问');
    } else if (widget.localMusic.isPartialScan) {
      Toast.info('已添加目录，部分内容未能读取');
    } else {
      Toast.success('已添加目录并完成扫描');
    }
  }

  /// 打开「扫描目录设置」：桌面端可增删根目录，全平台支持勾选/排除子目录。
  void _showFolderFilterSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      isScrollControlled: true,
      builder: (sheetContext) {
        final colorScheme = Theme.of(sheetContext).colorScheme;
        return AnimatedBuilder(
          animation: widget.localMusic,
          builder: (context, _) {
            final folders = widget.localMusic.availableFolders;
            final customFolders = widget.localMusic.customFolders;
            final excludedCount = widget.localMusic.excludedFolders.length;
            final isDesktop = widget.localMusic.isDesktopMode;
            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '扫描目录设置',
                              style: Theme.of(sheetContext).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w900),
                            ),
                          ),
                          if (isDesktop)
                            TextButton.icon(
                              onPressed: () async {
                                Navigator.of(sheetContext).pop();
                                await _addDesktopFolder();
                              },
                              icon: const Icon(
                                Icons.create_new_folder_rounded,
                                size: 18,
                              ),
                              label: const Text('添加目录'),
                            ),
                          if (excludedCount > 0)
                            TextButton(
                              onPressed: () =>
                                  widget.localMusic.clearExcludedFolders(),
                              child: const Text('恢复全部'),
                            ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          if (widget.localMusic.followsDownloads)
                            const ListTile(
                              leading: Icon(Icons.download_done_rounded),
                              title: Text('自动同步下载目录'),
                              subtitle: Text('更改下载目录后自动更新，无需重复添加。'),
                            ),
                          if (isDesktop && customFolders.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                              child: Text(
                                '已添加的音乐根目录（${customFolders.length}）',
                                style: Theme.of(sheetContext)
                                    .textTheme
                                    .labelMedium
                                    ?.copyWith(
                                      color: colorScheme.primary,
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            ),
                            for (final root in customFolders)
                              ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                ),
                                leading: Icon(
                                  widget.localMusic.unavailableFolders.contains(
                                        root,
                                      )
                                      ? Icons.folder_off_rounded
                                      : Icons.library_music_rounded,
                                  size: 20,
                                  color:
                                      widget.localMusic.unavailableFolders
                                          .contains(root)
                                      ? colorScheme.error
                                      : colorScheme.primary,
                                ),
                                title: Text(
                                  _folderDisplayName(root),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  widget.localMusic.unavailableFolders.contains(
                                        root,
                                      )
                                      ? '$root（目录不可访问）'
                                      : root,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style:
                                      widget.localMusic.unavailableFolders
                                          .contains(root)
                                      ? TextStyle(color: colorScheme.error)
                                      : null,
                                ),
                                trailing: IconButton(
                                  tooltip: '移除目录',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                  ),
                                  onPressed: () =>
                                      widget.localMusic.removeFolder(root),
                                ),
                              ),
                            const Divider(height: 12),
                          ],
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                            child: Text(
                              '取消勾选的文件夹将从本地音乐中排除（例如录音文件夹），'
                              '其子目录中的音频也不会显示。',
                              style: Theme.of(sheetContext).textTheme.bodySmall
                                  ?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                            ),
                          ),
                          if (folders.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(24),
                              child: Center(
                                child: Text(
                                  '未扫描到任何音频文件夹',
                                  style: Theme.of(sheetContext)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                ),
                              ),
                            )
                          else
                            for (
                              var index = 0;
                              index < folders.length;
                              index++
                            ) ...[
                              if (index > 0)
                                Divider(
                                  height: 1,
                                  indent: 56,
                                  color: colorScheme.outlineVariant.withValues(
                                    alpha: .3,
                                  ),
                                ),
                              Builder(
                                builder: (context) {
                                  final entry = folders[index];
                                  final folder = entry.folder;
                                  final directlyExcluded = widget.localMusic
                                      .isFolderExcludedDirectly(folder);
                                  final inheritedFrom = directlyExcluded
                                      ? null
                                      : widget.localMusic.excludedAncestorOf(
                                          folder,
                                        );
                                  final excluded =
                                      directlyExcluded || inheritedFrom != null;
                                  final subtitleText = inheritedFrom != null
                                      ? '已随上级目录「${_folderDisplayName(inheritedFrom)}」排除 · ${entry.count} 首'
                                      : '$folder · ${entry.count} 首';
                                  return CheckboxListTile(
                                    value: !excluded,
                                    onChanged: inheritedFrom != null
                                        ? null
                                        : (checked) => widget.localMusic
                                              .setFolderExcluded(
                                                folder,
                                                checked != true,
                                              ),
                                    controlAffinity:
                                        ListTileControlAffinity.leading,
                                    secondary: Icon(
                                      excluded
                                          ? Icons.folder_off_rounded
                                          : Icons.folder_rounded,
                                      color: excluded
                                          ? colorScheme.outline
                                          : colorScheme.primary.withValues(
                                              alpha: .8,
                                            ),
                                    ),
                                    title: Text(
                                      _folderDisplayName(folder),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: excluded
                                            ? colorScheme.onSurfaceVariant
                                            : colorScheme.onSurface,
                                      ),
                                    ),
                                    subtitle: Text(
                                      subtitleText,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(sheetContext)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                    ),
                                  );
                                },
                              ),
                            ],
                        ],
                      ),
                    ),
                    if (excludedCount > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
                        child: Text(
                          '已排除 $excludedCount 个文件夹',
                          style: Theme.of(sheetContext).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.primary),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final page = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        automaticallyImplyLeading:
            !widget.embedded && !widget.dense && !widget.titleInTopBar,
        toolbarHeight: widget.titleInTopBar
            ? 0
            : (widget.dense ? 56 : (widget.embedded ? 66 : kToolbarHeight)),
        titleTextStyle:
            (widget.dense
                    ? Theme.of(context).textTheme.titleLarge
                    : Theme.of(context).textTheme.headlineSmall)
                ?.copyWith(
                  fontWeight: FontWeight.w900,
                  letterSpacing: -.6,
                  color: colorScheme.onSurface,
                ),
        // 标题归外壳顶栏时整条标题栏收起（docs §2.5 A2）。
        title: widget.titleInTopBar
            ? const SizedBox.shrink()
            : const Text('本地音乐'),
        actions: [
          AnimatedBuilder(
            animation: widget.localMusic,
            builder: (context, _) {
              if (widget.localMusic.isScanning) {
                return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                );
              }
              if (!widget.localMusic.isSupportedPlatform ||
                  (!widget.localMusic.isDesktopMode &&
                      !widget.localMusic.hasPermission)) {
                return const SizedBox.shrink();
              }
              return Row(
                children: [
                  if (widget.localMusic.isDesktopMode)
                    IconButton(
                      tooltip: '导入音频文件',
                      onPressed: () => _importAudioFiles(),
                      icon: const Icon(Icons.library_add_outlined),
                    ),
                  IconButton(
                    tooltip: '扫描目录设置',
                    onPressed: _showFolderFilterSheet,
                    icon: const Icon(Icons.rule_folder_rounded),
                  ),
                  IconButton(
                    tooltip: '重新扫描',
                    onPressed: () async {
                      final ok = await widget.localMusic.scanLocalMusic();
                      if (!mounted) return;
                      if (ok) {
                        Toast.success('扫描完成');
                      } else if (widget
                          .localMusic
                          .unavailableFolders
                          .isNotEmpty) {
                        Toast.error('部分或全部音乐目录不可访问，请检查目录路径或外接存储');
                      } else {
                        Toast.error('扫描失败，请检查目录权限后重试');
                      }
                    },
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              );
            },
          ),
        ],
      ),
      body: AdaptiveContentPadding(
        child: AnimatedBuilder(
          animation: widget.localMusic,
          builder: (context, _) {
            // 非支持平台提示不支持
            if (!widget.localMusic.isSupportedPlatform) {
              return _buildEmptyState(
                context,
                colorScheme,
                icon: Icons.phone_android_rounded,
                title: '当前平台暂不支持本地音乐',
                subtitle: '可在 Android 与桌面端扫描本地音频文件',
              );
            }

            // 桌面端尚未添加任何音乐目录
            if (widget.localMusic.isDesktopMode &&
                widget.localMusic.customFolders.isEmpty &&
                widget.localMusic.songs.isEmpty &&
                !widget.localMusic.followsDownloads) {
              return _buildEmptyState(
                context,
                colorScheme,
                icon: Icons.folder_open_rounded,
                title: '还没有本地音乐',
                subtitle:
                    '扫一个音乐目录，或者直接把音频文件拖进窗口；'
                    '支持 ${LocalMusicController.supportedFormatsLabel}',
                action: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _addDesktopFolder,
                      icon: const Icon(Icons.folder_open_rounded),
                      label: const Text('选择文件夹'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _importAudioFiles(),
                      icon: const Icon(Icons.library_add_outlined),
                      label: const Text('导入音频文件'),
                    ),
                  ],
                ),
              );
            }

            // Android 未授权状态
            if (!widget.localMusic.isDesktopMode &&
                !widget.localMusic.hasPermission) {
              return _buildEmptyState(
                context,
                colorScheme,
                icon: Icons.lock_outline_rounded,
                title: '需要音频访问权限',
                subtitle: '授予音频访问权限后，即可扫描并播放设备上的本地音乐',
                action: FilledButton.icon(
                  onPressed: _requestPermission,
                  icon: const Icon(Icons.security_rounded),
                  label: const Text('授予权限'),
                ),
              );
            }

            final allSongs = widget.localMusic.songs;
            final filteredSongs = _filteredLocalSongs(allSongs);

            return Column(
              children: [
                if (widget.localMusic.downloadScanIncomplete)
                  const ListTile(
                    leading: Icon(Icons.warning_amber_rounded),
                    title: Text('下载目录扫描不完整'),
                    subtitle: Text('请在「已下载」中检查文件与目录权限。'),
                  ),
                if (widget.localMusic.unavailableFolders.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Material(
                      color: colorScheme.errorContainer.withValues(alpha: .72),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 20,
                              color: colorScheme.onErrorContainer,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '有 ${widget.localMusic.unavailableFolders.length} 个本地目录暂不可访问（可能已移动或外接设备断开）',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: colorScheme.onErrorContainer,
                                    ),
                              ),
                            ),
                            TextButton(
                              onPressed: _showFolderFilterSheet,
                              child: const Text('管理'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                // 歌曲数显示
                if (allSongs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                    child: Row(
                      children: [
                        const Expanded(child: AppSectionHeader(title: '本地歌曲')),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.primary.withValues(alpha: .1),
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                          child: Text(
                            '${allSongs.length} 首',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: colorScheme.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ),
                      ],
                    ),
                  ),
                // 搜索栏
                if (allSongs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                    child: AppPanel(
                      borderRadius: AppRadius.md,
                      padding: EdgeInsets.zero,
                      child: TextField(
                        controller: _searchController,
                        decoration: InputDecoration(
                          hintText: '检索本地音乐...',
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  onPressed: () => _searchController.clear(),
                                  icon: const Icon(Icons.clear_rounded),
                                )
                              : null,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 11,
                          ),
                        ),
                      ),
                    ),
                  ),
                // 删除确认（页内内联，不用对话框：Windows 下 AlertDialog 的按钮点不动）
                if (_pendingRemoval != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: Row(
                      children: [
                        Icon(
                          _pendingRemoval!.deleteFile
                              ? Icons.delete_forever_rounded
                              : Icons.remove_circle_outline_rounded,
                          size: 18,
                          color: colorScheme.error,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _pendingRemoval!.deleteFile
                                ? '删除「${_pendingRemoval!.song.title}」？会同时删掉磁盘上的音频文件，不可恢复。'
                                : '从音乐库移除「${_pendingRemoval!.song.title}」？文件仍留在磁盘，重新导入即可恢复。',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _confirmRemoval,
                          style: FilledButton.styleFrom(
                            backgroundColor: colorScheme.error,
                            foregroundColor: colorScheme.onError,
                            minimumSize: const Size(0, 38),
                          ),
                          child: Text(_pendingRemoval!.deleteFile ? '删除' : '移除'),
                        ),
                        const SizedBox(width: 4),
                        TextButton(
                          onPressed: () => setState(() => _pendingRemoval = null),
                          child: const Text('取消'),
                        ),
                      ],
                    ),
                  ),
                // 歌曲列表
                Expanded(
                  child: widget.localMusic.isScanning
                      ? const Center(child: CircularProgressIndicator())
                      : filteredSongs.isEmpty
                      ? _buildEmptyState(
                          context,
                          colorScheme,
                          icon: Icons.library_music_rounded,
                          title: allSongs.isEmpty ? '未找到本地音乐' : '没有检索到匹配的歌曲',
                          subtitle: allSongs.isEmpty
                              ? widget.localMusic.followsDownloads
                                    ? '下载的音乐会自动显示，也可以在右上角添加文件夹'
                                    : '设备上没有可播放的音频文件'
                              : '尝试其他关键词搜索',
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 2, 12, 120),
                          itemCount: filteredSongs.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            indent: 62,
                            endIndent: 4,
                            color: colorScheme.outlineVariant.withValues(
                              alpha: .7,
                            ),
                          ),
                          itemBuilder: (context, index) {
                            final song = filteredSongs[index];
                            return _LocalSongTile(
                              key: ValueKey(song.id),
                              song: song,
                              player: widget.player,
                              auth: widget.auth,
                              onTap: () => _playLocalSong(song, filteredSongs),
                              onRemoveFromLibrary: () =>
                                  _askRemoveFromLibrary(song),
                              onDeleteFile: () => _askDeleteFile(song),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
      bottomNavigationBar:
          (widget.auth == null || widget.embedded || widget.dense)
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: MiniPlayer(player: widget.player, auth: widget.auth!),
              ),
            ),
      extendBody: true,
    );

    final Widget wrapped = widget.localMusic.isDesktopMode
        ? DropTarget(
            onDragEntered: (_) => setState(() => _dragActive = true),
            onDragExited: (_) => setState(() => _dragActive = false),
            onDragDone: (detail) {
              if (mounted) setState(() => _dragActive = false);
              final paths = detail.files
                  .map((file) => file.path)
                  .toList(growable: false);
              unawaited(_importAudioFiles(droppedPaths: paths));
            },
            child: Stack(
              children: [page, if (_dragActive) _buildDropOverlay(context)],
            ),
          )
        : page;

    if (widget.embedded || widget.dense) return wrapped;
    return StatusBarOverlay(
      brightness: Theme.of(context).brightness,
      child: LiquidGlassBackground(child: wrapped),
    );
  }

  /// 拖拽中的提示层：整页浮一层玻璃 + 文案。
  Widget _buildDropOverlay(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: IgnorePointer(
        child: Container(
          color: scheme.surface.withValues(alpha: .72),
          alignment: Alignment.center,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.xl),
              border: Border.all(
                color: scheme.onSurface.withValues(alpha: .18),
                width: 1.4,
              ),
              color: scheme.surface.withValues(alpha: .9),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.file_download_outlined,
                  size: 34,
                  color: scheme.onSurface,
                ),
                const SizedBox(height: 10),
                Text(
                  '松手即导入本地音乐',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  LocalMusicController.supportedFormatsLabel,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    ColorScheme colorScheme, {
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? action,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 72,
              color: colorScheme.onSurfaceVariant.withValues(alpha: .5),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[const SizedBox(height: 24), action],
          ],
        ),
      ),
    );
  }
}

/// 取文件夹显示名：优先末级目录名，顶层存储目录（末级为 `0`）显示完整路径。
String _folderDisplayName(String folder) {
  final separator = folder.contains('\\') ? '\\' : '/';
  final segments = folder.split(separator).where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return folder;
  final last = segments.last;
  if (last == '0' || last == 'storage') return folder;
  return last;
}

class _PendingRemoval {
  const _PendingRemoval(this.song, {required this.deleteFile});

  final Song song;

  /// true = 连磁盘文件一起删；false = 只从音乐库移除。
  final bool deleteFile;
}

class _LocalSongTile extends StatelessWidget {
  const _LocalSongTile({
    super.key,
    required this.song,
    required this.player,
    required this.onTap,
    required this.onRemoveFromLibrary,
    required this.onDeleteFile,
    this.auth,
  });

  final Song song;
  final PlayerController player;
  final VoidCallback onTap;

  /// 仅从音乐库移除（不动磁盘文件），由页面弹页内确认条。
  final VoidCallback onRemoveFromLibrary;

  /// 从音乐库移除并删除磁盘文件，由页面弹页内确认条。
  final VoidCallback onDeleteFile;
  final AuthController? auth;

  /// 右键菜单里的「在所在文件夹中显示」：本地歌曲的 id 就是文件路径。
  Future<void> _revealInFolder() async {
    final path = song.id;
    try {
      if (Platform.isWindows) {
        await Process.run('explorer', ['/select,', path]);
      } else if (Platform.isMacOS) {
        final ok = await MacosSystemService.revealInFinder(path);
        if (!ok) await Process.run('open', ['-R', path]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [File(path).parent.path]);
      }
    } catch (error) {
      Toast.error('打不开所在文件夹：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final key = trackKey(song);
    final trailing = Platform.isMacOS
        ? IconButton(
            tooltip: '在访达中显示',
            icon: const Icon(Icons.folder_open_rounded, size: 20),
            onPressed: () => MacosSystemService.revealInFinder(song.id),
          )
        : null;
    final artwork = Artwork(url: song.coverUrl, size: 44);
    return ListenableSelector<({bool isCurrent, bool isPlaying})>(
      listenable: player.playbackTrackNotifier,
      selector: () {
        final track = player.playbackTrackNotifier.value;
        final isCurrent = track.key == key;
        return (isCurrent: isCurrent, isPlaying: isCurrent && track.isPlaying);
      },
      child: artwork,
      builder: (context, state, cachedArtwork) {
        final isCurrent = state.isCurrent;
        final isPlaying = state.isPlaying;
        return PlayTapTile(
          onPlay: onTap,
          songHash: song.hash,
          onSecondaryTapDown: (details) => showSongRowMenu(
            context: context,
            song: song,
            player: player,
            auth: auth,
            globalPosition: details.globalPosition,
            extraActions: [
              SongSheetAction(
                icon: Icons.folder_open_rounded,
                title: Platform.isMacOS ? '在访达中显示' : '在所在文件夹中显示',
                onTap: _revealInFolder,
              ),
              SongSheetAction(
                icon: Icons.remove_circle_outline_rounded,
                title: '从音乐库移除',
                danger: true,
                onTap: onRemoveFromLibrary,
              ),
              SongSheetAction(
                icon: Icons.delete_forever_rounded,
                title: '从音乐库移除并删掉文件',
                danger: true,
                onTap: onDeleteFile,
              ),
            ],
          ),
          builder: (context, hovered, selected) {
            return ListTile(
              tileColor: selected
                  ? colorScheme.onSurface.withValues(alpha: .06)
                  : (hovered
                        ? colorScheme.onSurface.withValues(alpha: .04)
                        : null),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 3,
              ),
              minVerticalPadding: 8,
              leading: SizedBox(
                width: 44,
                height: 44,
                child: Stack(
                  children: [
                    cachedArtwork!,
                    if (isCurrent)
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Center(
                          child: NowPlayingBadge(
                            active: true,
                            playing: isPlaying,
                            color: Colors.white,
                            size: 16,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              title: Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                  color: isCurrent ? colorScheme.primary : colorScheme.onSurface,
                ),
              ),
              subtitle: Text(
                song.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isCurrent
                      ? colorScheme.primary.withValues(alpha: .7)
                      : colorScheme.onSurfaceVariant,
                ),
              ),
              trailing: trailing,
            );
          },
        );
      },
    );
  }
}
