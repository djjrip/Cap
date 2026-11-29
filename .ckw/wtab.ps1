# CK scratch (never ships): Tab in the Notes window reaches the Cap Pro row's "Sign in" button,
# base vs head, read through UI Automation's focused element. NVDA runs so GPUI builds its UIA tree.
# The Notes window opens through the debug hook CAP_GPUI_DOCS_OPEN; signed out with the default
# server, the sidebar shows the Cap Pro row with its "Sign in" button.
param([string]$Work)
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $Work | Out-Null
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class CkWin { [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); }
"@
"os: $((Get-CimInstance Win32_OperatingSystem).Caption) $((Get-CimInstance Win32_OperatingSystem).Version)" | Tee-Object -Append "$Work\summary.txt"
New-Item -ItemType Directory -Force "$Work\nvda" | Out-Null
"[general]`r`n`tshowWelcomeDialogAtStartup = False`r`n[speech]`r`n`tsynth = espeak`r`n" | Set-Content -Encoding ascii "$Work\nvda\nvda.ini"
Start-Process $env:CD_NVDA -ArgumentList '-c', "$Work\nvda"
Start-Sleep -Seconds 12
foreach ($b in 'base', 'head') {
  $bin = if ($b -eq 'head') { $env:BS_BIN_HEAD } else { $env:BS_BIN_BASE }
  $R = "$Work\tab-$b"
  New-Item -ItemType Directory -Force "$R\data\meetings", "$R\logs" | Out-Null
  '{"enabled": true, "setupCompleted": true}' | Set-Content -Encoding ascii "$R\data\meetings\settings.json"
  '{"general_settings":{"hasCompletedOnboarding":true,"hasCompletedStartup":true,"enableNotifications":false,"enableTelemetry":false,"recordingCountdown":0}}' | Set-Content -Encoding ascii "$R\data\store"
  $env:CAP_GPUI_APP_DATA_DIR = "$R\data"; $env:CAP_GPUI_LOG_DIR = "$R\logs"; $env:CAP_GPUI_NO_TRAY = '1'
  $env:RUST_LOG = 'warn,cap_gpui=info'; $env:CAP_GPUI_DOCS_OPEN = '1'
  $p = Start-Process -PassThru -FilePath $bin -RedirectStandardOutput "$R\app.out" -RedirectStandardError "$R\app.err"
  $ready = $false
  for ($i = 0; $i -lt 240; $i++) { if (Select-String -Quiet -Path "$R\app.out" -Pattern 'DOCS READY' -ErrorAction SilentlyContinue) { $ready = $true; break }; Start-Sleep -Milliseconds 500 }
  Start-Sleep -Seconds 3
  $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $p.Id)
  $wins = [System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)
  $notes = $wins | Where-Object { $_.Current.Name -like '*Notes*' } | Select-Object -First 1
  "[$b] docs ready: $ready, windows: $(($wins | ForEach-Object { $_.Current.Name }) -join ' | '), notes: $($notes.Current.Name)" | Tee-Object -Append "$Work\summary.txt"
  if ($notes) { [void][CkWin]::SetForegroundWindow([IntPtr]$notes.Current.NativeWindowHandle); Start-Sleep -Seconds 1 }
  $reached = 0; $last = ''
  for ($i = 1; $i -le 30; $i++) {
    [System.Windows.Forms.SendKeys]::SendWait('{TAB}')
    Start-Sleep -Milliseconds 600
    try {
      $f = [System.Windows.Automation.AutomationElement]::FocusedElement
      $last = "$($f.Current.ControlType.ProgrammaticName) | $($f.Current.Name) | pid $($f.Current.ProcessId)"
    } catch { $last = "focus: $_" }
    "$i $last" | Add-Content "$R\focus.txt"
    if ($last -match '\| Sign in \| pid (\d+)$' -and [int]$Matches[1] -eq $p.Id) { $reached = $i; break }
  }
  if ($reached) { "[$b] Tab reaches the Cap Pro row's Sign in: YES at press $reached ($last)" | Tee-Object -Append "$Work\summary.txt" }
  else { "[$b] Tab reaches the Cap Pro row's Sign in: NO in 30 presses (last focused: $last)" | Tee-Object -Append "$Work\summary.txt" }
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 2
  Get-Content "$R\logs\cap-gpui.log*" -ErrorAction SilentlyContinue | Set-Content "$R\app.log"
  "[$b] panics: $((Select-String -Path "$R\app.log", "$R\app.err" -Pattern 'panicked' -ErrorAction SilentlyContinue | Measure-Object).Count)" | Tee-Object -Append "$Work\summary.txt"
}
Start-Process -Wait $env:CD_NVDA -ArgumentList '-q' -ErrorAction SilentlyContinue
Get-Content "$Work\summary.txt"
exit 0
