param(
  [string]$Out = 'shots\rclick.png',
  [int]$X = -1,
  [int]$Y = -1,
  [int]$Sleep = 1
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

$sig = @'
using System;
using System.Runtime.InteropServices;
public class Win32RC {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint cButtons, IntPtr dwExtraInfo);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
'@
if (-not ('Win32RC' -as [type])) { Add-Type -TypeDefinition $sig }

$proc = Get-Process cielora -ErrorAction Stop | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
$h = $proc.MainWindowHandle
[Win32RC]::ShowWindow($h, 9) | Out-Null
[Win32RC]::SetForegroundWindow($h) | Out-Null
Start-Sleep -Milliseconds 350

$rect = New-Object Win32RC+RECT
[Win32RC]::GetWindowRect($h, [ref]$rect) | Out-Null
$w = $rect.Right - $rect.Left
$hgt = $rect.Bottom - $rect.Top
Write-Output ("window: {0},{1} {2}x{3}" -f $rect.Left, $rect.Top, $w, $hgt)

if ($X -ge 0 -and $Y -ge 0) {
  $px = $rect.Left + $X
  $py = $rect.Top + $Y
  [Win32RC]::SetCursorPos($px, $py) | Out-Null
  Start-Sleep -Milliseconds 250
  [Win32RC]::mouse_event(0x0008, 0, 0, 0, [IntPtr]::Zero)  # right down
  Start-Sleep -Milliseconds 80
  [Win32RC]::mouse_event(0x0010, 0, 0, 0, [IntPtr]::Zero)  # right up
  Write-Output ("rclick at {0},{1}" -f $px, $py)
  if ($Sleep -gt 0) { Start-Sleep -Seconds $Sleep } else { Start-Sleep -Milliseconds 800 }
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
