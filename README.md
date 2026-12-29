# Cielora（天空之音）

一个自绘**液态玻璃**界面的跨平台音乐播放器：黑白双主题、**零内置音源**、音源走插件，本地曲库优先。

Flutter 单套代码构建 Windows / Android / iOS / macOS / Linux，当前以 **Windows 桌面端**为主力验证平台。

![Flutter](https://img.shields.io/badge/Flutter-3.50%2B-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.14%2B-0175C2?logo=dart&logoColor=white)
![License](https://img.shields.io/badge/License-AGPL--3.0-black)
![Platform](https://img.shields.io/badge/Platform-Windows%20%7C%20Android%20%7C%20iOS%20%7C%20macOS-lightgrey)

![首页（深色）](docs/screenshots/home-dark.png)

> **本项目不内置任何音源、音频直链或第三方接口地址。**
> 软件本体只提供界面、播放内核、曲库与插件宿主；搜索、榜单、歌单、播放地址全部来自**你自己导入的插件**。
> 插件不随仓库分发，本项目也不提供、不推荐、不引导任何音源市场或订阅地址。
> 项目仅供个人学习与研究使用，请支持正版音乐，遵守你所在地区的法律法规与各平台服务条款。

---

## 它不是「一个带曲库的播放器」

Cielora 的定位是 TVBox 式的**空壳**：只有播放器和界面，内容通道完全交给你。

- 不在应用里内置任何音乐接口、示例插件或"一键装源"入口
- 不搭建中转服务，不做推荐位导流，不内置任何平台账号体系
- 曲目元数据（榜单、歌单、每日推荐的候选池）也只从你导入的插件里取；**能播放的前提是装了一个可用的源**

首次启动会给出免责声明，然后是三步可跳过的使用向导（导入插件 → 试播一首 → 完成）。

---

## 界面与结构

一套外壳 + 内容区模板 + 整窗独立页，是本项目最核心的版面约定。

### 外壳（所有主页面共用）

| 区域 | 尺寸 | 说明 |
|---|---|---|
| 顶栏 | 高 60 | 左：问候行（`中午好，12:57 · 12 月 29 日 · 星期二` + 音源状态）；右：搜索框 / 主题 / 设置 / 窗口按钮 |
| 左侧导航 | 展开 240 / 折叠 64 | 首页 · 发现 · 最近播放 · 我的；选中态用单一滑动指示条 |
| 内容展示区 | 默认 **1096 × 720** | 由窗口 1336 × 864 减去顶栏、导航、播放条得到 |
| 播放条 | 高 84 | 封面 / 曲名歌手 / 上一首下一首 / 播放暂停 / 进度 / 音量 / 队列，切歌不停 |
| 默认窗口 | **1336 × 864** | 不按屏幕比例铺满；最小窗口 1024 × 640，最小宽度以下导航自动折叠 |

二级页**不铺满全屏**：导航栏、顶栏、播放条常驻，只在内容展示区里换内容，顶栏左侧的问候行退让成 `← 页面标题`。

### 内容展示区里的五种页面模板

| 模板 | 用在哪 | 形态 |
|---|---|---|
| 一屏卡 + 横滑行 | 首页 | 顶部三张可播卡（每日推荐 / 私人漫游 / 熟歌模式），下方内容模块单行横滑、露半张提示更多 |
| 模块网格 | 发现 | 4 × 2 共 8 个模块卡，每张学一张、带可用性状态点 |
| 组合列表 | 我的 / 榜单 / 歌单详情 | 胶囊切分组 + 限宽 880 的歌曲列表，行高 56，操作区悬停才现形 |
| 状态化页面 | 搜索 | 空态 / 结果 / 失败三态，结果按音源分列 |
| 目录二级页 | 全部榜单 / 歌单分类 / 歌手 / 曲风 | 左侧 176 宽分组 rail + 右侧内容，窄于 760 自动折叠成下拉 |

### 三个整窗独立页

`设置`、`播放页`、`登录` 走 `rootNavigator`，整窗替换外壳（进设置时主导航让位，只保留返回与窗口按钮）。

![发现](docs/screenshots/discover.png)
![我的 · 最近播放](docs/screenshots/mine.png)

---

## 功能

### 首页

- **每日推荐**：北京时间每天 6:00 换一批，30 首当天固定、跨天换批、7 天内不重复；点进去是「今日推荐」清单，可以整批入队
- **私人漫游**：只挑你没听过的
- **熟歌模式**：只放你听过的和收藏的
- 下方 **热歌榜 / 新歌榜 / 推荐歌单** 三个模块按内容聚合（不按单个源分组），点「查看全部」进三级页

### 发现

8 个模块：最近热歌、新歌上架、飙升榜、全部榜单、推荐歌单、歌单分类、歌手、曲风。每个模块卡右上角有状态点（绿=可用 / 橙=部分源不提供 / 灰=未接入音源）。

### 搜索

- 类型只保留**单曲 / 专辑 / 歌手 / 歌单**，砍掉歌词与 MV
- 结果**按音源分列**，不跨源混排；默认选中第一个可用源，其余源常驻待选
- 结果页是常驻**快照**：搜完点左栏去别的页面，搜索词和结果都保留，点搜索条左侧 `←` 直接拉回原结果，零请求；只有把关键词删空才销毁快照、回到首页
- 有词时搜索框右侧给一个 `✕` 一键清空（清空后停在聚焦，方便接着打新词）
- **失败源不占主展示位**：成功的源排在前面，读不到的源整组收进末尾的 `⚠ N 个源失败`，点开是居中模态，一行一个源写人话原因（超时 / 没写搜索 / 网络不通），可以单源重试或全部重试
- 同一个源连着两次搜不到会被**降权**：下一轮不再自动排进第一批，落到「其余 N 个源 · 未搜」里等你手点；成功一次立刻恢复。降权的源在模态里点「恢复自动搜」即可退出（不做静默永久拉黑）

![搜索](docs/screenshots/search.png)

### 播放

- **just_audio** 作主通道，桌面端底层走 **media_kit / libmpv**（Windows、Linux），Android 走 ExoPlayer，iOS / macOS 走 AVPlayer
- FLAC 无损、跨源自动回退、多档音质降级、下一首预取
- 播放队列、播放历史、最近播放、睡眠定时、倍速与音效
- 桌面歌词悬浮窗、LRC 逐行 / KRC 逐字

### 音源

- **MusicFree 插件协议**为主通道（搜索 / 榜单 / 歌单 / 歌手 / 每日推荐）
- **洛雪 LX `.js` 脚本**只做最后一公里：插件拿不到播放地址时，用它按平台曲目 id 换一个地址；不参与搜索与榜单
- 音源管理页：单体源与聚合源都是卡片，聚合卡展开进模态对话框逐源管理；绿 / 红 / 灰三色状态灯，支持按「全部 / 音乐 / 非音乐 / 失败」筛选
- 只专注**网易云 / QQ / 酷狗 / 酷我 / 咪咕 / 汽水**六类音乐源；DJ、电台、听书这类非音乐源会被识别出来并**自动关闭**（只关不删，需要时随时打开）
- 导入方式只有两种：**手动粘贴 URL** 或 **选择本地 `.js` 文件**，不做推荐订阅入口


### 本地音乐

- 目录扫描（按你配置的根目录跑）、**单文件导入**、**拖拽进窗口导入**
- 读内嵌封面与标签；同名 `.lrc` 侧车歌词；flac 可正常扫描与播放
- 支持的扩展名与格式见下方表格

### 设置与诊断

音源 · 播放 · 歌词 · 外观 · 下载 · 存储 · 诊断 · 关于（最多两级，不做三级）。

诊断页给的是**能直接拿去修 bug 的东西**：异常退出哨兵记录（含系统事件日志）、运行日志查看、一键导出诊断包（报告 / 日志 / 挂起事件 / 音源清单），只落在本地，不上传。

---

## 音源插件

软件本体不含任何音源，插件不随仓库分发：

| 导入形态 | 说明 |
|---|---|
| MusicFree `.js` | 粘贴单个插件脚本地址，或选本地文件 |
| 订阅索引 `index.json` | 粘贴订阅地址，一次导入里面列出的全部插件（聚合卡，可整体开关） |
| 洛雪 LX `.js` | 只提供取链与歌词封面兜底 |

所有脚本在应用内的 **QuickJS** 沙箱里跑（全平台单引擎，不引第二套 JS 运行时），不碰你的文件系统。

> 插件里如果带作者自建的中转服务（解析 VIP 直链常见这种），那个服务挂了或额度用完时取链会失败并提示 HTTP 429——属插件侧问题，与播放器无关。

---

## 本地音乐支持的格式

扫描目录与单文件导入共用同一份白名单：

| 容器 / 编码 | 扩展名 | 备注 |
|---|---|---|
| MP3 | `.mp3` | 读 ID3 标签与内嵌封面 |
| FLAC | `.flac` | 读 Vorbis Comment 与内嵌封面 |
| MP4 / AAC 容器 | `.m4a` `.m4b` | 读 iTunes 标签与封面 |
| WAV | `.wav` | 通常无标签 |
| OGG / Vorbis | `.ogg` | — |
| AAC 裸流 | `.aac` | — |
| Opus | `.opus` | — |
| WMA | `.wma` | 标签支持有限 |
| AIFF | `.aiff` `.aif` | — |

扫不到某首歌时先看两件事：① 文件所在目录有没有加到「扫描目录」（扫描只按已配置的根目录跑）；② 目录是否在 OneDrive / 网盘这类虚拟盘上。也可以直接「导入音频文件」或把文件拖进窗口。

---

## 平台状态

| 平台 | 状态 | 说明 |
|---|---|---|
| Windows 10/11 | ✅ 主力验证 | 每轮改动实机编译验收，产物 `build\windows\x64\runner\Release\cielora.exe` |
| Android | 🟡 可构建 | 骨架、权限、后台播放通知已接，未做机型适配测试 |
| iOS / macOS | 🟡 可构建 | 需 macOS 主机 + Xcode，未实测 |
| Linux | 🟡 骨架 | 脚手架 + MPRIS，未验证 |

---

## 快速开始

环境：Flutter 3.50+ / Dart 3.14+；Windows 构建需要 Visual Studio 2022（Desktop development with C++）。

```powershell
flutter pub get
flutter run -d windows
```

打包：

```powershell
flutter build windows --release          # 产物：build\windows\x64\runner\Release\
flutter build apk --release
flutter build macos --release
flutter build ios --release --no-codesign
```

两个 Windows 构建的坑，撞上了按这个处理：

1. **`Flutter failed to create a link ... .plugin_symlinks\<plugin>`（errno 2）**：Flutter 建插件软链接时每次只补一条就中断，连着多跑几次 `flutter build windows --release` 会推进到全部建好；也可以先跑 `tool/fix_plugin_links.ps1` 预建链接。
2. **`mpv-dev-x86_64-*.7z Integrity check failed`**：`media_kit_libs_windows_audio` 会在首次构建时下载 libmpv，网络不好会拿到 0 字节文件。删掉 `build\windows\x64\mpv-dev-*.7z` 重新构建，或用浏览器/代理把官方 releases 里的同名包下到这个路径（MD5 需与包内 `CMakeLists.txt` 一致）。

---

## 目录结构

```
lib/
├── config/         # 应用常量（名称、版本、目录名、更新源）
├── core/           # 通用底座
├── models/         # 数据模型（Song / Lyric / Playlist / RankBoard ...）
├── controllers/    # 业务控制器（播放、下载、本地曲库、主题、每日推荐）
├── services/       # 原生通道、缓存、下载、歌词、封面、更新检查、诊断
├── sources/        # ★ 音源宿主
│   ├── platform_keys.dart    # 平台与音质标识
│   ├── source_runtime.dart   # QuickJS 运行时与 bridge
│   ├── music_source.dart     # 统一接口 + 失败类型
│   ├── source_collection.dart / source_group.dart / source_flavor.dart
│   ├── source_probe.dart     # 可用性检测（三色灯数据来源）
│   ├── catalog_aggregator.dart # 榜单/歌单按内容聚合
│   └── source_manager.dart   # 多源聚合、去重、取链兜底、直链缓存
└── ui/
    ├── layout/     # 骨架常量（skeleton.dart）与断点
    ├── navigation/ # 外壳、路由、顶栏
    ├── pages/      # 页面（首页 / 发现 / 搜索 / 今日推荐 / 音源 / 设置 / 诊断 ...）
    ├── widgets/    # 通用组件（玻璃外壳、歌曲操作菜单、列表行 ...）
    └── onboarding/ # 首启向导
docs/               # 版面规范、插件规范、验收记录、实机截图
tool/               # 构建与资源脚本
```

文档索引：

- 一起干活时的规则书（阶段门禁、事实基线、红线、交付动作）→ [`docs/ai-brief.md`](docs/ai-brief.md)
- 产品定位、优先级、验收标准、平台矩阵、待决问题 → [`PRD.md`](PRD.md)
- 版面与骨架尺寸 → [`docs/layout-skeleton.md`](docs/layout-skeleton.md)
- 设计规范与配色 → [`docs/design-system.md`](docs/design-system.md)
- 字体口径（含许可审计）→ [`docs/typography.md`](docs/typography.md)
- 音源插件规范 → [`docs/plugin-spec.md`](docs/plugin-spec.md)
- 版本更新日志 → [`update.md`](update.md)

---

## 已知限制

- 能不能播放完全取决于你装了什么源；榜单与每日推荐里的曲目能展示，但取链失败时只能换源或降音质
- 洛雪 LX 脚本只做取链兜底，不能单独当搜索源用
- 本地音乐只读内嵌封面，不联网补图；在线歌词要靠源匹配
- 账号同步（登录网易云导入「我喜欢」/ 歌单 / 云盘）目前是预留入口：应用**不内置任何第三方 API 地址**，需要你自己指定服务地址才有内容
- 移动端与 macOS 未做真机验收
- Android 包标识仍是早期占位（`io.github.xweier.sonora`），计划在出包前统一

---

## 许可与致谢

- 本项目以 **AGPL-3.0** 发布，全文见 [LICENSE](LICENSE)
- 界面骨架与部分业务实现基于 [umr-xiaomai/kgka_Music_hl](https://github.com/umr-xiaomai/kgka_Music_hl)（上游声明 MIT），已保留署名，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)
- 拉丁字符与数字使用 [Inter](https://github.com/rsms/inter)（SIL Open Font License 1.1，可商用、可嵌入、可修改）；中文交给系统字体回退，详见 [`docs/typography.md`](docs/typography.md)
- 应用图标为本项目自绘矢量品牌标

## 反馈

发现 bug 或有建议，欢迎开 [Issue](https://github.com/aboyweier0120/Cielora/issues)。

提问题时请附上：系统版本、装了哪类源（MusicFree / LX / 都没装）、复现步骤，以及 `设置 → 诊断` 里导出的诊断包或相关日志片段——没有日志的"闪退"基本无法定位。
