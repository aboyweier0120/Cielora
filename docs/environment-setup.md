# 开发环境与四端验收手册

对应计划 M0 / M1 的验收。命令按行给出，可直接复制执行。

## 0. 当前机器状态（2026-12-25 实测）



| 项             | 状态                                                       |
| ------------- | -------------------------------------------------------- |
| Flutter       | ✅ 3.50.4 / Dart 3.14.4，装在 `C:\Users\d.weier\dev\flutter` |
| 静态分析          | ✅ `flutter analyze` 0 error                              |
| Web 构建        | ✅ 通过（用于验证全量 Dart 可编译）                                    |
| Android SDK   | ⚠️ SDK 36 已装，但 **cmdline-tools 缺失**、**licenses 未接受**     |
| Visual Studio | ❌ **未安装**，Windows 端无法编译 exe                              |
| macOS / Xcode | ❌ 本机没有，iOS /macOS 构建必须在 Mac 上做                           |
| 网络            | ⚠️ `maven.google.com` 超时，Android 构建需给 Gradle 配代理         |

> Flutter 只在本次会话的 PATH 里生效。要在新开的终端里直接用 
>
> `flutter`
>
> ，需要把
> `C:\Users\d.weier\dev\flutter\bin`
>
>  加进系统环境变量 PATH（用户级即可，不需要管理员）。



***

## 1. 先跑起来（任意平台通用的验证）



```
cd C:\Users\d.weier\Doubao\chats\2026-12-25\new-chat-2\sonora
$env:Path = 'C:\Users\d.weier\dev\flutter\bin;' + $env:Path
flutter pub get
flutter analyze
```

预期：`No issues found!` 或仅有 info 级提示。



***

## 2. Windows 桌面端

### 2.1 装 C++ 编译工具链

> **先说明一个常见误区**
>
> ：VS Code 不能用来编译 Windows 桌面端。
> Flutter 的 Windows 端是 C++/CMake 工程，构建时要调 MSVC 编译器、Windows SDK 和 CMake。
> VS Code 只是
>
> **编辑器**
>
> ，不含这套编译链路，
>
> `flutter doctor`
>
>  检查的是 Visual Studio 的 C++ 工作负载。
> 正确组合是：
>
> **VS Code 写代码 + Build Tools 提供编译链**
>
> （二者共存，互不冲突）。

#### 方案 A（推荐，默认约 6.8 GB，精简后约 4.5 GB）：只装生成工具

1. 打开 [https://visualstudio.microsoft.com/zh-hans/downloads/](https://visualstudio.microsoft.com/zh-hans/downloads/)，展开「02 用于 Visual Studio 的工具」

2. 找到 **“Visual Studio 2026 生成工具”**，点右侧「下载」（不要选上面的「远程工具」；页面上的 LTSC 卡片里也有 Build Tools 链接，同样可用）

3. 安装器里勾选工作负载：**使用 C++ 的桌面开发**（Desktop development with C++）

4. 右侧 “安装详细信息” 确认包含（默认即有，**这两项是硬要求**）：

* 适用于 x64/x86 的 MSVC 生成工具（最新版）

* 用于 Windows 的 C++ CMake 工具

另外还需要 **Windows 11 SDK**（默认勾选其一即可）

5. 可选精简（纯省空间，不勾也不影响 Flutter）：取消 **测试工具核心功能 - 生成工具**、**MSVC AddressSanitizer**、**vcpkg 包管理器**，能省 1.5–2 GB

6. 装完**重开终端**验证（见下文）

> 版本兼容性：本项目使用的 Flutter 3.50.4 已支持 VS 2026（CMake 生成器 `Visual Studio 18 2026`），同时保留 VS 2022（`17 2022`）与 VS 2019（`16 2019`）支持。Flutter 实际只检测两个组件：`VC.Tools.x86.x64` 与 `VC.CMake.Project`。

#### 方案 B（约 7 GB）：装完整 IDE



1. 下载：[https://visualstudio.microsoft.com/zh-hans/downloads/](https://visualstudio.microsoft.com/zh-hans/downloads/)

2. 安装时勾选工作负载：**使用 C++ 的桌面开发**（Desktop development with C++）

3. 组件要求与方案 A 相同

#### 验证工具链



```
flutter doctor
```

预期 `[√] Visual Studio - develop Windows apps`。

也可以单独核对安装器登记信息：



```
& 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe' -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -format value -property displayName
```

有输出即表示 C++ 工具链就位。

### 2.2 编译运行



```
cd C:\Users\d.weier\Doubao\chats\2026-12-25\new-chat-2\sonora
flutter run -d windows
```

出包：



```
flutter build windows --release
```

产物：`build\windows\x64\runner\Release\sonora.exe`（同目录的 DLL 与 `data\` 必须一起分发）

> **已知现象**
>
> ：
>
> `flutter pub get`
>
>  可能报
> `Flutter failed to create a link at ...\.plugin_symlinks\connectivity_plus`
>
> 。
> 实测该符号链接
>
> **实际已创建成功**
>
> （
>
> `Test-Path`
>
>  可解析），属本机 API 异常，不影响运行。
> 若 Windows 构建时提示找不到插件，见第 5 节处理。



### 2.3 实测结果（2026-12-26，已通过）

| 项目 | 结果 |
| --- | --- |
| 工具链 | Visual Studio 生成工具 2026 18.13.2 + CMake 4.3.1-msvc1 |
| 首次全量构建 | 128.6 秒 |
| 增量构建 | 17.7 秒 |
| 产物 | `sonora.exe` 0.29 MB + `app.so` 13 MB + 6 个插件 DLL |
| 启动 | 进程稳定，内存约 110 MB，窗口标题「Sonora」 |

构建耗时说明：`permission_handler_windows` 在 CMake 阶段会用 FetchContent 下载 `nuget.exe`，首次构建会出现
`Nuget.exe not found, trying to download or use cached version.`，属正常，等待即可（会缓存到 `build\windows\x64\_deps`）。

***

## 3. Android 端

### 3.1 补 cmdline-tools



1. 下载：[https://developer.android.com/studio#command-line-tools-only](https://developer.android.com/studio#command-line-tools-only)

   选 **Windows** 版 zip（`commandlinetools-win-*.zip`）

2. 解压到：



```
C:\Users\d.weier\AppData\Local\Android\Sdk\cmdline-tools\latest
```

（注意是 `cmdline-tools\latest\bin\sdkmanager.bat` 这个层级）



1. 设置环境变量（当前会话）：



```
$env:ANDROID_HOME = 'C:\Users\d.weier\AppData\Local\Android\Sdk'
$env:Path = "$env:ANDROID_HOME\cmdline-tools\latest\bin;$env:Path"
```

### 3.2 接受许可



```
flutter doctor --android-licenses
```

一路输入 `y`。

### 3.3 给 Gradle 配代理（关键）

`maven.google.com` 直连超时，必须让 Gradle 走本地代理。编辑用户级配置：



```
notepad $env:USERPROFILE\.gradle\gradle.properties
```

文件不存在就新建，写入：



```
systemProp.http.proxyHost=127.0.0.1
systemProp.http.proxyPort=7890
systemProp.https.proxyHost=127.0.0.1
systemProp.https.proxyPort=7890
```

### 3.4 编译运行

先连上手机（开 USB 调试）或启动模拟器：



```
flutter devices
flutter run -d <设备ID>
```

出包：



```
flutter build apk --release
```

产物：`build\app\outputs\flutter-apk\app-release.apk`

> 首次 Gradle 构建会下载依赖，10–20 分钟属正常。



***

## 4. iOS / macOS

必须在 macOS 主机上做，本机无法完成。



```
# macOS
flutter build macos --release

# iOS（免签名产物，用于本地安装验证）
flutter build ios --release --no-codesign
```

iOS 真机自用装法（个人使用，不走 App Store）：



| 方式                    | 成本       | 说明        |
| --------------------- | -------- | --------- |
| Xcode 免费签名            | 0        | 7 天到期需重签  |
| AltStore / Sideloadly | 0        | 需电脑定期续签   |
| 开发者账号 + TestFlight    | \$99 / 年 | 稳定长期，可给朋友 |



***

## 5. 已知问题与处理

### 5.1 插件符号链接报错

现象：`flutter pub get` 或 `flutter build` 报 `Cannot create link ... errno = 2`（系统找不到指定的文件）。

判定：**链接其实已创建成功**，但 Dart 收到假错误后会把整个构建中止（实测 2026-12-26 卡住 Windows 构建）。
本机系统层面 `CreateSymbolicLink` 的错误回报异常，PowerShell 的 `New-Item -ItemType SymbolicLink` 同样会"报错但建成"。

规避办法：**构建前把所有插件链接预先建好**。Flutter 检查到链接已存在且目标正确就会跳过创建，不再触发异常。

一键预建（按 `.flutter-plugins-dependencies` 里列出的平台批量处理）：



```
$dst = 'C:\Users\d.weier\Doubao\chats\2026-12-25\new-chat-2\sonora'
$target = "$env:LOCALAPPDATA\Pub\Cache\hosted\pub.dev\connectivity_plus-7.3.1"
$link = "$dst\windows\flutter\ephemeral\.plugin_symlinks\connectivity_plus"
if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link -Force }
New-Item -ItemType SymbolicLink -Path $link -Target $target
```

（这条命令可能仍提示 "系统找不到指定的文件"，但链接会建成，用 `Test-Path "$link\pubspec.yaml"` 验证。）



### 5.2 CMake 可执行文件全零损坏（2026-12-26 实测）

现象：`flutter build windows` 报

```
ProcessException: 文件或目录损坏且无法读取。
  Command: "...\CMake\CMake\bin\cmake.exe" -S ... -G "Visual Studio 18 2026" ...
```

判定方法：读文件头，正常应为 `MZ`，全零即损坏。

```
$cmake = 'C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
$fs = [System.IO.File]::OpenRead($cmake); $b = New-Object byte[] 2; $null = $fs.Read($b,0,2); $fs.Close()
[System.Text.Encoding]::ASCII.GetString($b)   # 正常输出 MZ
```

本次实测：`cl.exe` / `link.exe` / `MSBuild.exe` 均正常，**只有 CMake 组件损坏**。扫描 BuildTools 目录 4653 个 exe/dll，发现 937 个文件为零填充，集中在 CMake、Ninja、llvm-symbolizer、代码覆盖率、测试平台扩展、Copilot 测试扩展。

修复（需管理员，走 Visual Studio Installer）：

1. 开始菜单搜索「Visual Studio Installer」并打开
2. 找到 **Visual Studio Build Tools 2026** → 点 **修改**
3. 「单个组件」页搜索 `CMake`，取消勾选 **适用于 Windows 的 C++ CMake 工具** → 点右下角 **修改**（先卸载）
4. 再次点 **修改** → 重新勾选同一项 → **修改**（重新下载安装）
5. 想一次修掉全部 937 个文件：右上角 **更多** → **修复**

验证：

```
& $cmake --version
```

能打印版本号即修复成功。

> 注意：该目录位于 `Program Files (x86)`，非管理员不可写，无法手工替换 `cmake.exe`。

***

## 6. M0 / M1 验收清单



| 项    | 判据                                     | 状态                      |
| ---- | -------------------------------------- | ----------------------- |
| 工程改名 | 包名 `io.github.xweier.sonora`，应用名 "Sonora" | ✅                       |
| 依赖解析 | `flutter pub get` 完成                   | ✅                       |
| 静态分析 | `flutter analyze` 0 error              | ✅                       |
| 全量编译 | `flutter build web --release` 通过       | ✅                       |
| 播放器  | 能播放本地文件                                | 待 Windows/Android 构建后验证 |
| 后台播放 | 切后台不断、锁屏可控                             | 待真机验证                   |
| 插件层  | 导入示例插件能搜索                              | 待 UI 接入后验证              |