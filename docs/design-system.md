# Cielora 视觉系统（黑白双套 + 液态玻璃）

> 这一版 UI 的设计目标：**打开就有内容、黑白两套皮肤、玻璃质感贯穿全局、桌面与移动两套布局**。
> 所有 token 都写死在代码里，改主题不用改页面。

## 1. 黑白双套配色

默认就是黑白，不再有蓝色主色。`AppTheme` 里两套 `ColorScheme` 是手写的常量，不走
`ColorScheme.fromSeed`，这样色阶不会被 Material 算法掺色。

| 语义 | 夜间（黑） | 白天（白） |
| --- | --- | --- |
| 页面底 | `#000000` 纯黑 | `#FFFFFF` 纯白 |
| 卡片面 | `#0B0B0C` | `#FFFFFF` |
| 容器低 → 高 | `#0E0E10` / `#131315` / `#191A1C` / `#212124` | `#F6F6F8` / `#EFEFF2` / `#E7E7EB` / `#DEDEE3` |
| 主文字 | `#FFFFFF` | `#000000` |
| 次文字 | `#9A9BA2` | `#6E6F76` |
| 描边 | `#3A3B40` / 分隔 `#1E1F22` | `#C6C7CC` / 分隔 `#E8E8EC` |
| 主色 | 白（`#FFFFFF`，onPrimary 黑） | 黑（`#000000`，onPrimary 白） |

- 强调色可选：个性化里第一项「黑白」是默认，选其它颜色只替换 primary 系，中性色仍是黑白。
- 语义：`theme.liquid_glass_enabled`（默认开）、`theme.mode`（system / light / dark）。
- 设置页文案已从「浅色/深色模式」改成「白天（白）/ 夜间（黑）」。

## 2. 液态玻璃 token

`AppGlassTheme` 通过 `ThemeExtension` 挂在 `ThemeData` 上，页面里用 `context.glass` 取：

```dart
final glass = context.glass;   // fill / fillStrong / border / highlight / shadow / blurSigma
```

| 字段 | 夜间 | 白天 | 用途 |
| --- | --- | --- | --- |
| `fill` | 白 70% → `#B30F1012` | 白 72% → `#B8FFFFFF` | 普通玻璃卡 |
| `fillStrong` | `#E6141517` | `#EDFFFFFF` | 悬浮播放条、侧栏、弹层 |
| `border` | 白 15% | 黑 8% | 1px 玻璃边缘 |
| `highlight` | 白 12% | 白 80% | 顶部斜向高光（左上一抹亮） |
| `blurSigma` | 24 | 22 | 高斯模糊半径 |

三个组件都吃这套 token：

- `LiquidGlassCard`：底色 + 顶部斜向高光 + 1px 亮边 + 26px 柔和投影 + 按下 0.982 缩放。
- `LiquidGlassCapsule`：胶囊标签/按钮（快捷入口用它）。
- `LiquidGlassSheetContainer`：底部弹层的玻璃底板。

背景层 `LiquidGlassBackground` 不再是纯色：夜间是纯黑 + 三团极弱白光（10%/6%/5%），
白天是纯白 + 三团极弱灰光（5%/3.5%/3%），径向渐变画在 `CustomPainter` 上，静止时也
像有光在玻璃后面，卡片模糊才有可折射的内容。用中性光不用彩色光，避免玻璃边缘脏色。

## 2.1 外壳玻璃材料（2027-01-01 定版，`glass_surface.dart`）

上面那套 `AppGlassTheme` token 是页面内小组件的老口径；**外壳**（顶栏三块、左栏、播放条、内容面板、内容卡）现在统一走一种材料 `GlassSurface`，按档位调厚度，不再一个板块一套手调参数。

三档：`panel`（左栏/顶栏/内容面板）、`bar`（播放条，要更实）、`card`（内容卡，实心可读）。

一块玻璃画五道，光源统一在**左上**：

| 道 | 内容 | 深色 | 浅色 |
|:---|:---|:---|:---|
| ① 投影 | 一近一远：blur10 下沉 + blur4 贴边 | 黑 18% / 8% | 黑 5% / 3% |
| ② 面 | 上亮下暗竖直梯度 | 白 10.5%→2.8% | 白 30%→12% |
| ③ 受光带 | 高的板块走斜向软带；≤88 高的横条走「左亮右暗」 | 白 5.5% | 白 10% |
| ④ 内侧受光 | 上/左吃光变亮、下/右背光变暗；跨度 9~13px 的多段渐变（0/16%/46%/100% 衰减），**按外形 clipPath 让光自己绕过圆角** | 上 22%→0 / 侧 16% / 下 11% | 上 30%→0 / 侧 22% / 下 6% |
| ⑤ 轮廓 | 只剩一圈 1px 发丝线，只负责把形状读出来 | 白 14% | **黑 10%**（浅底上白线等于没轮廓） |

三条硬口径：
1. **棱边只能是软光，不能是等宽描边**。2027-01-01 两次返工都栽在这：2px 上沿亮线、1.6px 左边亮线、3.2px 固定宽斜面，放大和浅色主题下都读成「画上去的一条线」。判据：把边缘放到 4× 看，亮区必须是**连续衰减、没有结束硬边**；只要能看到一条有头有尾的带子就是错的。
2. **播放条（bar）上沿亮压一半**（×0.55）——上沿紧贴进度轨，顶光不能和轨道抢；左端那段弧已经取消，靠 ④ 的软光带保留「光从左上进来」。
3. 浅色主题的播放条整块压暗（淡紫灰叠色，面板亮度 226→118），进度才画得出来；内容卡不是玻璃面，是「白面上浮」：浅色主题卡比面板亮一档（白 26%→10%），深色主题卡比面板暗一点（白 5.5%→1.8%），配 1px 细棱 + 两层落影。

四条底色口径（2027-01-01 补，前三条是踩坑换来的）：

1. **渐变收尾必须用「同色 + alpha 0」，禁止 `Color(0x00000000)`**。Flutter 的渐变在非预乘空间插值，收到透明黑会把中段整片压暗——L1 三团光场之前就是这么把浅色底压成灰蓝 156,167,200 的（本该是 244,247,255 一带）。这一条不只影响底，凡是画 RadialGradient 都要遵守。
2. 浅色底 = 冷白 → 淡蓝紫（`#F4F7FF → #DCE4F6`）+ 三团淡色光；玻璃面板面只叠白 30%→12%，靠**底**给颜色，不靠面板给颜色。
3. 内容卡（可读性优先）永远比面板更实：浅色卡白 64%→48%，深色卡白 7.2%→4.5%。
4. 一屏：首页 / 发现页在 1336×864 下不出现滚动条，比例见 `layout-skeleton.md` 2.3。

## 3. 布局自适应

沿用底座断点，不改导航结构：

| 宽度 | 布局 |
| --- | --- |
| < 720 | 手机：底部玻璃 Dock（含中心唱片）+ 迷你播放条，首页单列 |
| ≥ 720 且非桌面平台 | 平板：左侧 NavigationRail + 悬浮迷你播放器 |
| ≥ 720 且 Windows/macOS/Linux | 桌面：左侧 Rail + 底部 84px 播放条 + 可选右侧队列抽屉 |

首页内部再按 900 断点切两套排版：桌面搜索框在标题右侧、资料库/音源三列并排；
手机搜索框单独一行、卡片单列堆叠。

## 4. 首页结构（打开即有内容）

1. **问候头**：`Cielora` + 音源状态胶囊（未配置 / N 个已启用，点击进音源页）+ 「晚上好，12 月 26 日 · 星期六」+ 搜索 + 日夜切换。账号与设置不再放顶栏。
2. **继续收听**：最近播放第一首做封面背景的深色玻璃大卡，桌面右侧带封面。
   无历史时是「欢迎使用 Cielora / 先把声音接进来」+ 配置音乐源 CTA，并放一枚超大声波水印。
3. **快捷入口**：每日推荐 / 排行榜 / 最近播放 / 已下载 / 本地音乐。
4. **最近播放**：横滑卡片，正在播的那首带「播放中」角标。
5. **资料库**：我喜欢 / 已下载 / 本地音乐，真实计数。
6. **音乐源**：网易云（WY）/ QQ 音乐（TX）/ 汽水（SD）三张卡 + 接入说明弹层。

首页**不依赖登录、不依赖任何在线接口**：历史来自 `PlaybackHistoryService`（本地
SharedPreferences），计数来自 `AuthController.likedCount` / `DownloadController` /
`LocalMusicController`。这也是这次敢去掉登录门槛的前提。

## 5. 游客优先

`main.dart` 的 `home` 之前是 `ListenableSelector`：未登录就整屏渲染 `LoginPage`，把
`AppShell` 完全挡掉。现在改成**永远先给 `AppShell`**：

- 桌面端账号入口挂在左栏品牌标上（悬停提示「登录」），窄屏保持在首页顶栏「登录」胶囊。
- `LoginPage` 改成可路由打开：新增 `LoginPage.open(context, auth:, api:)` 与可选的
  `onClose`（左上角出现关闭按钮），不再只能当根页面。
- 未登录时设置页只显示登录项，登录后才出现「我的 VIP / 退出登录」。

### 5.1 左栏导航（桌面端）

| 区块 | 内容 | 行为 |
| --- | --- | --- |
| 顶部 | 品牌标 + 字标 `Cielora` | 整块即账号入口：游客进登录页，已登录弹玻璃账号面板；已登录时标右下角有绿色小点 |
| 中部 | 首页 / 排行榜 / 电台 / 我的 / 设置 | 选中态是**一条高亮玻璃条**，`AnimatedPositioned` 300ms 滑动换位，尺寸恒定（不再出现一大一小） |
| 底部 | 折叠 / 展开开关 | 展开 216px 显示文字，折叠 76px 只留图标（图标加 Tooltip）；状态存 `ui.rail.collapsed`，重启还原 |

动效只用 Flutter 自带 `AnimatedContainer` / `AnimatedPositioned` / `AnimatedSize` /
`AnimatedRotation`，不引第三方动画库；折叠与滑动都是合成层动画，滚动时不额外吃 GPU。

## 6. 图标流水线

图标就是左栏那枚细线品牌标的实体版：**浅瓷白玻璃底 + 近黑细线圆环 + 五根圆头音波条**。
矢量定义在 `lib/ui/widgets/brand_mark.dart`，位图由 `tool/render_icon.py`（Pillow，
4× 超采样 + LANCZOS）确定性渲染，可随时重跑：

```powershell
python tool\render_icon.py
```

| 产物 | 用途 |
| --- | --- |
| `assets/icon/app_icon_1024.png` | 满版方图：iOS 15 档、Android legacy |
| `assets/icon/app_icon_squircle_1024.png` | 圆角方 + 透明留边：macOS 7 档、Windows `.ico` |
| `assets/icon/app_icon_mark_1024.png` | 纯标透明底：Android 自适应前景 / monochrome |
| Android | `mipmap-*dpi/ic_launcher.png`（48–192）、`ic_launcher_round.png`、`ic_launcher_foreground.png`（108dp 画布，标占 60%），`ic_launcher.xml` 背景 `@color/ic_launcher_background` `#F7F7FA` |
| Windows | `windows/runner/resources/app_icon.ico`：16/24/32/48/64/128/256 七档 PNG-in-ICO |
| 应用内 | `lib/assets/logo_app.png`（512，圆角方） |

≤24px 的尺寸走**简化版**（去掉底盘与内圈、描边与音波条加粗），否则 16px 会糊成一个黑点。


## 7. 已知取舍

- 汽水音乐没有现成洛雪脚本（抖音系、无公开网页接口）。协议层已预留扩展键 `sd`，
  `PlatformKey.priorityOrder` 是 `wy → tx → sd → kg → kw → mg → local`，聚合搜索结果
  按这个顺序展示，所以脚本一到位就自动生效，不用改 UI。
- 首页的「每日推荐 / 排行榜」目前指向搜索页与资料库，等 M3（洛雪 `.js` 兼容层）
  接好之后换成源驱动的真实榜单。
- 浮层、弹层的模糊半径统一走 `blurSigma`，低端机可关「动态视觉效果」整体降级。
- 平台状态：Windows 已编译实测；Android 工程与图标齐备但本机缺 cmdline-tools、未编译；
  iOS / macOS 需在 Mac 上构建；Linux 目录 `linux/` 已生成，`BINARY_NAME` 与窗口标题已改成
  `io.github.xweier.sonora`，但本机没有 Linux 环境，未做编译验证。

## 8. 侧栏的「无框」规则（第八轮定稿）

左栏刻意**不再有自己的底板和描边**：

- 容器：`color: Colors.transparent`，删掉原来的 `surfaceContainerLowest` 填充与 `Border(right: outlineVariant)`。
  导航直接浮在 `LiquidGlassBackground` 的柔光上，展开 / 折叠都不会出现「一整块带边框的面板」。
- 层级靠**选中态**表达：`_RailHighlight` 是一条 `AnimatedPositioned` 的玻璃条（300ms，
  `top = index * 52 + 2`，高 48，白 17%→9% 渐变 + 1px 亮边 + 投影），位置滑动、尺寸恒定。
- 顶部账号入口（品牌标 + 字标）悬停时只做 `AnimatedScale` 1.06，**不铺底板**，避免顶部常驻一个框。
- 底部「收起」按钮去掉描边，只剩 36px 高的图标 + 文字，悬停时一层 5% 灰底。
- 交互反馈只允许出现在「悬停 / 按下 / 选中」三种瞬时状态，不允许出现常驻描边。

## 9. 全局动效

| 场景 | 实现 | 参数 |
| --- | --- | --- |
| 切页 | `_LazyIndexedStack` 内 `FadeTransition` + `SlideTransition`（fade-through） | 240ms，透明度 .55→1，位移 y +1.2%→0，`AppMotion.ease` |
| 侧栏折叠 | `AnimatedContainer(width)` | 216 ↔ 76，`AppMotion.normal` |
| 选中条滑动 | `AnimatedPositioned` | 300ms |
| 玻璃卡片悬停 | `AnimatedScale` 1.006 + 边框提亮 16% | 140ms（仅桌面端指针） |
| 玻璃卡片按下 | `AnimatedScale` 0.982 | 140ms |

所有动画只用 Flutter 自带 `Animated*` / `AnimationController`，不引第三方动画库。

## 10. 字体

`Inter`（OFL-1.1）承载拉丁字母与数字，中文走系统字体回退链，详见 `docs/typography.md`。
代码入口：`AppTheme.fontFamily` / `AppTheme.fontFamilyFallback`。

## 6. 设置页三栏（2027-01-01 定稿）

- 结构：左栏 = 书的目录（9 章，每章实心 icon）→ 章内小节列（`_indexWidth=168`、`_indexGap=20`，只显示当前章的小节）→ 正文把整章平铺、可滚到底、可通过小节列快速定位。
- 只有一个 pane 的章隐藏小节列（`AnimatedSize` 160ms），不做「仅一个小节」的孤列。
- 设置态顶栏：齿轮 `AnimatedSize` 收成 0（月亮自动右移 34 落到原齿轮位）、搜索框 hint 改「搜索设置项…」、Enter 不再提交搜索。
- 设置搜索跨全部九章；结果按「章 › 段」分组，点结果 = 切章 + 清词 + 落到该段（`focusPaneId`）；搜索态隐藏小节列、左栏高亮淡出（`highlightCurrent`）。
- 材料全走 `GlassSurface`；段内自带大标题靠 `SettingsPaneHeaderScope(hidden:true)` 收起，禁止 12px 段头 + 20px 同名标题套娃。
- 中文小字：小节列 13px w400 + 整数行高 16；12.5px + w500/w700 合成粗体会糊。
