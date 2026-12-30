# flutter_secure_storage_windows（仓库内补丁版）

来源：pub.dev 上的 `flutter_secure_storage_windows` **3.1.2**（BSD-3-Clause，见 `LICENSE`）。
引入方式：根 `pubspec.yaml` 的 `dependency_overrides` 指向本目录，供 `flutter_secure_storage 9.2.4` 使用。

## 为什么要在仓库里维护一份

本机 Visual Studio 没有安装 ATL 组件（`atlstr.h` 不存在），而官方 Windows 原生实现
（`windows/flutter_secure_storage_windows_plugin.cpp`）用了 ATL 的 `CA2W` / `CW2A`
转换宏，编译直接失败：

```
error C1083: 无法打开包括文件: "atlstr.h": No such file or directory
```

`flutter_secure_storage` 在 Windows 上没有"纯 Dart 兜底"路径，`flutter_secure_storage_windows`
里虽然也有 Dart FFI 实现，但 CMake 仍然会编译那份 C++ 源码，所以只能改源码。

## 本仓库改动（仅这一份 cpp，逻辑一行没改）

文件：`windows/flutter_secure_storage_windows_plugin.cpp`

1. 删掉 `#include <atlstr.h>`；
2. 新增两个等价工具函数（`tool/patch_secure_storage_windows.ps1` 生成）：
   - `Utf8ToWide(std::string)` → `MultiByteToWideChar(CP_UTF8, ...)`
   - `WideToUtf8(std::wstring)` → `WideCharToMultiByte(CP_UTF8, ...)`
3. `CA2W target_name(...)` / `CA2W CREDENTIAL_FILTER(...)` → `std::wstring` + `Utf8ToWide(...)`；
   `.m_psz` → `.c_str()`（写入 `CREDENTIALW.TargetName` 处按 Win32 签名需要 `const_cast<LPWSTR>`）；
4. `CW2A(pcred->TargetName)` → `WideToUtf8(pcred->TargetName)`。

加密与存储行为完全保留：AES-256-GCM 密文落 `%APPDATA%\<公司>\<产品>\*.secure`，
AES 密钥存 Windows 凭据管理器（`key_<prefix>`），旧版凭据管理器里的值仍可读（向后兼容分支未动）。

## 什么时候可以删掉这份补丁

- 本机（或 CI 镜像）装上了 VS 的 ATL 组件（`Microsoft.VisualStudio.Component.VC.ATL`），
  并且把 `flutter_secure_storage` 升到 `^11.2.0`（对应 windows 4.x，可与 `file_picker 12.x` 的
  `win32 ^6` 共存）；或
- 上游把这个 cpp 的 ATL 依赖去掉。

删的时候记得同时去掉根 `pubspec.yaml` 里的 `dependency_overrides`，
并把 `file_picker` 升回 `^12.3.0`（届时 `lib/services/platform_file_dialog.dart`、
`lib/ui/pages/local_songs_page.dart`、`lib/ui/pages/sources_page.dart` 里那几处
"file_picker 11.x 摊平 `?.files`" 的兼容写法也要一起回退，见对应代码注释）。
