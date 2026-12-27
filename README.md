# Cielora（天空之音）

一个自绘**液态玻璃**界面的跨平台音乐播放器：黑白双主题、零内置可播放音源、音源走插件，本地曲库优先。

用 Flutter 单套代码同时构建 Android / iOS / Windows / macOS。当前以 **Windows 桌面端**为主力验证平台。

![Flutter](https://img.shields.io/badge/Flutter-3.50%2B-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.11%2B-0175C2?logo=dart&logoColor=white)
![License](https://img.shields.io/badge/License-AGPL--3.0-black)
![Platform](https://img.shields.io/badge/Platform-Windows%20%7C%20Android%20%7C%20iOS%20%7C%20macOS-lightgrey)

![首页（深色）](docs/screenshots/home-v10-dark.png)
![首页（浅色）](docs/screenshots/home-v10-light.png)

![播放列表聚合页](docs/screenshots/playlists-v11.png)
![本地音乐](docs/screenshots/local-v11.png)

> 本项目**不内置任何可播放的音源或音频直链**。软件本体只提供播放器、曲库、界面与插件宿主，搜索与播放地址来自你自己导入的音源插件。
> 榜单、每日推荐等展示用的曲目元数据默认走一个公开聚合接口（可在设置里改成自建地址）。
> 项目仅供个人学习与研究使用，请支持正版音乐。

---

## 特性

- **液态玻璃视觉**：自绘玻璃层（Liquid Glass）、菲涅尔亮边、顶部高光与柔和阴影；不套 Material 默认外观，界面无常驻描边框
- **黑白双主题**：夜间纯黑 + 白色主色，日间纯白 + 黑色主色，一键切换并记忆
- **折叠左栏**：216px / 76px 两档，选中项用单一滑动指示条过渡，折叠状态持久化
- **游客优先**：打开即内容首页，不登录也能播放、搜索、管理本地曲库；登录只用于同步云端歌单
- **播放列表聚合**：左栏「播放列表」把最近播放、已下载、本地音乐三块收进一个页面，用胶囊切换
- **本地音乐**：目录扫描 + **单文件导入** + **拖拽进窗口导入**；读内嵌封面与标签，支持同名 `.lrc` 侧车歌词
- **零内置音源**：音源以 MusicFree `.js` 插件形式手动导入，插件不随仓库分发；插件在 QuickJS 沙箱里运行（`kw/kg/tx/wy/mg/sd/local`、`128k/320k/flac/flac24bit`）
- **多源聚合**：并发搜索、跨源去重、失败逐级降音质、再失败换源重搜
- **播放内核**：Android 走 Media3/ExoPlayer，iOS/macOS 走 AVPlayer，Windows 走 WASAPI，异常格式由 libmpv 兜底
- **歌词**：LRC 逐行 + KRC 逐字高亮，桌面歌词悬浮窗
- **单实例**：重复双击只保留一个窗口并把已有窗口提到前台（崩溃留下的孤儿互斥量也能兜底启动）
- **启动尺寸稳定**：按当前工作区 92%×90% 计算、上限 1440×950 并居中，启动后不再跳变
- **数据全在本机**：歌单、收藏、播放历史、下载都在本地，无账号体系、无云端上传

## 平台状态

| 平台 | 状态 | 说明 |
|---|---|---|
| Windows 10/11 | ✅ 主力验证 | 每轮改动实机编译验证，产物 `build/windows/x64/runner/Release/cielora.exe` |
| Android | 🟡 可构建 | 骨架与权限已接，未做机型适配测试 |
| iOS / macOS | 🟡 可构建 | 需要 macOS 主机 + Xcode，未实测 |
| Linux | 🟡 骨架 | 有脚手架与 MPRIS 支持，未验证 |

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

**扫不到某首歌时先看两件事**：① 该文件所在目录有没有加进「扫描目录设置」（扫描只按已配置的根目录跑，不会自动向上找）；② 目录是否在 OneDrive/网盘等虚拟盘上。也可以用「导入音频文件」或直接把文件拖进窗口，绕过目录配置。

## 快速开始

环境：Flutter 3.50+ / Dart 3.11+，Windows 构建需要 Visual Studio 2022（Desktop development with C++）。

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

> Windows 上如果构建报 `Flutter failed to create a link ... .plugin_symlinks\<plugin>`（`errno 2`），是 Flutter 建插件软链接的已知抖动：它每次构建只补一条链接却直接中断，**连续多跑几次 `flutter build windows --release`** 就会推进到全部建好。也可以先跑 `tool/fix_plugin_links.ps1` 按 `.flutter-plugins-dependencies` 预建链接。

## 目录结构

```
lib/
├── config/         # 应用常量（名称、版本、目录名、接口地址）
├── models/         # 数据模型（Song / Lyric / Playlist / RankBoard ...）
├── controllers/    # 业务控制器（播放、下载、本地曲库、主题、账号）
├── services/       # 原生通道、缓存、下载、歌词、封面、更新检查
├── sources/        # ★ 音源插件宿主
│   ├── platform_keys.dart       # 平台与音质标识（对齐洛雪）
│   ├── track_ref.dart           # 插件侧通用曲目标识
│   ├── music_source.dart        # 插件统一接口 + 失败类型
│   ├── plugin_manifest.dart     # 插件清单模型与校验
│   ├── declarative_runtime.dart # 声明式运行时（纯 Dart）
│   ├── source_store.dart        # 插件持久化
│   └── source_manager.dart      # 多源聚合、去重、兜底、直链缓存
└── ui/
    ├── pages/      # 页面（首页 / 每日推荐 / 排行榜 / 播放列表 / 电台 / 本地音乐 / 设置 / 关于 ...）
    ├── widgets/    # 通用组件（glass_page.dart 等统一子页外壳）
    └── adaptive_layout.dart     # 手机 / 平板 / 桌面三套断点
docs/               # 设计规范、插件规范、架构决策、验收清单、实机截图
tool/               # 构建与图标生成脚本
```

设计规范见 [`docs/design-system.md`](docs/design-system.md)，布局骨架见 [`docs/layout-skeleton.md`](docs/layout-skeleton.md)，字体口径见 [`docs/typography.md`](docs/typography.md)，音源插件规范见 [`docs/plugin-spec.md`](docs/plugin-spec.md)。

产品需求文档见 [`PRD.md`](PRD.md) —— 产品定位、每项功能的优先级与验收标准、平台矩阵与里程碑、已知限制与待决问题都在那里。**动手加功能之前先看它**：里面写了为什么某些事情有意不做。

## 音源插件

软件本体不含任何音源，插件也不随仓库分发，全部由你手动导入：

- **MusicFree `.js` 插件**（主力协议）：粘贴插件脚本地址即可，插件在应用内的 QuickJS 沙箱里运行，负责搜索、榜单、歌单、歌手、每日推荐与取播放地址
- **订阅索引**（MusicFree 生态常见的 `index.json`）：粘贴订阅地址，一次导入里面列出的全部插件
- **本地文件**：也可以把 `.js` 插件文件下载到本地后选择导入
- **洛雪 `.js` 脚本**：目前只保存备用，运行时尚未接入，不参与搜索与播放

导入后由 `SourceManager` 统一调度：多源并发搜索 → 按「歌名 + 歌手」指纹去重 → 取链失败逐级降音质 → 同平台换源 → **跨平台兜底**（拿歌名与歌手去其它平台的源找同一首歌）。平台键 `kw / kg / tx / wy / mg / sd / local`，音质键 `128k / 320k / flac / flac24bit`。

> 插件里如果有作者自建的中转服务（常见于需要解析 VIP 直链的插件），那个服务挂了或额度用完时，取链会失败并提示 HTTP 429，属插件侧问题，与播放器无关。

## 路线图

| 阶段 | 内容 | 状态 |
|---|---|---|
| M0 | 四端工程骨架、包标识、依赖 | ✅ |
| M1 | 播放内核（原生代理 + 后台播放） | ✅ |
| M2 | MusicFree 插件宿主（QuickJS 单引擎） | ✅ 可用 |
| M3 | 洛雪 `.js` 运行时（取址/歌词兜底） | 🚧 未开始 |
| M4 | UI 全面重设计（液态玻璃 + 双主题 + 折叠左栏） | ✅ 已落地，持续打磨 |
| M5 | 首页/子页版式迭代、关于页与在线更新 | 🟡 进行中 |
| M6 | 四端打包发版 | 🟡 仅 Windows |

## 已知限制

- 洛雪 `.js` 音源运行时未接入，这类插件导入后不参与搜索与播放
- 每日推荐、排行榜、歌单里的曲目能展示，但**能否播放取决于是否装了可用的音源插件**
- 本地音乐只读文件内嵌封面，不会联网补封面；在线歌词需要音源匹配，当前只有本地 `.lrc`
- 关于页的打赏二维码是占位，等待素材
- 移动端与 macOS 未做真机验收

## 许可与致谢

- 本项目以 **AGPL-3.0** 发布，全文见 [LICENSE](LICENSE)
- 界面骨架与部分业务实现基于 [umr-xiaomai/kgka_Music_hl](https://github.com/umr-xiaomai/kgka_Music_hl)（上游 README 声明 MIT），已保留署名，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)
- 拉丁字符与数字使用 [Inter](https://github.com/rsms/inter)（SIL Open Font License 1.1，可商用、可嵌入、可修改）；中文/日韩不打包字体，交给系统字体回退，详见 [`docs/typography.md`](docs/typography.md)
- 应用图标为本项目自绘矢量品牌标

## 反馈

发现 bug 或有功能建议，欢迎开 [Issue](https://github.com/aboyweier0120/cielora/issues)。提问题时请附上系统版本、是否装了音源插件，以及 `设置 → 日志` 里的相关片段。
