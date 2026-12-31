param(
  [string]$Out = 'shots\shot.png',
  [int]$ClickX = -1,
  [int]$ClickY = -1,
  [int]$Sleep = 0
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

$sig = @'
using System;
using System.Runtime.InteropServices;
public class Win32Shot {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint cButtons, IntPtr dwExtraInfo);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
'@
if (-not ('Win32Shot' -as [type])) { Add-Type -TypeDefinition $sig }

$proc = Get-Process cielora -ErrorAction Stop | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
$h = $proc.MainWindowHandle
[Win32Shot]::ShowWindow($h, 9) | Out-Null
[Win32Shot]::SetForegroundWindow($h) | Out-Null
Start-Sleep -Milliseconds 350

$rect = New-Object Win32Shot+RECT
[Win32Shot]::GetWindowRect($h, [ref]$rect) | Out-Null
$w = $rect.Right - $rect.Left
$hgt = $rect.Bottom - $rect.Top
Write-Output ("window: {0},{1} {2}x{3}" -f $rect.Left, $rect.Top, $w, $hgt)

if ($ClickX -ge 0 -and $ClickY -ge 0) {
  $px = $rect.Left + $ClickX
  $py = $rect.Top + $ClickY
  [Win32Shot]::SetCursorPos($px, $py) | Out-Null
  Start-Sleep -Milliseconds 180
  [Win32Shot]::mouse_event(0x0002, 0, 0, 0, [IntPtr]::Zero)
  Start-Sleep -Milliseconds 60
  [Win32Shot]::mouse_event(0x0004, 0, 0, 0, [IntPtr]::Zero)
  Write-Output ("click at {0},{1}" -f $px, $py)
  if ($Sleep -gt 0) { Start-Sleep -Seconds $Sleep } else { Start-Sleep -Milliseconds 700 }
}

$bmp = New-Object System.Drawing.Bitmap $w, $hgt
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($rect.Left, $rect.Top, 0, 0, (New-Object System.Drawing.Size $w, $hgt))
$full = Join-Path (Get-Location).Path $Out
$dir = Split-Path -Parent $full
if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
$bmp.Save($full, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Write-Output ("saved: {0}" -f $full)
