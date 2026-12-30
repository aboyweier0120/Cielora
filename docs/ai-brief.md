# Cielora · 协作说明（AI 与人的唯一入口）

> 这份文件是"一起干活时的规则书"。任何一次改动前先读它，再读对应代码。
> **事实以 `lib/` 与 `docs/` 的实际代码/文档为准，README 可能滞后，不作为判断依据。**
> 不确定某模块是否已实现，就直说"不确定，需要看 `xxx` 文件"，不要猜着写代码。

---

## 0. 一句话现状（2026-12-29）

一套外壳（顶栏 60 / 导航 240-64 / 播放条 84 / 内容区 1096×720）、默认窗口 1336×864、内容区五种页面模板、三个整窗独立页（设置 / 播放 / 登录）；二级页只在内容展示区显示；音源 MusicFree 为主、洛雪 LX 只做取址。
**PRD §6.3 的 M1 与 M1-5 已完成；结构期第 1–3 步已交付，第 4 步「真实音源数据跑通验收」仍未完成（下表判定栏为空，不能算已交付）**；搜索侧刚补完「✕ 清空 + 结果快照 + 失败源折叠与降权」，首页热歌/新歌两排已加榜单封面大卡，熟歌模式已按收藏池重写（`familiar_mix_service.dart`）。下一步先清工程债（P0 合规缺口 / 死代码 / 测试编译），再进美化期。

---

## 1. 阶段门禁（比什么都重要）

分两个阶段做事，**没满足准入条件就不许进下一阶段**。这是为了不返工。

| 阶段 | 对应 PRD（`PRD.md`） | 准入条件 | 允许做 | 禁止做 |
|---|---|---|---|---|
| **结构期**（当前） | M1、M1-5 已完成（§6.3）；剩余结构项 = **M2 第 1 项「我的音乐」的版面部分** + §4.2 / §4.3 / §4.4 详情页排版 | 外壳与路由已定 | 版面结构、路由、状态位、交互逻辑、数据接线 | 玻璃特效调参、配色重做、动效编排、字体统一 |
| **美化期** | §3.3「视觉下限由内置保证」+ §4.11 主题与外观；完成时点落在 **M2 发布之前** | ① 三级页（榜单/歌单/歌手/曲风）排版定稿 ② 我的页定稿 ③ 真实音源数据跑通：搜索、榜单、每日推荐能出内容且能播 | 按 `docs/design-review.md` 九轮推进、令牌收口、五态补齐、双主题验收 | 改版结构与路由（要改先退回结构期） |
| **收尾期** | **M2 发布（目标 v0.5，§6.1）** | 美化期九轮跑完 | 打包、更新日志、诊断回归、README / PRD 同步 | 再加新页面 |

**门禁阶段与 M 编号不是一对一**：PRD 按功能块划 M（M1 外壳 → M2 功能补全 → M3 Android …），门禁按「结构 / 视觉 / 发版」划。对照关系就是上面那张表的第二列，两边不一致时以 PRD 的功能范围为准、以门禁表决定"现在能不能动视觉"。

判断"现在属于哪一期"只看这张表，不看感觉。

**结构期剩余工作顺序（2026-12-29 定，按此推进不跳步）**

| 步 | 内容 | 交付判定 |
|---|---|---|
| 1 | **三级页排版定稿**（榜单 / 歌单 / 歌手 / 曲风：两栏结构、超长 chip 行收敛、限宽 880 的列表区、右键与「⋯」同一菜单） | ✅ 2026-12-29 已实装：hero 头部（132 封面 + 28 号标题 + 播放全部/随机播放/收藏 + 音源下拉）、原一长排音源 chip 收成一个下拉、embedded 时去掉页内合规说明行 |
| 2 | **「最近播放」提升为一级导航第四格** + **「我的」页定稿**（收藏 / 歌单 / 本地音乐分段，不与最近播放重复入口） | ✅ 2026-12-29：「我的」页已成三段（收藏 / 歌单 / 本地音乐），「已下载」并进本地音乐做二级切换，账号卡带登录网易云 + QQ 占位 + 同步到云端 |
| 3 | **收藏层本地化改造**（删酷狗分支 → `isLiked` = 本地 ∪ 云端只读 → 本地收藏/本地歌单 store → 「同步到云端」按钮 → 登录页 QQ 占位） | 🟡 2026-12-29：红心只写本地、任意音源可收藏、本地歌单（新建/追加/移除/删除/整页播放）已实机验证；「同步到云端」按钮已就位但置灰说明——网易云的「我喜欢」写接口还没接，等真实写入通道再接 |
| 4 | **真实音源数据跑通验收**（搜索 / 榜单 / 每日推荐能出内容且能播，中文歌名点播延迟可接受） | ⏳ 待验收：榜单/每日推荐/熟歌模式已实机能出内容并播放，但**没有一份成体系的验收记录（截图 + 日志无超时）**，故不打 ✅ |

第 3 步必须在第 2 步之后：收藏入口和分段位置在「我的」页里，先定版面再接线，否则要返工两次。

**结构期已知坑（写进红线，别再踩）**：① **带 `TextField` 的 `AlertDialog` 在 Windows 实机上按钮收不到点击**（外部点击能关、按钮点了没反应，2026-12-29 实测复现）；② **无输入框的纯确认 `AlertDialog` 框内按钮同样点不动**（遮罩能关、hover 都不亮，2026-12-29 复现）——所以**二次确认一律不用 `AlertDialog`**，改成页内联确认行（页面里的 `FilledButton` / `TextButton` 点击已验证正常）；③ **自绘 `Dialog` 里的胶囊按钮用 `InkWell` 点不动**，必须 `GestureDetector(behavior: HitTestBehavior.opaque)` + `MouseRegion`。需要用户输入的地方改用页内联输入行（见「我的 → 歌单 → 新建歌单」）。

---

## 2. 事实基线（改前先按路径读，不要另起一套）

| 主题 | 现在的结论 | 以哪里为准 |
|---|---|---|
| 播放内核 | just_audio 主通道；**Windows / Linux 底层是 media_kit(libmpv)**；Android ExoPlayer；iOS / macOS AVPlayer | `lib/main.dart`、`lib/services/music_audio_handler.dart` |
| 音源分工 | MusicFree = 内容源（搜索/榜单/歌单/歌手/每日推荐）；洛雪 LX = **只取播放地址（`musicUrl`）**，不参与搜索、榜单、歌单、歌词 | `lib/sources/lx/lx_source.dart`（类注释明写"刻意不实现 `MusicSource` 接口"）、`docs/plugin-spec.md`、`PRD.md` §8.1 |
| 外壳尺寸 | 顶栏 60 · 导航展开 240 / 折叠 64 · 播放条 84 · 内容区 1096×720 · 默认窗口 1336×864 · 最小 1024×640 · `navRailBreakpoint=720`（导航折叠）· `greetingCompactBreakpoint=860` | `lib/ui/layout/skeleton.dart`、`docs/layout-skeleton.md` |
| 内容区断点 | **按内容区宽度**分四档：`compact <600`、`comfortable <900`、`standard <1240`、`wide ≥1240` | `SkeletonBreakpoint`（`skeleton.dart`） |
| 令牌 | `AppRadius` / `AppSpacing` / `AppShadow` / `AppMotion`（`fast=160ms`、`normal=240ms`、`ease`）/ `AppLayout` | `lib/ui/design_tokens.dart` |
| 玻璃口径 | `AppGlassTheme`：`fill` / `fillStrong` / `border` / `highlight` / `shadow` / `blurSigma` | `lib/ui/app_theme.dart` |
| 公共组件 | 玻璃件 `liquid_glass_ui.dart`、子页外壳 `glass_page.dart`、空态/错误 `app_feedback.dart`、轻提示 `toast.dart`、选值弹层 `choice_dialog.dart`、设置行 `settings_tiles.dart`、歌曲操作 `song_actions.dart` | `lib/ui/widgets/` |
| 弹层形态 | 统一走 `choice_dialog.dart`：`AdaptiveLayout.isDesktop` 为真 → 居中模态；否则底部弹出面板。**不许裸用 `AlertDialog` / `showModalBottomSheet`** | `lib/ui/widgets/choice_dialog.dart`、`lib/ui/adaptive_layout.dart` |
| 二级页 | 标题放常驻顶栏「← 标题」，**页内不再放同名大标题**，最多留一行小字副标题 | `lib/ui/pages/app_shell.dart`、`docs/information-architecture.md` |
| 搜索快照 | 回车后结果页常驻在内容区 `_LazyIndexedStack` 的**第 5 格**（保活 State 即快照，不另存数据）；点导航栏 = 切页但**保留快照**，搜索条保持「← 词 →」、顶栏问候行让位；点搜索条左侧「←」= 有快照则零请求拉起，在结果页则离开它；**把词删空才销毁快照**并回到空聚焦态；ESC 在结果页 = 保快照退回上一格；快照不自动刷新，只在再按回车或点「→」时刷新 | `lib/ui/pages/app_shell.dart`（`_onSearchBackTap` / `_leaveSearchPage` / `_showSearchSnapshot` / `_destroySearchSnapshot` / `_onSearchTextChanged`）、`lib/ui/widgets/shell_top_bar.dart` |
| 搜索首屏 | **渐进渲染**：哪个源先回包就先上屏，首屏 ≈ 0.3s（以前等整批 `Future.wait`，被必失败源的 6s 超时拖到 5.5–6s）；选中源靠 `_refineSelection` 只往更靠前改，不会来回跳；「没找到」这类结论必须等这一批源全部回齐才下 | `lib/ui/pages/search_results_view.dart` |
| 首页三排 | 热歌榜/新歌榜 = **左端一张榜单封面大卡（榜单对象自带的 `coverUrl`，0 额外请求）+ 后面排名卡**（名次+歌名+歌手；榜单接口不给逐曲专辑图，所以不摆空封面）；大卡下方只放**单行标题**，与排名卡标题同基线（不要再叠副标题，会和模块副标题重复）。推荐歌单用封面卡（跨源去重）。数据由 `HomeFeedService` 聚合各源 `topLists`/`tags`，30 分钟缓存、音源增删自动失效；点歌曲卡直接起播（队列=该排），点榜单卡/歌单卡进二级页 | `lib/services/home_feed_service.dart`（`hotBoard`/`newBoard`/`_BoardSongs`）、`lib/ui/pages/home_page_v2.dart`（`_ModuleRow.leading`/`_BoardCard`/`_RankCard`） |
| 搜索清空 | 有词时搜索框内、确认按钮**左侧**给 24×24 圆形 `✕`（`searchClearSize=24`、`searchClearGap=4`），点了 `controller.clear()` + 重新聚焦，**留在搜索态不退出**；快照销毁交给外壳的 `_onSearchTextChanged`（词空即销毁）。搜索态左侧返回箭头同尺寸 24、图标 15，与右侧 `✕` 对称 | `lib/ui/widgets/shell_top_bar.dart`（`_SearchClearButton`/`_clearSearchText`）、`lib/ui/layout/skeleton.dart` |
| 失败源折叠与降权 | chip 行**只排成功/进行中的源**；末尾依次是「其余 N 个源 · 未搜」和红色「⚠ N 个源失败 ⌄」。失败明细走居中不透明模态（一行一源 + 人话原因 + 胶囊按钮），**不要单占一条横幅**。降权：连败 `demoteAfter=2` 次 → 下一轮不排进第一批（落进「其余」），成功一次清零，模态里「恢复自动搜」手动退出；全部被降权时退回全体，避免一个都搜不了。**点「恢复自动搜」只清零、不立刻重搜**（马上重搜必然再失败一次，等于白点） | `lib/services/search_source_health.dart`、`lib/ui/pages/search_results_view.dart`（`_chipBar`/`_failedChip`/`_showFailures`/`_FailureDialog`/`_runSearch`） |
| 模态里的可点胶囊 | **用 `GestureDetector(behavior: opaque)` + `MouseRegion`，不要用 `InkWell`**：同一份 UI 在页面里用 InkWell 点得动，放进 `Dialog` 就收不到点击（Windows 实机复现，点了没反应、模态关不掉），换 GestureDetector 才正常 | `lib/ui/pages/search_results_view.dart`（`_FailureDialog._pill`） |
| 登录页 | 整窗独立页；**网易云是唯一可用入口**，**QQ 音乐只留占位**（显示「即将支持」、点击只提示、不发请求）；酷狗不做；登录只为导入用户自有资产，不做自有账号 | `lib/ui/pages/login_page.dart`、`PRD.md` §3.5 |
| 列表规范 | 限宽 880 左对齐、行高 56、操作区 hover 才现、时长未知不显示 `--:--`、未知字段留空不写占位符 | `lib/ui/widgets/`、`docs/search-page-wireframe.md` |
| 视效降级 | 跟随 `MediaQuery.disableAnimationsOf(context)`；设置 → 外观 → 视觉特效关闭时，玻璃模糊退化为纯色底 | `lib/ui/widgets/baked_cover_image.dart`、`lib/ui/widgets/crossfade_artwork.dart` |

---

## 3. 红线（任何改动都不许破）

1. **零内置音源**：不内置任何音频资源、音频直链、音乐接口地址；不提供"载入示例插件"或推荐订阅入口；插件只允许用户手动粘贴 URL 或选本地文件。
2. **不做自有账号体系**：不上传用户数据、不做遥测、不做云端同步。第三方平台账号登录**只为导入用户自有资产**（我喜欢 / 歌单 / 云盘音乐），且 API 地址由用户自己指定，不内置。
3. **不新建中转后端**：不搭服务器、不做代取直链。
4. **许可**：新增依赖只用 MIT / Apache-2.0 / BSD / OFL 一类宽松许可；不复制非宽松许可项目的源码；不打包厂商自有许可字体。

---

## 4. 每次交付的固定动作

1. **先方案，后代码**：动手前列出"这次要改哪些文件、各区尺寸/结构怎么变、有哪些你可能没考虑到的问题 + 我的建议"，等确认。
2. **外壳/布局类改动先出尺寸规格表**（含窗口宽度演算），确认后一次性接入，避免定稿后返工。
3. **一次只改一页 / 一个组件**，不顺手重构无关文件；一次提交只说一件事。
4. **改完必须编译 + 实机截图**：`flutter build windows --release` 通过、产物能跑、截图给出结果。不接受"应该好了"。
5. **排查问题先定位根因**：给原始日志/报错，不靠反复试；自动化点击"没反应"时先核对命中区与日志，再决定是否算 bug。
6. 说"已修好"必须附证据（日志行、截图、commit）。

---

## 5. 美化期的「AI 味」清单（命中即改）

- 紫蓝渐变当主视觉、发光/霓虹描边、渐变文字、彩色光斑星空背景
- 标签后面跟 emoji、三层玻璃套娃、满屏毛玻璃但底下没内容
- 所有卡片的尺寸/间距/圆角完全一样；每个 hover 都带"缩放 + 阴影 + 位移"三件套
- 空洞营销话术（"沉浸式体验"）、空态只写"暂无数据"、报错只给错误码
- 动画只为显得高级，不表达状态变化

视觉基调：黑白双主题，克制、可信、安静；强调色只出现在主色一两处，其余交给层级与留白；签名细节是导航选中态那条会滑动的玻璃条。

---

## 6. 美化期硬性规则

1. 一次只改一页/一个组件，按 `docs/design-review.md` 顺序推进（第 0 步审计 → 第 1 步方向 → 第 2 步九轮），不跳轮、不混改。
2. 令牌收口：间距/圆角/阴影/时长只用 `design_tokens.dart` 的常量，禁止 `Color(0xFF...)` 与裸写 `Duration(milliseconds: xxx)`。
3. 五态齐全：可点控件必须有 hover / 按下 / 选中 / disabled / 焦点环。
4. 反馈成套：空态 `AppEmptyState`、错误态 `AppErrorView`、轻提示 `Toast`；加载态用公共件，不裸写 `CircularProgressIndicator`。
5. 动效可降级：`disableAnimationsOf` 与"视觉特效关闭"两条路都要有退化分支；`BackdropFilter` 必须有兜底。
6. 性能下限：长列表不逐行上 `BackdropFilter`，重玻璃只给播放面板、弹窗、悬浮条。
7. 双主题各验一遍，文字对比度 ≥ 4.5:1。

---

## 7. 输出格式约定

1. 先列这次会用到的已有令牌与公共组件名，说明复用哪个、为什么需要新增。
2. 只给需要改动的代码，标明文件路径；不整文件重贴。
3. 说明窗口窄/宽（内容区 compact / comfortable / standard / wide）分别怎么表现。
4. 结尾自检：令牌是否齐全、状态分支是否留位、五态是否完整、动效是否可降级、双主题是否验过、是否新增依赖或碰了红线、判断依据是否来自代码而非 README。

---

## 8. 文档地图

| 想知道什么 | 看哪里 |
|---|---|
| 产品定位、优先级、里程碑、待决问题 | `PRD.md`（§6.3 的 M2 十项已逐项标注实现状态，接活前先看一眼有没有已完成的） |
| 外壳骨架与尺寸 | `docs/layout-skeleton.md` |
| 信息架构、导航与页面清单 | `docs/information-architecture.md` |
| 配色、玻璃 token、动效口径 | `docs/design-system.md` |
| 评审清单与九轮顺序 | `docs/design-review.md` |
| 字体口径与许可 | `docs/typography.md` |
| 插件协议与导入方式 | `docs/plugin-spec.md` |
| 音源分类与非音乐源处理 | `docs/source-classification.md` |
| 播放与取链链路 | `docs/architecture-playback.md`、`docs/playback-resolve.md` |
| 诊断与日志导出 | `docs/diagnostics.md` |
| 构建环境与踩坑 | `docs/environment-setup.md` |
| 版本更新日志 | `update.md` |
