param(
  [string]$Out = 'shots\hover.png',
  [int]$X = 10,
  [int]$Y = 10,
  [int]$Wait = 1500
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

$sig = @'
using System;
using System.Runtime.InteropServices;
public class Win32Hover {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
'@
if (-not ('Win32Hover' -as [type])) { Add-Type -TypeDefinition $sig }

$proc = Get-Process cielora -ErrorAction Stop | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
$h = $proc.MainWindowHandle
[Win32Hover]::ShowWindow($h, 9) | Out-Null
[Win32Hover]::SetForegroundWindow($h) | Out-Null
Start-Sleep -Milliseconds 300

$rect = New-Object Win32Hover+RECT
[Win32Hover]::GetWindowRect($h, [ref]$rect) | Out-Null
$w = $rect.Right - $rect.Left
$hgt = $rect.Bottom - $rect.Top
Write-Output ("window: {0},{1} {2}x{3}" -f $rect.Left, $rect.Top, $w, $hgt)

[Win32Hover]::SetCursorPos(($rect.Left + $X), ($rect.Top + $Y)) | Out-Null
Start-Sleep -Milliseconds $Wait

$bmp = New-Object System.Drawing.Bitmap $w, $hgt
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($rect.Left, $rect.Top, 0, 0, (New-Object System.Drawing.Size $w, $hgt))
$full = Join-Path (Get-Location).Path $Out
$dir = Split-Path -Parent $full
if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
$bmp.Save($full, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Write-Output ("saved: {0}" -f $full)
