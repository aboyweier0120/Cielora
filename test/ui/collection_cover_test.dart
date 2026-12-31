import 'package:cielora/ui/design_tokens.dart';
import 'package:cielora/ui/widgets/collection_cover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 封面六态守门（发现页 C-1 线稿 §5.6，2026-12-31）。
///
/// 三条要守住的事：
/// 1. 六态判定只由「有几张图 / 在加载 / 源没给封面」决定，不靠调用方猜；
/// 2. ④ 首字色块的颜色必须由标题哈希决定，同一标题两次渲染同色（跨端一致）；
/// 3. 每个态都真的画了东西——「框里空着只有下方文字」是明确要修掉的旧问题。
Widget _host(Widget child, {double side = 164}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(width: side, height: side, child: child),
      ),
    ),
  );
}

void main() {
  group('六态判定', () {
    test('按图片数量落位，加载与缺封面优先', () {
      expect(
        coverStateOf(coverCount: 0, loading: false, sourceMissing: false),
        CoverState.mono,
      );
      expect(
        coverStateOf(coverCount: 1, loading: false, sourceMissing: false),
        CoverState.single,
      );
      expect(
        coverStateOf(coverCount: 2, loading: false, sourceMissing: false),
        CoverState.duo,
      );
      expect(
        coverStateOf(coverCount: 3, loading: false, sourceMissing: false),
        CoverState.duo,
      );
      expect(
        coverStateOf(coverCount: 4, loading: false, sourceMissing: false),
        CoverState.collage,
      );
      // 加载中压过一切（先在骨架，别先闪一下首字块）
      expect(
        coverStateOf(coverCount: 4, loading: true, sourceMissing: true),
        CoverState.skeleton,
      );
      expect(
        coverStateOf(coverCount: 0, loading: false, sourceMissing: true),
        CoverState.missing,
      );
    });
  });

  group('首字色块取色', () {
    test('同一标题两次取色一致，且都落在 8 色板内', () {
      for (final title in <String>['热歌榜', '新歌榜', '飙升榜', '每日推荐', 'A']) {
        final first = AppPalette.coverIndex(title);
        final second = AppPalette.coverIndex(title);
        expect(first, second, reason: '「$title」两次取色不一致，切页会闪色');
        expect(first, inInclusiveRange(0, AppPalette.coverPalette.length - 1));
      }
      // 换标题真的会换色（不是全落 0）
      final indexes = <int>{
        for (final title in <String>['热歌榜', '新歌榜', '飙升榜', '每日推荐'])
          AppPalette.coverIndex(title),
      };
      expect(indexes.length, greaterThan(1), reason: '四个不同标题全落同一色，哈希没起作用');
    });
  });

  group('六态渲染', () {
    testWidgets('④ 首字色块画出了首字，不是空框', (tester) async {
      await tester.pumpWidget(
        _host(const CollectionCover(title: '热歌榜', covers: <String?>[])),
      );
      expect(find.text('热'), findsOneWidget);
    });

    testWidgets('⑥ 源未提供封面给了说明文字', (tester) async {
      await tester.pumpWidget(
        _host(
          const CollectionCover(
            title: '飙升榜',
            covers: <String?>[],
            sourceMissing: true,
          ),
        ),
      );
      expect(find.text('源未提供封面'), findsOneWidget);
    });

    testWidgets('⑤ 骨架先静止、800ms 后才开始动', (tester) async {
      await tester.pumpWidget(
        _host(const CollectionCover(title: '', loading: true)),
      );
      // 首帧不该出现扫光层
      expect(find.byKey(const ValueKey('cover-shimmer')), findsNothing);
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const ValueKey('cover-shimmer')), findsOneWidget);
    });

    testWidgets('① 单图 / ② 拼贴 / ③ 一大半幅 都能铺满且不抛异常', (tester) async {
      // 网络图在测试环境必然失败，正好验证 errorBuilder 退到首字块而不是破图。
      for (final count in <int>[1, 2, 3, 4]) {
        final covers = <String>[
          for (var i = 0; i < count; i++) 'https://example.invalid/cover$i.jpg',
        ];
        await tester.pumpWidget(
          _host(CollectionCover(title: '测试', covers: covers)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull, reason: '$count 张封面的态抛异常了');
        expect(find.byType(Image), findsWidgets);
      }
    });

    testWidgets('图没到之前框里不能是空白色块，要先挂首字', (tester) async {
      // 2026-12-31 单源实测：慢网下封面先空一块，观感像坏图。
      await tester.pumpWidget(
        _host(const CollectionCover(title: '热歌榜', covers: <String?>[
          'https://example.invalid/one.jpg',
        ])),
      );
      // 首帧：图还没解码，必须已有首字顶住。
      expect(find.text('热'), findsWidgets, reason: '加载期封面框是空的');
    });
  });
}
