import 'package:flutter/material.dart';

import '../../sources/source_collection.dart';
import '../design_tokens.dart';
import 'retryable_network_image.dart';

/// 歌手 / 专辑 / 歌单这类「集合」结果的卡片。
///
/// 搜索结果与榜单页共用同一个样子：封面 + 标题 + 一行副标题。
/// [round] 用于歌手（头像裁成圆形），[badge] 是来源角标（哪个音源给的）。
class SourceCollectionCard extends StatelessWidget {
  const SourceCollectionCard({
    super.key,
    required this.collection,
    required this.onTap,
    this.round = false,
    this.badge,
  });

  final SourceCollection collection;
  final VoidCallback onTap;
  final bool round;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subtitle = collection.subtitle?.trim();
    final parts = <String>[
      if (badge != null && badge!.trim().isNotEmpty) badge!.trim(),
      if (subtitle != null && subtitle.isNotEmpty) subtitle,
    ];
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(round ? 999 : AppRadius.md),
              child: collection.coverUrl == null
                  ? Container(
                      color: scheme.onSurface.withValues(alpha: .06),
                      child: Icon(
                        round
                            ? Icons.person_rounded
                            : Icons.queue_music_rounded,
                        color: scheme.onSurfaceVariant,
                      ),
                    )
                  : RetryableNetworkImage(
                      url: collection.coverUrl!,
                      placeholderBuilder: (_) => Container(
                        color: scheme.onSurface.withValues(alpha: .06),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            collection.title.isEmpty ? '未命名' : collection.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          if (parts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                parts.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
