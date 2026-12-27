import 'package:flutter/material.dart';

import '../design_tokens.dart';
import '../widgets/glass_page.dart';

/// 「播放列表」总页：把最近播放、已下载、本地音乐三块收进同一个入口。
///
/// 左栏因此只剩五个 tab（首页 / 每日推荐 / 排行榜 / 播放列表 / 电台），
/// 三块内容各自仍是原来的页面，只是换了「页签 + 同一个外壳」。
class PlaylistsHubPage extends StatefulWidget {
  const PlaylistsHubPage({
    super.key,
    required this.history,
    required this.downloads,
    required this.local,
    this.initialTab = 0,
  });

  final Widget history;
  final Widget downloads;
  final Widget local;
  final int initialTab;

  @override
  State<PlaylistsHubPage> createState() => _PlaylistsHubPageState();
}

class _PlaylistsHubPageState extends State<PlaylistsHubPage> {
  static const _labels = ['最近播放', '已下载', '本地音乐'];

  late int _tab = widget.initialTab.clamp(0, _labels.length - 1);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 18, 8),
          child: Row(
            children: [
              const SizedBox(width: 4),
              Expanded(
                child: GlassChipBar(
                  labels: _labels,
                  selectedIndex: _tab,
                  leadingIcon: Icons.queue_music_rounded,
                  onSelected: (index) => setState(() => _tab = index),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: scheme.onSurface.withValues(alpha: .06),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  border: Border.all(
                    color: scheme.onSurface.withValues(alpha: .08),
                  ),
                ),
                child: Text(
                  '播放列表',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _tab,
            children: [widget.history, widget.downloads, widget.local],
          ),
        ),
      ],
    );
  }
}
