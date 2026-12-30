# 迁移到新盘后，Flutter 生成插件软链接会误报 "Cannot create link (errno 2)"（链接其实已创建），
# 且每次运行只推进一个插件、报错插件名随轮次变化。手工再建符号链接会报 "path already exists"。
# 绕法：按 .flutter-plugins-dependencies 为每个平台预建 junction（mklink /J，不需要管理员权限），
# flutter 工具的 existsSync 检查会接受 junction，不再重复创建。
# 用法：pwsh -File tool\fix_plugin_links.ps1
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
$dep = Join-Path $root '.flutter-plugins-dependencies'

$map = @{
  windows = 'windows/flutter/ephemeral/.plugin_symlinks'
  linux   = 'linux/flutter/ephemeral/.plugin_symlinks'
  macos   = 'macos/Flutter/ephemeral/.symlinks/plugins'
  ios     = 'ios/Flutter/ephemeral/.symlinks/plugins'
}

$json = Get-Content $dep -Raw | ConvertFrom-Json
foreach ($pf in $map.Keys) {
  $plugins = $json.plugins.$pf
  if (-not $plugins) { continue }
  $dir = Join-Path $root ($map[$pf] -replace '/', '\')
  $null = New-Item -ItemType Directory -Path $dir -Force
  foreach ($p in $plugins) {
    $target = ($p.path -replace '\\\\', '\').TrimEnd('\')
    if (-not (Test-Path -LiteralPath $target)) { "[$pf] 跳过 $($p.name)（目标不存在：$target）"; continue }
    $link = Join-Path $dir $p.name
    $item = Get-Item $link -Force -ErrorAction SilentlyContinue
    if ($item) { continue }
    cmd /c mklink /J "`"$link`"" "`"$target`"" | Out-Null
    if (Test-Path -LiteralPath $link) { "[$pf] ok  $($p.name)" } else { "[$pf] 失败 $($p.name)" }
  }
}
