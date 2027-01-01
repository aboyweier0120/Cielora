import 'package:flutter/material.dart';

import '../design_tokens.dart';
import '../settings_section.dart';

/// 设置页的一个「小节」：一章下面的一小段内容。
///
/// 用户 2027-01-01 定的三层信息结构：
/// 1. 左栏是**章**（书的目录，9 个分类）；
/// 2. 章名右边一列是**这一章的小节标题**（书的节）；
/// 3. 最右边是正文，把这一章的内容全摊开，可以一直滚到底。
///
/// 小节不是凭感觉切的：一个 [SettingsPane] 对应框在屏幕上能看到的一段
/// （一段设置卡 + 它的段标题），所以「点小节 → 滚到那一小段」是准的。
class SettingsPane {
  const SettingsPane({
    required this.id,
    required this.label,
    required this.children,
    this.keywords = const [],
    this.visible = true,
  });

  /// 稳定 id（用于埋点/测试，不显示）。
  final String id;

  /// 小节标题，显示在段头上，也是小节列里的文字。
  final String label;

  /// 这一小段里的控件（通常是一张或两张设置卡）。
  final List<Widget> children;

  /// 搜索用的别名：用户可能用别的词找这一小段（比如搜「双击」要能找到「播放行为」）。
  final List<String> keywords;

  /// 这一段在当前平台/当前状态下**有没有内容**。
  ///
  /// 桌面端没有蓝牙歌词、没有音频会话、没有常亮，这些开关是靠 tile 内部的
  /// `if` 藏掉的；如果整段所有 tile 都被藏掉，就会留下一个空段头（实测踩过）。
  /// 由构造这段的代码显式声明，比事后猜"卡里还有没有东西"可靠。
  final bool visible;

  /// 是否命中搜索词。空词永远命中。
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (label.toLowerCase().contains(q)) return true;
    for (final word in keywords) {
      if (word.toLowerCase().contains(q)) return true;
    }
    return false;
  }
}

/// 一条搜索命中：哪一章、哪一段。
class SettingsSearchHit {
  const SettingsSearchHit({
    required this.section,
    required this.chapter,
    required this.pane,
    this.soleInChapter = false,
  });

  final SettingsSection section;

  /// 章名（结果块上要标出来，否则用户不知道这段在哪一章）。
  final String chapter;

  final SettingsPane pane;

  /// 这一章只有这一段（音源/下载/存储/同步/诊断/关于）。
  ///
  /// 这种章不写段名 —— 段名和章名是同一个意思，写两遍就是凑字，
  /// 而且会跟卡片里的标题撞成三处重复（实测「下载」出现三次）。
  final bool soleInChapter;
}

/// 桌面壳内的设置正文：**小节列 + 内容流**。
///
/// 左栏（章）由外壳负责，因为那块玻璃和首页导航是同一块，切设置时只是换内容；
/// 这里只画第二、第三栏，保证「同一块玻璃里换内容，不是换一整套骨架」。
class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    required this.chapterTitle,
    required this.panes,
    required this.query,
    this.hits = const [],
    this.onHitTap,
    this.focusPaneId,
    this.onSearchCleared,
  });

  /// 当前章的名字，显示在正文顶部，也是小节列的表头。
  final String chapterTitle;

  /// 当前章的所有小节（已按顺序排好）。
  final List<SettingsPane> panes;

  /// 顶栏搜索框里的词。非空时正文换成**跨章结果流**。
  final String query;

  /// 全设置搜索的结果（跨九章，顺序按章）。
  final List<SettingsSearchHit> hits;

  /// 点一条结果 → 外壳切到那一章、清掉搜索词，并把这一段的 id 带回来，
  /// 由 [focusPaneId] 落到那一段上。
  final ValueChanged<SettingsSearchHit>? onHitTap;

  /// 从搜索结果跳过来时要落在哪一段（null = 不定位）。
  final String? focusPaneId;

  /// 搜索无结果时点「清空」用。
  final VoidCallback? onSearchCleared;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  static const double _indexWidth = 168;
  static const double _indexGap = 20;

  final ScrollController _scroll = ScrollController();

  /// 当前高亮的小节下标。
  int _active = 0;

  /// 每个小节一个 key，用来算滚动位置与跳转。
  List<GlobalKey> _keys = const [];

  /// 小节列每一项的 key：内容流滚到哪，就把哪一项滚到可见处。
  final List<GlobalKey> _itemKeys = [];

  @override
  void initState() {
    super.initState();
    _rebuildKeys();
    _scroll.addListener(_syncActiveFromScroll);
  }

  @override
  void didUpdateWidget(covariant SettingsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedChapter =
        oldWidget.chapterTitle != widget.chapterTitle ||
        oldWidget.panes.length != widget.panes.length ||
        !_sameIds(oldWidget.panes, widget.panes);
    if (changedChapter) {
      // 换章回到顶部、高亮回第一项，不停在上一章的位置上。
      _rebuildKeys();
      _active = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    if (oldWidget.query != widget.query) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_scroll.hasClients) _scroll.jumpTo(0);
        setState(() => _active = 0);
      });
    }
    // 从搜索结果点了「章名」跳过来：落到命中那一段上（换章本身会先归零，
    // 所以这一步要排在新布局之后）。
    final focus = widget.focusPaneId;
    if (focus != null && focus != oldWidget.focusPaneId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final index = widget.panes.indexWhere((pane) => pane.id == focus);
        if (index >= 0) _jumpTo(index);
      });
    }
  }

  bool _sameIds(List<SettingsPane> a, List<SettingsPane> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  void _rebuildKeys() {
    _keys = [for (final _ in widget.panes) GlobalKey()];
    _itemKeys
      ..clear()
      ..addAll([for (final _ in widget.panes) GlobalKey()]);
  }

  @override
  void dispose() {
    _scroll.removeListener(_syncActiveFromScroll);
    _scroll.dispose();
    super.dispose();
  }

  /// 滚动时把「当前正在读的小节」算出来。
  ///
  /// 判据：段头已经越过视口顶部下方 40 的最后一节 —— 也就是「人已经看到这一
  /// 段的开头了」。用 renderBox 的全局位置而不是 offset 累加，窗口变高变矮
  /// 都不用重算。
  void _syncActiveFromScroll() {
    if (!_scroll.hasClients || !mounted) return;
    final line = 72.0;
    var next = 0;
    for (var i = 0; i < _keys.length; i++) {
      final box = _keys[i].currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final dy = box.localToGlobal(Offset.zero).dy;
      if (dy <= line) next = i;
    }
    if (next == _active) return;
    setState(() => _active = next);
    _revealActiveItem();
  }

  /// 让小节列里被选中的那一项自己滚进可视区（章小节多于一屏时用）。
  void _revealActiveItem() {
    if (_active < 0 || _active >= _itemKeys.length) return;
    final context = _itemKeys[_active].currentContext;
    if (context == null) return;
    Scrollable.ensureVisible(
      context,
      duration: const Duration(milliseconds: 200),
      curve: AppMotion.ease,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  Future<void> _jumpTo(int index) async {
    if (index < 0 || index >= _keys.length) return;
    setState(() => _active = index);
    final context = _keys[index].currentContext;
    if (context == null) return;
    await Scrollable.ensureVisible(
      context,
      duration: const Duration(milliseconds: 320),
      curve: AppMotion.ease,
      alignment: .06,
    );
  }

  /// 搜索没词、且这一章只有一段时，正文不再画段头 ——
  /// 那段的名字就是章名，正文顶上已经有一行 20px 的章标题了，写三遍是凑字。
  bool get _hideSingleHeader =>
      widget.panes.length <= 1 && widget.query.trim().isEmpty;

  /// 这一章有没有"多段"可列。
  ///
  /// 搜索态整列都不摆：搜索是在找东西，目录反而占掉 188 宽；手机系统设置的
  /// 搜索结果页也没有侧栏。非搜索态用**章的小节总数**判，不跟搜索结果变，
  /// 否则输入一个字那列就忽隐忽现。
  bool get _showIndexColumn =>
      widget.query.trim().isEmpty && widget.panes.length > 1;

  @override
  Widget build(BuildContext context) {
    final visible = <int>[
      for (var i = 0; i < widget.panes.length; i++)
        if (widget.panes[i].matches(widget.query)) i,
    ];
    final filtering = widget.query.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 只有一段的章（音源/下载/存储/同步/诊断/关于）不摆这一列：
          // 一列里孤零零一行字，读者会以为没加载完。宁可让正文多 188 宽，
          // 换章时宽度用 160ms 平滑过去，眼睛看到的是"抽掉一栏"而不是"跳一下"。
          AnimatedSize(
            duration: AppMotion.fast,
            curve: AppMotion.ease,
            alignment: Alignment.centerLeft,
            child: _showIndexColumn
                ? SizedBox(
                    width: _indexWidth,
                    child: Padding(
                      padding: EdgeInsets.only(right: _indexGap),
                      child: _buildIndex(context, visible, filtering),
                    ),
                  )
                : const SizedBox(width: 0),
          ),
          Expanded(
            child: filtering
                ? _buildHitStream(context)
                : _buildFlow(context, visible),
          ),
        ],
      ),
    );
  }

  /// 第二栏：本章小节。
  ///
  /// 不画列头：列头只能写章名，而章名在左栏已经被选中、在正文顶上还有一行，
  /// 再写一遍就是三处重复（第一版实测确实难看）。这一列从第一项直接开始。
  Widget _buildIndex(BuildContext context, List<int> visible, bool filtering) {
    final onlyOne = visible.length == 1;
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 24),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var slot = 0; slot < visible.length; slot++)
              _IndexItem(
                key: _itemKeys[visible[slot]],
                label: widget.panes[visible[slot]].label,
                // 只有一项时不给"选中态"：一列里唯一的项没有"当前"可言，
                // 亮个药丸反而像还没加载完。
                selected: !onlyOne && visible[slot] == _active,
                onTap: () => _jumpTo(visible[slot]),
              ),
          ],
        ),
      ),
    );
  }

  /// 第三栏：正文（把这一章的小节全部摊开）。
  Widget _buildFlow(BuildContext context, List<int> visible) {
    final scheme = Theme.of(context).colorScheme;
    return _scrolledBody(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 20),
          child: Text(
            widget.chapterTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 20,
              height: 1.2,
              fontWeight: FontWeight.w800,
              letterSpacing: -.2,
              color: scheme.onSurface,
            ),
          ),
        ),
        for (var slot = 0; slot < visible.length; slot++)
          KeyedSubtree(
            key: _keys[visible[slot]],
            child: _PaneBlock(
              label: widget.panes[visible[slot]].label,
              showHeader: !_hideSingleHeader,
              children: widget.panes[visible[slot]].children,
              last: slot == visible.length - 1,
            ),
          ),
      ],
    );
  }

  /// 搜索态的正文：跨九章的命中流。
  ///
  /// 每块顶上标一行「章名 › 段名」，点这行就切到那一章（搜索词留着），
  /// 于是"在音源章搜双击 → 点一下 → 站在播放章的播放行为上"。
  Widget _buildHitStream(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hits = widget.hits;
    if (hits.isEmpty) {
      return _SearchEmptyState(
        query: widget.query,
        onClear: widget.onSearchCleared,
      );
    }
    return _scrolledBody(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 16),
          child: Text(
            '搜到 ${hits.length} 项',
            style: TextStyle(
              fontSize: 13,
              height: 18 / 13,
              color: scheme.onSurfaceVariant.withValues(alpha: .82),
            ),
          ),
        ),
        for (var i = 0; i < hits.length; i++)
          _HitBlock(
            hit: hits[i],
            last: i == hits.length - 1,
            chapterShown: i == 0 || hits[i - 1].chapter != hits[i].chapter,
            onTapChapter: widget.onHitTap,
          ),
      ],
    );
  }

  /// 正文共用的滚动壳（带常显滚动条与右留白）。
  Widget _scrolledBody({required List<Widget> children}) {
    return Scrollbar(
      controller: _scroll,
      // 设置页本来就是"一长条往下滚"的页，滚动条常显细条当路标；
      // 只在悬停才出现的话，用户会以为这一章到卡片下沿就结束了。
      thumbVisibility: true,
      thickness: 6,
      radius: const Radius.circular(3),
      child: SingleChildScrollView(
        controller: _scroll,
        // 右边留 10：常显的滚动条浮在内容上，不预留就会压住卡片右沿。
        padding: const EdgeInsets.only(top: 2, right: 10, bottom: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

/// 搜索命中的一段：可点的「章名 › 段名」行 + 这一段的内容。
class _HitBlock extends StatefulWidget {
  const _HitBlock({
    required this.hit,
    required this.last,
    required this.chapterShown,
    this.onTapChapter,
  });

  final SettingsSearchHit hit;
  final bool last;

  /// 与上一条同章时不重复写章名（结果按章顺序排，天然成组）。
  final bool chapterShown;

  /// 点这一行 → 切到这一章并落到这一段。
  final ValueChanged<SettingsSearchHit>? onTapChapter;

  @override
  State<_HitBlock> createState() => _HitBlockState();
}

class _HitBlockState extends State<_HitBlock> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: widget.last ? 4 : 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.chapterShown)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 6),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hover = true),
                onExit: (_) => setState(() => _hover = false),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onTapChapter?.call(widget.hit),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Icon(
                          widget.hit.section.icon,
                          size: 13,
                          color: scheme.onSurfaceVariant.withValues(
                            alpha: _hover ? .95 : .70,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          widget.hit.chapter,
                          style: TextStyle(
                            fontSize: 12,
                            height: 16 / 12,
                            letterSpacing: .2,
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: _hover ? .95 : .72,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 13,
                          color: scheme.onSurfaceVariant.withValues(alpha: .5),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          _PaneBlock(
            label: widget.hit.pane.label,
            children: widget.hit.pane.children,
            last: true,
            showHeader: !widget.hit.soleInChapter,
          ),
        ],
      ),
    );
  }
}

/// 小节列里的一项：选中是浅药丸 + 加粗，未选中只有文字。
class _IndexItem extends StatefulWidget {
  const _IndexItem({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_IndexItem> createState() => _IndexItemState();
}

class _IndexItemState extends State<_IndexItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final on = widget.selected;
    final accent = scheme.onSurface;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.ease,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.listRow),
              color: on
                  ? accent.withValues(alpha: dark ? .16 : .10)
                  : (_hover
                        ? accent.withValues(alpha: dark ? .08 : .05)
                        : Colors.transparent),
              border: on
                  ? Border.all(
                      color: accent.withValues(alpha: dark ? .18 : .09),
                    )
                  : null,
            ),
            child: Text(
              widget.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                // 13 是骨架里定死的档位；选中**不加粗**——12~13 的中文经
                // 系统字体合成 w600/w700 会糊（放大实测笔画粘连），
                // 这里用「药丸底 + 更实的字色」表达选中，字重恒 400。
                fontSize: 13,
                // 行高必须落在整像素：13 × 1.3 = 16.9，第二项起文字就压在
                // 半像素上，灰度抗锯齿会把中文描成"双影"（放大实测）。
                height: 16 / 13,
                fontWeight: FontWeight.w400,
                letterSpacing: .1,
                color: on
                    ? accent.withValues(alpha: .96)
                    : scheme.onSurfaceVariant.withValues(alpha: .88),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 正文里的一小段：段头 + 内容，段与段之间留 24。
class _PaneBlock extends StatelessWidget {
  const _PaneBlock({
    required this.label,
    required this.children,
    required this.last,
    this.showHeader = true,
  });

  final String label;
  final List<Widget> children;
  final bool last;

  /// 这一章只有一段时干脆不写段头：段名就是章名，正文顶上刚写过。
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 4 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showHeader)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  // 同上：12 × 1.4 = 16.8，落在半像素上会发糊，压成整 16。
                  height: 16 / 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .3,
                  color: scheme.onSurfaceVariant.withValues(alpha: .78),
                ),
              ),
            ),
          for (final child in children) child,
        ],
      ),
    );
  }
}

/// 搜索设置项没结果时的空态（页内，不弹任何框）。
class _SearchEmptyState extends StatelessWidget {
  const _SearchEmptyState({required this.query, this.onClear});

  final String query;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.search_off_rounded,
            size: 30,
            color: scheme.onSurfaceVariant.withValues(alpha: .55),
          ),
          const SizedBox(height: 10),
          Text(
            '没找到「${query.trim()}」相关的设置',
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          Text(
            '换个词试试，比如「双击」「歌词」「缓存」「代理」',
            style: TextStyle(
              fontSize: 12,
              color: scheme.onSurfaceVariant.withValues(alpha: .70),
            ),
          ),
          if (onClear != null) ...[
            const SizedBox(height: 8),
            TextButton(onPressed: onClear, child: const Text('清空搜索')),
          ],
        ],
      ),
    );
  }
}
