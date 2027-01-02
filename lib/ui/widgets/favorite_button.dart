import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../models/music_models.dart';
import 'state_selector.dart';
import 'toast.dart';

/// 收藏按钮的两种形态：
/// - [FavoriteIconButton]：用于歌曲列表行尾（播放队列、专辑/歌单曲目）。
/// - [FavoriteBadge]：小圆形角标，叠加在迷你播放器的黑胶唱片上。
///
/// 两者共用同一套交互：展示当前收藏状态、点击切换、失败回滚并提示。
class FavoriteAction {
  const FavoriteAction._();

  /// 当前歌曲是否已收藏。
  static bool isLiked(AuthController auth, Song song) => auth.isLiked(song);

  /// 是否允许操作：红心只写本地，任何音源都能收藏（PRD §4.7）。
  static bool canToggle(Song song) => song.hash.trim().isNotEmpty;

  /// 执行收藏/取消收藏：只落本地，不登录也能用、不调用云端接口。
  static Future<void> toggle(
    BuildContext context,
    AuthController auth,
    Song song,
  ) async {
    if (!canToggle(song)) {
      Toast.info('这首歌缺少标识，暂时无法收藏');
      return;
    }
    try {
      await auth.toggleLike(song);
    } catch (_) {
      if (!context.mounted) return;
      Toast.error('收藏没保存成功，请稍后重试');
    }
  }
}

/// 列表行尾的收藏图标按钮。
class FavoriteIconButton extends StatelessWidget {
  const FavoriteIconButton({
    super.key,
    required this.song,
    required this.auth,
    this.size = 40,
    this.iconSize = 20,
    // 默认 compact 是给列表行用的（行高紧）。播放条这种要精确对齐的场合，
    // 必须传 standard：compact 会给按钮外框多留 8px，把整组控件撑歪。
    this.density = VisualDensity.compact,
  });

  final Song song;
  final AuthController auth;
  final double size;
  final double iconSize;
  final VisualDensity density;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListenableSelector<({bool liked, bool enabled})>(
      listenable: auth,
      selector: () => (
        liked: FavoriteAction.isLiked(auth, song),
        enabled: FavoriteAction.canToggle(song) && !auth.isLikePending(song),
      ),
      builder: (context, state, _) {
        final liked = state.liked;
        final enabled = state.enabled;
        return Tooltip(
          message: liked ? '取消收藏' : '收藏',
          child: IconButton(
            onPressed: enabled
                ? () => FavoriteAction.toggle(context, auth, song)
                : null,
            iconSize: iconSize,
            visualDensity: density,
            constraints: BoxConstraints.tightFor(width: size, height: size),
            padding: EdgeInsets.zero,
            icon: Icon(
              liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              color: liked
                  ? Colors.redAccent
                  : colorScheme.onSurfaceVariant.withValues(alpha: .78),
            ),
          ),
        );
      },
    );
  }
}

/// 叠加在迷你播放器唱片右上角的收藏角标。
class FavoriteBadge extends StatelessWidget {
  const FavoriteBadge({
    super.key,
    required this.song,
    required this.auth,
    this.size = 22,
  });

  final Song song;
  final AuthController auth;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ListenableSelector<({bool liked, bool enabled})>(
      listenable: auth,
      selector: () => (
        liked: FavoriteAction.isLiked(auth, song),
        enabled: FavoriteAction.canToggle(song) && !auth.isLikePending(song),
      ),
      builder: (context, state, _) {
        final liked = state.liked;
        final enabled = state.enabled;
        return Tooltip(
          message: liked ? '取消收藏' : '收藏',
          child: Material(
            color: (isDark ? const Color(0xFF1E2433) : Colors.white).withValues(
              alpha: .92,
            ),
            // 2dp 与唱片背景同色的描边：角标压在进度环上时形成清晰分层，
            // 避免看起来像「糊在环上」。
            shape: CircleBorder(
              side: BorderSide(
                color: isDark
                    ? const Color(0xFF11161F)
                    : Colors.white.withValues(alpha: .95),
                width: 2,
              ),
            ),
            elevation: 2,
            shadowColor: Colors.black.withValues(alpha: .28),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: enabled
                  ? () => FavoriteAction.toggle(context, auth, song)
                  : null,
              child: SizedBox.square(
                dimension: size,
                child: Center(
                  child: Icon(
                    liked
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    size: size * .62,
                    color: liked
                        ? Colors.redAccent
                        : (enabled
                              ? colorScheme.onSurfaceVariant
                              : colorScheme.onSurfaceVariant.withValues(
                                  alpha: .4,
                                )),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
