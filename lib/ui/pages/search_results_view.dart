import 'package:flutter/material.dart';

import '../../controllers/player_controller.dart';
import '../../models/music_models.dart';
import '../../sources/source_runtime.dart';
import '../layout/skeleton.dart';
import '../widgets/app_feedback.dart';
import '../widgets/app_section.dart';
import '../widgets/glass_page.dart';
import '../widgets/toast.dart';

/// 搜索结果的类型。
///
/// 只要这四类：歌词与 MV 明确不要（用户 2026-12-27 定的），
/// 因为歌词已经从取链通道里拿得到，MV 与「放歌」这件事不是一条路。
enum SearchResultType { song, album, artist, playlist }

extension SearchResultTypeLabel on SearchResultType {
  String get label => switch (this) {
    SearchResultType.song => '单曲',
    SearchResultType.album => '专辑',
    SearchResultType.artist => '歌手',
    SearchResultType.playlist => '歌单',
  };

  /// 这类结果当前能不能真的查。
  ///
  /// 插件协议里只有 `search` 稳定回归单曲；专辑/歌手/歌单要靠
  /// `getArtistWorks` / `getPlaylistDetail` 这类入口，等 M1-4 之后补齐。
  bool get hasSource => this == SearchResultType.song;
}

/// 内容区里的搜索结果视图。
///
/// 它**不是独立页面**：外壳进入「搜索态」时把它放进右侧内容区，
/// 导航栏选中项保持不变，返回键由顶栏的返回箭头 / Esc 提供（PRD FR-04）。
class SearchResultsView extends StatefulWidget {
  const SearchResultsView({
    super.key,
    required this.player,
    required this.query,
    this.refreshTick,
  });

  final PlayerController player;

  /// 顶栏输入框里已提交的关键词。空串表示还没提交过。
  final String query;

  /// 同一个关键词又按了一次回车时自增：靠它触发重搜。
  final ValueNotifier<int>? refreshTick;

  @override
  State<SearchResultsView> createState() => _SearchResultsViewState();
}

class _SearchResultsViewState extends State<SearchResultsView> {
  SearchResultType _type = SearchResultType.song;
  List<Song> _songs = const <Song>[];
  bool _loading = false;
  String? _error;
  int _serial = 0;

  @override
  void initState() {
    super.initState();
    widget.refreshTick?.addListener(_onRefreshRequested);
    if (widget.query.trim().isNotEmpty) _runSearch();
  }

  @override
  void didUpdateWidget(covariant SearchResultsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      oldWidget.refreshTick?.removeListener(_onRefreshRequested);
      widget.refreshTick?.addListener(_onRefreshRequested);
    }
    // 提交式：关键词变了就是用户回车了，立刻搜，不再做边输边搜的防抖。
    if (oldWidget.query != widget.query) _runSearch();
  }

  @override
  void dispose() {
    widget.refreshTick?.removeListener(_onRefreshRequested);
    super.dispose();
  }

  void _onRefreshRequested() {
    if (mounted) _runSearch();
  }

  Future<void> _runSearch() async {
    final keyword = widget.query.trim();
    final serial = ++_serial;
    if (keyword.isEmpty) {
      if (mounted) {
        setState(() {
          _songs = const <Song>[];
          _loading = false;
          _error = null;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // 只走用户自己导入的插件，不回退任何内置接口——这是本项目的底线。
      final songs = await SourceRuntime.search(keyword);
      if (!mounted || serial != _serial) return;
      setState(() {
        _songs = songs;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || serial != _serial) return;
      setState(() {
        _songs = const <Song>[];
        _loading = false;
        _error = '这次没搜到，可能是音源临时限流或网络抖动。稍等一下再试。';
      });
    }
  }

  Future<void> _play(Song song) async {
    if (song.needsVip) {
      Toast.info('「${song.title}」是会员曲目，插件取不到免费地址；换一首试试');
      return;
    }
    try {
      await widget.player.playSong(song, queue: _songs);
    } catch (_) {
      Toast.error('这首歌没播起来：音源可能限流，或这首插件的地址已失效');
    }
  }

  @override
  Widget build(BuildContext context) {
    final breakpoint = SkeletonScope.breakpointOf(context);
    final padding = breakpoint.contentPadding;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            padding.left,
            LayoutSkeleton.spaceXs,
            padding.right,
            LayoutSkeleton.spaceXs,
          ),
          child: Row(
            children: [
              // 只留四个类型，不再挂「全部音源 · N 个」胶囊（用户 2026-12-27 定）。
              AppSegmentedControl<SearchResultType>(
                values: SearchResultType.values,
                selected: _type,
                labelBuilder: (value) => value.label,
                onSelected: (value) => setState(() => _type = value),
                expanded: false,
              ),
            ],
          ),
        ),
        Expanded(child: _buildBody(breakpoint)),
      ],
    );
  }

  Widget _buildBody(SkeletonBreakpoint breakpoint) {
    if (!_type.hasSource) {
      return AppEmptyState(
        icon: Icons.tune_rounded,
        title: '「${_type.label}」这类结果还没接上',
        subtitle: '插件协议里目前只有单曲搜索是通的。\n切到「单曲」能搜到就能播；其余三类等音源通道补齐后再开。',
      );
    }
    if (widget.query.trim().isEmpty) {
      return const AppEmptyState(
        icon: Icons.search_rounded,
        title: '输入关键词开始搜',
        subtitle: '搜索只走你自己导入的音源，输入歌手或歌名都可以',
      );
    }
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return AppEmptyState(
        icon: Icons.wifi_off_rounded,
        title: '没搜成',
        subtitle: _error,
        action: FilledButton.tonal(
          onPressed: _runSearch,
          child: const Text('再试一次'),
        ),
      );
    }
    if (_songs.isEmpty) {
      return AppEmptyState(
        icon: Icons.search_off_rounded,
        title: '没有找到「${widget.query.trim()}」',
        subtitle: '换个写法试试，或者少打几个字（插件对关键词比较敏感）',
      );
    }

    final currentId = widget.player.currentSong?.id;
    final list = ListView.builder(
      padding: EdgeInsets.fromLTRB(
        breakpoint.contentPadding.left,
        0,
        breakpoint.contentPadding.right,
        LayoutSkeleton.spaceL,
      ),
      itemCount: _songs.length,
      itemBuilder: (context, index) {
        final song = _songs[index];
        return GlassSongRow(
          song: song,
          index: index + 1,
          active: song.id == currentId,
          playing: widget.player.isPlaying,
          onTap: () => _play(song),
        );
      },
    );

    final maxWidth = breakpoint.listMaxWidth;
    if (maxWidth == null) return list;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: list,
      ),
    );
  }
}
