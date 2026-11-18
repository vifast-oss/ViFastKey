# Kiểm tra ViFastKey trên desktop Windows thật (session của user đã đăng nhập VÀ
# đã mở khoá màn hình). Chạy trực tiếp trên máy:
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File session-test.ps1
#   powershell ... -File session-test.ps1 -Exe "D:\ViFastKey\ViFastKey.exe"
#
# Script: bật app ẩn vào tray → gõ thử vào Notepad (`Tieengs Vieejt`) → đọc lại
# clipboard để so `Tiếng Việt` → Alt+, đổi sang English (chụp trạng thái OSD) →
# gõ lại (phải ra raw) → đổi về Việt → dọn dẹp (đóng app, bỏ autostart).
#
# Lưu ý: phải chạy trong session có desktop hiển thị; chạy qua SSH/session 0 hoặc
# khi màn hình đang khoá thì SendKeys bị "Access is denied".
param([string]$Exe = (Join-Path $PSScriptRoot 'ViFastKey.exe'))

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class VfkWin {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
  public static bool OsdVisible() {
    bool found = false;
    EnumWindows((h, l) => {
      var c = new StringBuilder(256); GetClassNameW(h, c, 256);
      if (c.ToString() == "ViFastKeyOsd") { found = true; return false; }
      return true;
    }, IntPtr.Zero);
    return found;
  }
}
"@

$fail = 0
function Check($name, $got, $want) {
  if ("$got" -eq "$want") { "PASS  $name = $got" } else { $fail++; "FAIL  ${name}: got '$got' want '$want'" }
}
function HookMode {
  $p = Join-Path $env:APPDATA 'ViFastKey\hook-state.json'
  if (-not (Test-Path $p)) { return '<none>' }
  (Get-Content $p -Raw | ConvertFrom-Json).mode
}
function TypeAndRead($text) {
  # Gõ bằng SendKeys (phím thật), rồi Ctrl+A/Ctrl+C và đọc clipboard.
  [System.Windows.Forms.SendKeys]::SendWait($text)
  Start-Sleep -Milliseconds 700
  [System.Windows.Forms.SendKeys]::SendWait('^a')
  [System.Windows.Forms.SendKeys]::SendWait('^c')
  Start-Sleep -Milliseconds 300
  (Get-Clipboard -Raw).TrimEnd("`r", "`n")
}

if (-not (Test-Path $Exe)) { throw "Không thấy $Exe" }
$p = Start-Process -FilePath $Exe -ArgumentList '--hidden' -PassThru
try {
  Start-Sleep -Seconds 6
  $procName = [System.IO.Path]::GetFileNameWithoutExtension($Exe)
  Check 'app chạy' ((Get-Process -Name $procName -ErrorAction SilentlyContinue | Measure-Object).Count -ge 1) $true
  Check 'mode ban đầu' (HookMode) 'vietnamese'

  Start-Process notepad | Out-Null
  Start-Sleep -Seconds 3
  [Microsoft.VisualBasic.Interaction]::AppActivate((Get-Process notepad | Select-Object -First 1).Id) | Out-Null
  Start-Sleep -Milliseconds 800

  Check 'gõ tiếng Việt' (TypeAndRead 'Tieengs Vieejt') 'Tiếng Việt'

  [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
  Start-Sleep -Milliseconds 300
  [System.Windows.Forms.SendKeys]::SendWait('%,')   # Alt+,
  Start-Sleep -Milliseconds 350
  Check 'OSD hiện khi đổi' ([VfkWin]::OsdVisible()) $true
  Start-Sleep -Milliseconds 800
  Check 'mode sau Alt+,' (HookMode) 'english'
  Check 'English giữ nguyên phím' (TypeAndRead 'Tieengs') 'Tieengs'

  [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
  Start-Sleep -Milliseconds 300
  [System.Windows.Forms.SendKeys]::SendWait('%,')
  Start-Sleep -Milliseconds 900
  Check 'mode trả về Việt' (HookMode) 'vietnamese'
  Check 'gõ lại tiếng Việt' (TypeAndRead 'Tieengs Vieejt') 'Tiếng Việt'
} catch {
  $fail++
  "FAIL  ngoại lệ: $_"
} finally {
  Get-Process notepad -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 300
  Get-Process -Name $procName -ErrorAction SilentlyContinue |
    Stop-Process -Force -ErrorAction SilentlyContinue
  Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'ViFastKey' -ErrorAction SilentlyContinue
}

if ($fail -eq 0) { 'PASS  tất cả kiểm tra'; exit 0 } else { "$fail FAIL"; exit 1 }
