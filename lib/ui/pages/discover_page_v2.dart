import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/player_controller.dart';
import '../design_tokens.dart';
import '../layout/skeleton.dart';
import '../widgets/toast.dart';
import 'source_catalog_page.dart';
import '../navigation/content_route.dart';

/// Cielora 发现页（按 docs/information-architecture.md §2.2 落地）。
///
/// 版面契约（用户 2026-12-28 定稿）：
/// 1. **一屏放完** 8 个一级模块，4 列 × 2 行，卡片 249 方形。
/// 2. 分两区：榜单（热歌 / 新歌 / 飙升 / 全部榜单）、歌单与分类（推荐歌单 / 歌单分类 / 歌手 / 曲风）。
/// 3. 卡片右上角状态灯：绿 = 当前源都能取到；黄 = 部分源取不到。
/// 4. **加减模块只调卡片尺寸，不重做版面**——尺寸对照表见文档 §2.2.1。
///
/// 这一版是版面骨架：四个榜单/歌单入口已接到现有二级页，
/// 「歌单分类 / 歌手 / 曲风」三个依赖源标签能力的模块先给明确提示，不放空壳。
class DiscoverPageV2 extends StatelessWidget {
  const DiscoverPageV2({super.key, required this.player, required this.auth});

  final PlayerController player;
  final AuthController auth;

  // ---- 网格常量：加减模块时只改这里 ----
  /// 当前列数（8 个模块 → 4 列 × 2 行）。
  static const int _columns = 4;

  /// 卡片行间距。
  static const double _gap = LayoutSkeleton.gridGap;

  void _openCatalog(
    BuildContext context, {
    required int tab,
    required String title,
  }) {
    Navigator.of(context).push(
      contentRoute<void>(
        title: title,
        builder: (_) => SourceCatalogPage(
          player: player,
          auth: auth,
          title: title,
          initialTab: tab,
          // 外壳已有播放条，这里不再自带一条。
          embedded: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final padding = SkeletonScope.breakpointOf(context).contentPadding;
    // 8 个模块必须在展示区一屏放完：卡宽会被内容区宽度撑大（窗口越宽 / 导航越窄，
    // 4 列卡越大），所以卡尺寸由「宽度」和「可用高度反算的上限」取小值。
    final screenHeight = MediaQuery.sizeOf(context).height;
    final availableHeight =
        screenHeight -
        LayoutSkeleton.topBarHeight -
        LayoutSkeleton.playerBarHeight;
    // 页标题 28 + 间距 20 + 两段小标题(24+12)*2 + 两行之间的 gap。
    const fixedHeight = 28 + 20 + (24 + 12) * 2 + _gap;
    final maxCardSize =
        ((availableHeight - padding.top - padding.bottom - fixedHeight) / 2)
            .clamp(120.0, 320.0);

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(padding.left, 22, padding.right, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 页标题
          SizedBox(
            height: 28,
            child: Row(
              children: [
                const Text(
                  '发现',
                  style: TextStyle(
                    fontSize: 20,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .2,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Text(
                  '按内容找歌 · 8 个模块，点开看各源内容',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          _Section(
            title: '榜单',
            subtitle: '按内容聚合，不按源分组',
            count: 4,
            columns: _columns,
            gap: _gap,
            maxCardSize: maxCardSize,
            cards: [
              _ModuleSpec(
                title: '最近热歌',
                caption: '各源热歌榜合成一张',
                kind: '榜单',
                colors: const [
                  Color(0xFF243049),
                  Color(0xFF4B5F80),
                  Color(0xFF7D8EA8),
                ],
                onTap: (ctx) => _openCatalog(ctx, tab: 0, title: '热歌榜'),
              ),
              _ModuleSpec(
                title: '新歌上架',
                caption: '按发行时间取最新',
                kind: '榜单',
                colors: const [
                  Color(0xFF33263D),
                  Color(0xFF5C4468),
                  Color(0xFF8B7396),
                ],
                onTap: (ctx) => _openCatalog(ctx, tab: 0, title: '新歌上架'),
              ),
              _ModuleSpec(
                title: '飙升榜',
                caption: '24 小时涨幅 · 部分源不提供',
                kind: '榜单',
                warning: true,
                colors: const [
                  Color(0xFF3A2C26),
                  Color(0xFF6B5044),
                  Color(0xFF9C8272),
                ],
                onTap: (ctx) => _openCatalog(ctx, tab: 0, title: '飙升榜'),
              ),
              _ModuleSpec(
                title: '全部榜单',
                caption: '按源列出所有榜单',
                kind: '索引',
                colors: const [
                  Color(0xFF1F2F33),
                  Color(0xFF3D5A5F),
                  Color(0xFF6B8A8D),
                ],
                onTap: (ctx) => _openCatalog(ctx, tab: 0, title: '全部榜单'),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _Section(
            title: '歌单与分类',
            subtitle: '细分类收进二级页做筛选',
            count: 4,
            columns: _columns,
            gap: _gap,
            maxCardSize: maxCardSize,
            cards: [
              _ModuleSpec(
                title: '推荐歌单',
                caption: '各源封面墙',
                kind: '歌单',
                colors: const [
                  Color(0xFF2A2F38),
                  Color(0xFF47505F),
                  Color(0xFF79839A),
                ],
                onTap: (ctx) => _openCatalog(ctx, tab: 1, title: '推荐歌单'),
              ),
              _ModuleSpec(
                title: '歌单分类',
                caption: '按标签筛歌单',
                kind: '歌单',
                colors: const [
                  Color(0xFF3B3630),
                  Color(0xFF63594B),
                  Color(0xFF94897A),
                ],
                onTap: (_) => Toast.info('歌单分类需要源返回歌单标签，接入后开放'),
              ),
              _ModuleSpec(
                title: '歌手',
                caption: '按字母 / 地区找歌手',
                kind: '索引',
                colors: const [
                  Color(0xFF2B3340),
                  Color(0xFF4A5567),
                  Color(0xFF7A8699),
                ],
                onTap: (_) => Toast.info('歌手分类需要源支持歌手目录，接入后开放'),
              ),
              _ModuleSpec(
                title: '曲风',
                caption: '流行 · 摇滚 · 电子…',
                kind: '索引',
                warning: true,
                colors: const [
                  Color(0xFF39303A),
                  Color(0xFF5F4D5F),
                  Color(0xFF8F7D8D),
                ],
                onTap: (_) => Toast.info('曲风依赖源返回曲风标签，接入后开放'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ==================================================================== 分区

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.subtitle,
    required this.count,
    required this.columns,
    required this.gap,
    required this.cards,
    this.maxCardSize,
  });

  final String title;
  final String subtitle;
  final int count;
  final int columns;
  final double gap;
  final List<_ModuleSpec> cards;

  /// 卡片边长上限（按可用高度反算），保证两行一屏放完；null = 只按宽度算。
  final double? maxCardSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 24,
          child: Row(
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .2,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              Text(
                '$count 个模块',
                style: TextStyle(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant.withValues(alpha: .7),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final byWidth =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            final size = maxCardSize == null
                ? byWidth
                : math.min(byWidth, maxCardSize!);
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final card in cards)
                  SizedBox(
                    width: size,
                    height: size,
                    child: _ModuleCard(spec: card),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

// ==================================================================== 模块卡

class _ModuleSpec {
  const _ModuleSpec({
    required this.title,
    required this.caption,
    required this.kind,
    required this.colors,
    required this.onTap,
    this.warning = false,
  });

  final String title;
  final String caption;

  /// 左上角类别标签：榜单 / 歌单 / 索引。
  final String kind;

  final List<Color> colors;

  /// 部分源取不到时置黄灯。
  final bool warning;

  final void Function(BuildContext context) onTap;
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({required this.spec});

  final _ModuleSpec spec;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => spec.onTap(context),
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: spec.colors,
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x05000000),
                    Color(0x75000000),
                    Color(0xB8000000),
                  ],
                  stops: [0.30, 0.66, 1],
                ),
              ),
            ),
            // 左上类别标签
            Positioned(
              left: 14,
              top: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0x29FFFFFF),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: const Color(0x38FFFFFF)),
                ),
                child: Text(
                  spec.kind,
                  style: const TextStyle(
                    fontSize: 10,
                    height: 1.3,
                    letterSpacing: .4,
                    color: Color(0xFFF2F4F7),
                  ),
                ),
              ),
            ),
            // 右上状态灯
            Positioned(
              right: 14,
              top: 15,
              child: _StatusDot(warning: spec.warning),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 0, 15, 14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    spec.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    spec.caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: Color(0xD9FFFFFF),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.warning});

  final bool warning;

  @override
  Widget build(BuildContext context) {
    final color = warning ? const Color(0xFFF5A623) : const Color(0xFF34C759);
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(color: color.withValues(alpha: .28), spreadRadius: 3),
        ],
      ),
    );
  }
}
