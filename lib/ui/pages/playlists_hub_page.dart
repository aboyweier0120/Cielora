import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../services/music_api.dart';
import '../design_tokens.dart';
import '../widgets/glass_page.dart';
import '../widgets/toast.dart';
import 'login_page.dart';

/// 「我的」页：顶部账号卡 + 「已下载 / 本地音乐」两段。
///
/// 「收藏」「歌单」两段要等结构期第 3 步的本地收藏存储落地后再加进来：
/// 现在红心只认云端登录态，先把这两段挂出来会是空壳或假数据。
/// 到那时这一段会变成「收藏 / 歌单 / 本地音乐」三段，并把「已下载」
/// 并进本地音乐的筛选里。
class PlaylistsHubPage extends StatefulWidget {
  const PlaylistsHubPage({
    super.key,
    required this.api,
    required this.auth,
    required this.downloads,
    required this.local,
    this.initialTab = 0,
  });

  final MusicApi api;
  final AuthController auth;
  final Widget downloads;
  final Widget local;
  final int initialTab;

  @override
  State<PlaylistsHubPage> createState() => _PlaylistsHubPageState();
}

class _PlaylistsHubPageState extends State<PlaylistsHubPage> {
  static const _labels = ['已下载', '本地音乐'];

  late int _tab = widget.initialTab.clamp(0, _labels.length - 1);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
          child: _AccountCard(
            auth: widget.auth,
            onLogin: () => LoginPage.open(
              context,
              auth: widget.auth,
              api: widget.api,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 18, 8),
          child: GlassChipBar(
            labels: _labels,
            selectedIndex: _tab,
            leadingIcon: Icons.folder_special_rounded,
            onSelected: (index) => setState(() => _tab = index),
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _tab,
            children: [widget.downloads, widget.local],
          ),
        ),
      ],
    );
  }
}

/// 账号卡（线框 图3）：左边头像与昵称，右边「登录网易云」实心按钮 +
/// 「QQ 音乐 · 即将支持」虚线占位。占位按钮只提示，不发任何请求。
class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.auth, required this.onLogin});

  final AuthController auth;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final loggedIn = auth.isLoggedIn;
    final nickname = auth.session?.nickname;
    final avatarUrl = auth.session?.avatarUrl;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: .045),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: scheme.onSurface.withValues(alpha: .06)),
      ),
      child: Row(
        children: [
          ClipOval(
            child: SizedBox.square(
              dimension: 44,
              child: avatarUrl == null || avatarUrl.isEmpty
                  ? Container(
                      color: scheme.onSurface.withValues(alpha: .08),
                      child: Icon(
                        Icons.person_rounded,
                        size: 24,
                        color: scheme.onSurfaceVariant,
                      ),
                    )
                  : Image.network(
                      avatarUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        color: scheme.onSurface.withValues(alpha: .08),
                        child: Icon(
                          Icons.person_rounded,
                          size: 24,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  loggedIn ? (nickname ?? '网易云用户') : '未登录',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  loggedIn ? '已登录网易云 · 收藏与歌单来自云端' : '登录后可导入网易云的喜欢、歌单与云盘',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (!loggedIn)
            FilledButton(
              onPressed: onLogin,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('登录网易云'),
            ),
          const SizedBox(width: 8),
          _QQPlaceholder(enabled: loggedIn),
        ],
      ),
    );
  }
}

class _QQPlaceholder extends StatelessWidget {
  const _QQPlaceholder({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: 'QQ 音乐登录还没做：后续版本再接「我喜欢」、歌单与用户信息',
      child: OutlinedButton(
        onPressed: () => Toast.show('QQ 音乐登录即将支持'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          side: BorderSide(
            color: scheme.onSurface.withValues(alpha: .18),
            style: BorderStyle.solid,
          ),
          textStyle: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        child: const Text('QQ 音乐 · 即将支持'),
      ),
    );
  }
}
