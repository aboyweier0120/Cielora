# 播放内核说明（M1）

## 1. 结论先行

播放内核**已由底座实现且质量高于重写**，本阶段不重写、只做核对与记录。

原因：`lib/services/music_audio_handler.dart`（约 1000 行）里沉淀了大量真机适配细节，
例如 Windows 上 just_audio_windows 把 WinRT `MediaPlayer` 直接暴露成状态流、非 ASCII
本地路径需要映射成 ASCII 别名、iOS 首次设置音源后会误报 `playing=true`、
`stop()` 会释放原生播放器导致下次加载失败等。这些是踩坑换来的，抽象成新接口只会把它们丢掉。

计划里写的"抽 PlayerEngine 接口 + media_kit 兜底"，在本阶段调整为：
**沿用现有 handler，把引擎矩阵写清楚，兜底能力按需在现有代码上开开关。**

## 2. 引擎矩阵（Flutter 代理各平台原生引擎）

| 平台 | 实际底层 | 接入方式 | 后台/系统集成 |
|---|---|---|---|
| Android | ExoPlayer / Media3 | `just_audio` | `audio_service` 前台服务 + 媒体通知 + 音频焦点 |
| iOS | AVPlayer / AVFoundation | `just_audio` | 锁屏、控制中心、CarPlay、AirPlay |
| macOS | AVPlayer | `just_audio` | 系统媒体控制 |
| Windows | WinRT MediaPlayer（WASAPI 输出） | `just_audio_windows` | 媒体键、系统媒体传输控制 |
| Linux | libmpv（FFmpeg） | `just_audio_media_kit` | MPRIS（`audio_service_mpris`） |

注册位置：`lib/main.dart`

```dart
// 只在 Linux 注册 libmpv，Windows 沿用 just_audio_windows。
if (!kIsWeb && Platform.isLinux) {
  JustAudioMediaKit.ensureInitialized(windows: false);
}
```

`AudioService.init(builder: MusicAudioHandler.new, ...)` 负责把 handler 注册进系统媒体框架，
通知渠道名已是「Cielora 播放控制」。

## 3. 关键实现点（改代码前必须知道）

| 位置 | 处理的坑 |
|---|---|
| `music_audio_handler.dart` Windows 分节 | WinRT MediaPlayer 状态流差异，`load()` 可能永久阻塞，需超时兜底 |
| 非 ASCII 本地路径 | `just_audio_windows` 打不开中文路径，需映射成 ASCII 别名后再播 |
| `stop()` 后重载 | 会释放原生播放器，下一次加载必须重建音源 |
| iOS 首帧 | 设置音源后可能短暂误报 `playing=true`，需抑制 |
| 缓冲/卡顿 | 用 just_audio 自身 URI 分类保留 HLS/DASH，缓存文件与网络流共用同一时间轴 |

## 4. 格式兜底策略

当前策略：**按平台选最稳的原生实现，不做全局 libmpv**。

- 正常流（mp3/aac/flac/m4a）走原生，效率与系统集成最好
- 异常格式（APE、少见 FLAC 变体、异常码流）时，可在 `resolve()` 得到直链后，
  对目标平台启用 `JustAudioMediaKit.ensureInitialized(windows: true)` + 重建播放器
- 启用点是 `MusicAudioHandler` 加载音源的分支，不需要改上层 UI

> 这一步留到 M2 接完插件、拿到真实音源链接后再做，避免现在拍脑袋定策略。

## 5. M1 验收清单

| 项 | 判据 | 状态 |
|---|---|---|
| 引擎注册 | 四端各自走原生代理，Linux 走 libmpv | ✅ 代码核对通过 |
| 后台播放配置 | Android 前台服务权限齐全、iOS `UIBackgroundModes: audio` | ✅ 配置齐全 |
| 通知渠道 | 渠道名"Cielora 播放控制" | ✅ |
| 真机播放 | 能播本地文件、切后台不断、锁屏可控 | ⏳ 待 Windows/Android 构建后在真机验证 |

## 6. 与计划的差异说明

| 计划原内容 | 实际做法 | 原因 |
|---|---|---|
| 抽 `PlayerEngine` 抽象 + 两套引擎实现 | 沿用现有 `MusicAudioHandler`，文档化引擎矩阵 | 现有实现已含大量平台适配，重写会丢失且引入回归风险 |
| media_kit 作为默认兜底 | media_kit 仅 Linux 启用，异常格式时按需开关 | 避免包体积与系统集成退化 |
