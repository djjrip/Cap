# CK scratch (never ships): typing in another app while the Notes window comes up on its own ("about
# to stop": inactivity 1 minute, nobody speaks), base vs head. The typing app is a WinForms text box
# that logs when it is activated or deactivated and how much text it got. 1000 characters are sent
# with SendKeys from 45 s after the recording starts; the foreground window is sampled every 250 ms.
param([string]$Work)
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $Work | Out-Null
"os: $((Get-CimInstance Win32_OperatingSystem).Caption) $((Get-CimInstance Win32_OperatingSystem).Version)" | Tee-Object -Append "$Work\summary.txt"
$py = (Get-Command python).Source
$Root = (Resolve-Path "$PSScriptRoot\..").Path
Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text;
public static class CkFg {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  public static string Title() { var b = new StringBuilder(256); GetWindowText(GetForegroundWindow(), b, 256); return b.ToString(); }
}
"@
$appScript = "$Work\typingapp.ps1"
@'
param($log)
Add-Type -AssemblyName System.Windows.Forms
$f = New-Object System.Windows.Forms.Form; $f.Text = 'TypingApp'; $f.Width = 700; $f.Height = 300; $f.StartPosition = 'Manual'; $f.Left = 60; $f.Top = 60
$t = New-Object System.Windows.Forms.TextBox; $t.Multiline = $true; $t.Dock = 'Fill'; $f.Controls.Add($t)
$f.Add_Activated({ "$([DateTimeOffset]::Now.ToUnixTimeMilliseconds()) activated" | Add-Content $log })
$f.Add_Deactivate({ "$([DateTimeOffset]::Now.ToUnixTimeMilliseconds()) deactivated" | Add-Content $log })
$f.Add_FormClosing({ "$([DateTimeOffset]::Now.ToUnixTimeMilliseconds()) text $($t.Text.Length)" | Add-Content $log })
[System.Windows.Forms.Application]::Run($f)
'@ | Set-Content -Encoding utf8 $appScript
foreach ($b in 'base', 'head') {
  $bin = if ($b -eq 'head') { $env:BS_BIN_HEAD } else { $env:BS_BIN_BASE }
  $R = "$Work\focus-$b"
  New-Item -ItemType Directory -Force "$R\data\meetings", "$R\logs" | Out-Null
  '{"enabled": true, "setupCompleted": true, "recording": {"inactivityMinutes": 1}, "transcription": {"engine": "cloud", "live": true}}' | Set-Content -Encoding ascii "$R\data\meetings\settings.json"
  "{`"general_settings`":{`"hasCompletedOnboarding`":true,`"hasCompletedStartup`":true,`"enableNotifications`":false,`"enableTelemetry`":false,`"recordingCountdown`":0,`"serverUrl`":`"http://127.0.0.1:8899`"},`"auth`":{`"secret`":{`"api_key`":`"ci-test-key`"},`"user_id`":`"citestuser0001`",`"plan`":{`"upgraded`":true,`"manual`":false,`"last_checked`":$([DateTimeOffset]::Now.ToUnixTimeSeconds())},`"organizations`":[]}}" | Set-Content -Encoding ascii "$R\data\store"
  $stub = Start-Process -PassThru -WindowStyle Hidden $py -ArgumentList "`"$Root\scripts\ci\meetings\stub_server.py`" 8899 `"$R\stub.jsonl`""
  $typing = Start-Process -PassThru powershell -ArgumentList '-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $appScript, "$R\typing.txt"
  Start-Sleep -Seconds 3
  $env:CAP_GPUI_APP_DATA_DIR = "$R\data"; $env:CAP_GPUI_LOG_DIR = "$R\logs"; $env:CAP_GPUI_NO_TRAY = '1'
  $env:RUST_LOG = 'warn,cap_gpui=info'
  $env:CAP_GPUI_AUTO_MEETING = '130'; $env:CAP_GPUI_AUTO_MEETING_LINGER = '3'; $env:CAP_GPUI_AUTO_MEETING_OUT = "$R\summary.json"
  $p = Start-Process -PassThru -FilePath $bin -RedirectStandardOutput "$R\app.out" -RedirectStandardError "$R\app.err"
  $log = "$R\logs\cap-gpui.log*"
  for ($i = 0; $i -lt 900; $i++) { if (Select-String -Quiet -Path $log -Pattern 'CAP_GPUI_AUTO_MEETING: recording' -ErrorAction SilentlyContinue) { break }; Start-Sleep -Milliseconds 100 }
  $t0 = [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
  Start-Sleep -Seconds 3
  $typing.Refresh()
  [void][CkFg]::SetForegroundWindow($typing.MainWindowHandle)
  Start-Sleep -Seconds 1
  "[$b] foreground before typing: $([CkFg]::Title())" | Tee-Object -Append "$Work\summary.txt"
  $wait = 45000 - ([DateTimeOffset]::Now.ToUnixTimeMilliseconds() - $t0); if ($wait -gt 0) { Start-Sleep -Milliseconds $wait }
  $samples = @()
  for ($k = 0; $k -lt 1000; $k++) {
    [System.Windows.Forms.SendKeys]::SendWait([string]($k % 10))
    Start-Sleep -Milliseconds 40
    if ($k % 5 -eq 0) { $samples += "$([DateTimeOffset]::Now.ToUnixTimeMilliseconds() - $t0) $([CkFg]::Title())" }
  }
  Start-Sleep -Seconds 2
  $samples | Set-Content "$R\foreground.txt"
  [void]$typing.CloseMainWindow(); Start-Sleep -Seconds 2
  $got = (Select-String -Path "$R\typing.txt" -Pattern '^\d+ text (\d+)$' | Select-Object -Last 1).Matches.Groups[1].Value
  $deact = (Select-String -Path "$R\typing.txt" -Pattern 'deactivated' | Measure-Object).Count
  $firstNotes = ($samples | Where-Object { $_ -match 'Notes' } | Select-Object -First 1)
  $titles = ($samples | ForEach-Object { ($_ -split ' ', 2)[1] } | Group-Object | ForEach-Object { "$($_.Count)x $($_.Name)" }) -join '; '
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Stop-Process -Id $stub.Id -Force -ErrorAction SilentlyContinue
  Stop-Process -Id $typing.Id -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 2
  Get-Content "$R\logs\cap-gpui.log*" -ErrorAction SilentlyContinue | Set-Content "$R\app.log"
  $att = (Select-String -Path "$R\app.log" -Pattern 'meeting wants attention' | Select-Object -First 1).Line
  "[$b] keys reaching the typing app: $got of 1000; typing app deactivated $deact times; Notes in the foreground first at: $(if ($firstNotes) { ($firstNotes -split ' ')[0] + ' ms' } else { 'never' }); attention: $(if ($att) { $att.Substring(0, [Math]::Min(120, $att.Length)) } else { 'none' })" | Tee-Object -Append "$Work\summary.txt"
  "[$b] foreground while typing: $titles" | Tee-Object -Append "$Work\summary.txt"
  "[$b] panics: $((Select-String -Path "$R\app.log", "$R\app.err" -Pattern 'panicked' -ErrorAction SilentlyContinue | Measure-Object).Count)" | Tee-Object -Append "$Work\summary.txt"
}
Get-Content "$Work\summary.txt"
exit 0
