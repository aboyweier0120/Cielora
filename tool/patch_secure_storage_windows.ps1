# 一次性补丁脚本：把 flutter_secure_storage_windows 3.1.2 的 Windows 原生实现从 ATL 解耦。
# 背景：本机 Visual Studio 未安装 ATL 组件（缺 atlstr.h），而该插件 cpp 依赖 CA2W / CW2A。
# 处理：用 Win32 MultiByteToWideChar / WideCharToMultiByte 实现等价转换，其余逻辑一行不动。
# 用法：pwsh -File tool/patch_secure_storage_windows.ps1
$ErrorActionPreference = 'Stop'
$cpp = 'D:\dev\Cielora\packages\flutter_secure_storage_windows\windows\flutter_secure_storage_windows_plugin.cpp'
$text = Get-Content -LiteralPath $cpp -Raw

$helpers = @'
// [Cielora 补丁] 本机 Visual Studio 未装 ATL（缺 atlstr.h），用 Win32 API 替代 CA2W / CW2A。
static std::wstring Utf8ToWide(const std::string& utf8)
{
  if (utf8.empty()) return std::wstring();
  int len = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()), NULL, 0);
  std::wstring out(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()), &out[0], len);
  return out;
}

static std::string WideToUtf8(const std::wstring& wide)
{
  if (wide.empty()) return std::string();
  int len = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), NULL, 0, NULL, NULL);
  std::string out(static_cast<size_t>(len), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), &out[0], len, NULL, NULL);
  return out;
}

#pragma comment(lib, "version.lib")
#pragma comment(lib, "bcrypt.lib")
'@

$pairs = @(
  @("#include <atlstr.h>", ""),
  @("#pragma comment(lib, `"version.lib`")", $helpers),
  @("const CA2W CREDENTIAL_FILTER((ELEMENT_PREFERENCES_KEY_PREFIX + '*').c_str());", "const std::wstring CREDENTIAL_FILTER = Utf8ToWide(ELEMENT_PREFERENCES_KEY_PREFIX + `"*`");"),
  @("CA2W target_name((`"key_`" + ELEMENT_PREFERENCES_KEY_PREFIX).c_str());", "std::wstring target_name = Utf8ToWide(`"key_`" + ELEMENT_PREFERENCES_KEY_PREFIX);"),
  @("CA2W target_name(key.c_str());", "std::wstring target_name = Utf8ToWide(key);"),
  @("std::string target_name = CW2A(pcred->TargetName);", "std::string target_name = WideToUtf8(pcred->TargetName);"),
  @("target_name.m_psz", "target_name.c_str()"),
  @("CREDENTIAL_FILTER.m_psz", "CREDENTIAL_FILTER.c_str()")
)

foreach ($p in $pairs) {
  $old = $p[0]
  $new = $p[1]
  $count = ([regex]::Matches($text, [regex]::Escape($old))).Count
  if ($count -eq 0) { "跳过（未出现）：$old" ; continue }
  $text = $text.Replace($old, $new)
  "替换 $count 处：$old"
}

Set-Content -LiteralPath $cpp -Value $text -NoNewline
"--- 残留检查（应为空）---"
Select-String -LiteralPath $cpp -Pattern 'CA2W|CW2A|atlstr|\.m_psz' | ForEach-Object { $_.LineNumber.ToString() + ': ' + $_.Line.Trim() }
