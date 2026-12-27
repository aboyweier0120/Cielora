# 迁移到新盘后，Flutter 生成插件软链接会误报 "Cannot create link (errno 2)"（链接其实已创建）。
# 本脚本按 .flutter-plugins-dependencies 预先建好各平台软链接，之后 flutter build 就能直接跳过。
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
    $link = Join-Path $dir $p.name
    $item = Get-Item $link -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType) { continue }
    if ($item) { Remove-Item $link -Recurse -Force -ErrorAction SilentlyContinue }
    try { New-Item -ItemType SymbolicLink -Path $link -Target $target -ErrorAction Stop | Out-Null } catch { }
    if (Test-Path $link) { "[$pf] ok  $($p.name)" } else { "[$pf] 失败 $($p.name)" }
  }
}
