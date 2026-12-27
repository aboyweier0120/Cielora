import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../services/music_api.dart';
import '../pages/login_page.dart';
import 'liquid_glass_ui.dart';

/// 账号入口。
///
/// 桌面端把账号挂在左栏品牌标上（鼠标移上去提示「登录」），
/// 移动端仍然走顶栏按钮。两处共用同一套行为：
/// 游客 → 登录页；已登录 → 玻璃账号面板（昵称 + 退出登录）。
Future<void> openAccountEntry(
  BuildContext context, {
  required AuthController auth,
  required MusicApi api,
}) async {
  if (!auth.isLoggedIn) {
    await LoginPage.open(context, auth: auth, api: api);
    return;
  }
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => _AccountSheet(auth: auth),
  );
}

class _AccountSheet extends StatelessWidget {
  const _AccountSheet({required this.auth});

  final AuthController auth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final nickname = auth.session?.nickname ?? '已登录';

    return LiquidGlassSheetContainer(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: scheme.onSurface.withValues(alpha: .08),
                child: Icon(
                  Icons.person_rounded,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(nickname, style: textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      '云端歌单与收藏同步走这个账号',
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () async {
                Navigator.of(context).pop();
                await auth.logout();
              },
              icon: const Icon(Icons.logout_rounded, size: 18),
              label: const Text('退出登录'),
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: Text(
              '退出后仍可用本地音乐、插件音源与全部播放功能',
              style: textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
