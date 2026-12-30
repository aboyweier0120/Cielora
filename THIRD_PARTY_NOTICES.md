# 第三方组件与素材声明

## 1. 代码基础

**Sonora（kgka_Music_hl）**
- 仓库：https://github.com/umr-xiaomai/kgka_Music_hl
- 作者：umr-xiaomai
- 许可：上游 README 标注 MIT License，但仓库内未附带项目级 LICENSE 文件
- 使用范围：工程骨架、原生平台通道（Android Kotlin / macOS Swift）、播放与下载等业务实现

> 本项目按其声明的 MIT 条款使用上述代码，并在此保留署名。
> 若权利人对此有不同意见，请提出，我们将立即调整。

## 2. 字体

**Inter**
- 版权：Copyright (c) The Inter Project Authors (https://github.com/rsms/inter)
- 许可：SIL Open Font License, Version 1.1
- 许可全文：`lib/assets/fonts/LICENSE_Inter.txt`
- 使用范围：界面拉丁字母与数字（400 / 500 / 600 / 700 / 800 / 900 六个字重随应用打包）
- 允许：免费商用、嵌入与随软件再分发、修改（含裁剪子集）
- 中文与日韩字形不随包分发，由各平台系统字体提供（回退链见 `docs/typography.md`）

**HarmonyOS Sans SC（已从安装包移除，仅留档）**
- 版权：Copyright 2021 Huawei Device Co., Ltd.
- 许可：HarmonyOS Sans Fonts License Agreement
- 许可全文：`lib/assets/fonts/LICENSE_HarmonyOS_Sans.txt`
- 状态：字重文件仍在仓库 `lib/assets/fonts/` 目录留档，但 **未** 在 `pubspec.yaml` 中打包进应用
- 约束（若重新启用需遵守）：不得修改字体文件（不可裁剪子集）、不得单独再分发字体、须在软件内显著声明

## 3. 开源依赖

主要依赖及其许可：

| 依赖 | 用途 | 许可 |
|---|---|---|
| just_audio / just_audio_windows | 原生音频播放 | MIT |
| audio_service / audio_session | 后台播放与音频焦点 | MIT |
| media_kit / just_audio_media_kit | libmpv 兜底播放 | MIT |
| dio / http | 网络请求 | MIT / BSD-3 |
| flutter_lyric | 歌词渲染 | MIT |
| audio_metadata_reader | 音频标签读取 | MIT |
| shared_preferences / path_provider / permission_handler | 平台能力 | BSD-3 / MIT |
| lpinyin | 拼音排序 | MIT |
| **flutter_secure_storage** 9.2.4 | 同步密码写入系统安全存储（Windows 凭据管理器 / macOS Keychain / Linux libsecret） | BSD-3-Clause，版权归 German Saprykin（上游：https://github.com/mogol/flutter_secure_storage） |
| **file_picker** 11.0.3 | 选择本地文件/目录（导入音源、选下载目录） | MIT，版权归 Miguel Ruivo（上游：https://github.com/miguelpruivo/flutter_file_picker） |

完整清单见 `pubspec.lock`。

## 4. 本项目修改过的第三方代码（须单独声明）

**flutter_secure_storage_windows（补丁版，基于上游 3.1.2）**

- **来源**：pub.dev 上的 `flutter_secure_storage_windows` 3.1.2，上游仓库 https://github.com/mogol/flutter_secure_storage
- **原许可**：BSD 3-Clause License，Copyright 2017 German Saprykin
- **落位**：本仓库 `packages/flutter_secure_storage_windows/`，由根 `pubspec.yaml` 的 `dependency_overrides` 指向（不使用 pub 上的同名包）
- **改了什么**（只改依赖兼容，不改业务逻辑）：
  1. `windows/flutter_secure_storage_windows_plugin.cpp`：移除 `#include <atlstr.h>`（上游用 ATL 的 `CA2W`/`CW2A` 做宽窄字符串转换），改为 Win32 API `MultiByteToWideChar` / `WideCharToMultiByte` 自写 `Utf8ToWide` / `WideToUtf8`；
  2. 同文件里 `CREDENTIALW.TargetName` 赋值处补 `const_cast<LPWSTR>`（去掉 ATL 宏后类型不再自动放宽，需显式转换）；
  3. 其余文件（`lib/`、`windows/CMakeLists.txt`、`windows/include/`）与上游 3.1.2 一致。
- **改动原因**：构建机未安装 Visual Studio ATL 组件（无 `atlstr.h`），上游实现无法编译；本改动只替换字符串转换实现，不触碰凭据读写逻辑与存储格式。
- **许可全文位置**：`packages/flutter_secure_storage_windows/LICENSE`（BSD-3 原文，随仓库分发）
- **改动说明与可删除条件**：`packages/flutter_secure_storage_windows/PATCH-NOTES.md`
- **再分发义务**：本补丁版仍按 BSD-3-Clause 分发，保留原版权声明；如后续构建环境具备 ATL 或上游改用非 ATL 实现，应删除本目录并回退到 pub 上的正式包。

