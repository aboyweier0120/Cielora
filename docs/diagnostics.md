# 诊断与设置页结构（2026-12-28）

出问题时用户手里要有一份「拿来就能定位」的东西，而不是让用户自己去 `%APPDATA%` 里翻日志。
这一版把诊断从「塞在存储页里的一个日志窗口」升级成独立的一页。

## 1. 设置页左栏（8 项）

`音源 / 播放 / 歌词 / 外观 / 下载 / 存储 / 诊断 / 关于`

- 每页顶部那块「标题 + 一句说明」**删掉**：与左栏选中项重复，白占 60px。
- 「存储与诊断」拆成两项：**存储**只管占空间的（数据缓存 / 播放缓存 / 上限），
  **诊断**只管取证。后期整合进关于页时，放两张入口卡。
- 关于页顶部那张「关于 Cielora / 开源许可」双行卡**删掉**：与下面的品牌卡内容重复，
  版本与许可已经在品牌卡的 chips 里。

## 2. 诊断页内容

| 区块 | 内容 |
|:---|:---|
| 状态总览 | 版本（构建号）· 系统 · 本次已运行多久 · 上次是否异常退出 · 音源启停数 · 日志占用 |
| 导出 | 「导出诊断包」zip、「复制诊断报告」纯文字、「打开所在文件夹」 |
| 历史异常退出 | 最近 5 条（启动时间 · 运行时长 · 最后活动 · 版本），最多存 20 条，可清空 |
| 运行日志 | 复用内嵌日志视窗：按级别过滤、搜索、清空、导出 |

## 3. 会话哨兵（异常退出判定）

- 启动写 `<appSupport>/diagnostics/session.json`（startedAt / lastSeenAt / version / os），
  每 30 秒心跳刷新 `lastSeenAt`；正常退出（走关闭按钮 → `quitApp`）删掉该文件。
- 启动时发现文件还在 → 上次是异常结束（崩溃、强杀、AppHang 后被系统结束），
  记一条到 `exits.json`（最多 20 条），并顺手把最新日志尾部 500 行存成
  `previous-session-tail.log`。
- 判定只看「文件是否残留」，不猜原因；原因交给日志与系统事件。

## 4. 诊断包结构

`cielora-diagnostics-<version>-<yyyymmdd-hhmm>.zip` → 导出到「下载 / Cielora Diagnostics」

```
report.md                    版本/系统/Dart/CPU/内存/会话/音源概要/最近异常退出/日志尾 200 行/复现步骤填空
logs/app-*.log               近 3 天，单文件最多 5MB
logs/previous-session-tail.log  上次会话最后 500 行
crash/windows-events.txt     Get-WinEvent 抓 Id 1000/1001/1002（崩溃 / 错误报告 / 挂起），最近 20 条
state/sources.json           音源清单（id/名称/版本/类型/开关/分类），不含脚本正文
state/prefs.json             shared_preferences 脱敏版：URL 去查询串、token 类打码、>8000 字的项省略
state/abnormal-exits.json    历史异常退出原始记录
manifest.json                每个文件的字节数与 sha256
```

为什么是这些：崩溃/卡死定位通常只需「版本 + 系统 + 最近日志 + 系统挂起事件 + 复现步骤」，
插件脚本正文既大又涉版权，所以只留清单；偏好里会夹带用户的音源 URL 与本地路径，
所以去查询串、打码 token。

## 5. 边界（明确不做）

- **只做本地导出（L1）**：不发邮件、不自动提 Issue、不经 `gh-proxy` 之类第三方代理上传。
  原因：只读加速站不代理 `POST /api.github.com`，且把 `Authorization: Bearer` 交给第三方等于泄露 token；
  GitHub 网页表单还需要用户自己的登录 Cookie，第三方代理代办不了。
- 用户侧的反馈通道：后续由作者建 QQ 群，用户导出诊断包后自行发送。
- 不采集：窗口截图、播放内容、搜索历史正文（`search_history` 原样带出但只有 40 字，往后若变长要再裁）。

## 6. 落地位置

- `lib/services/diagnostics_service.dart`：哨兵 / 报告 / 诊断包 / 事件日志抓取 / prefs 脱敏
- `lib/ui/pages/diagnostics_block.dart`：诊断页三块卡 + 内嵌日志
- `lib/ui/settings_section.dart`：`SettingsSection` 新增 `diagnostics`
- `lib/main.dart`：`beginSession()` + 30 秒心跳；关闭流程先 `endSession()` 再退出
