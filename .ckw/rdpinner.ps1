# CK scratch (never ships): one Cap Notes meeting run INSIDE a remote desktop session (started by
# rdp.ps1 through a schtasks /it task as the RDP user). Records whether this is a remote session
# (SM_REMOTESESSION) and the audio endpoints it sees, then NVDA, Cap's automatic meeting and the
# stand-in browser call, as wspeech.ps1's Meeting does on the console.
param([string]$ArgsFile)
$a = Get-Content $ArgsFile -Raw | ConvertFrom-Json
$R = $a.R
function Mark($what) { "$([DateTimeOffset]::Now.ToUnixTimeMilliseconds()) $what" | Add-Content "$R\timeline.txt" }
$p = $null; $stub = $null; $nvda = $false
try {
  Add-Type -AssemblyName System.Windows.Forms
  "remote session (SM_REMOTESESSION): $([System.Windows.Forms.SystemInformation]::TerminalServerSession)" | Add-Content "$R\session.txt"
  "session id: $((Get-Process -Id $PID).SessionId) user: $env:USERNAME" | Add-Content "$R\session.txt"
  if ($a.adc) { Import-Module $a.adc -ErrorAction SilentlyContinue } else { Import-Module AudioDeviceCmdlets -ErrorAction SilentlyContinue }
  try {
    Get-AudioDevice -List | Format-Table Index, Type, Default, DefaultCommunication, Name -AutoSize | Out-String -Width 300 | Add-Content "$R\session.txt"
    "default playback: $((Get-AudioDevice -Playback).Name)" | Add-Content "$R\session.txt"
  } catch { "audio devices: $_" | Add-Content "$R\session.txt" }

  New-Item -ItemType Directory -Force "$R\data\meetings", "$R\logs" | Out-Null
  '{"enabled": true, "setupCompleted": true, "transcription": {"engine": "cloud", "live": true}}' | Set-Content -Encoding ascii "$R\data\meetings\settings.json"
  "{`"general_settings`":{`"hasCompletedOnboarding`":true,`"hasCompletedStartup`":true,`"enableNotifications`":false,`"enableTelemetry`":false,`"recordingCountdown`":0,`"serverUrl`":`"http://127.0.0.1:8899`"},`"auth`":{`"secret`":{`"api_key`":`"ci-test-key`"},`"user_id`":`"citestuser0001`",`"plan`":{`"upgraded`":true,`"manual`":false,`"last_checked`":$([DateTimeOffset]::Now.ToUnixTimeSeconds())},`"organizations`":[]}}" | Set-Content -Encoding ascii "$R\data\store"
  $stub = Start-Process -PassThru -WindowStyle Hidden $a.py -ArgumentList "`"$($a.stub)`" 8899 `"$R\stub.jsonl`""

  if ($a.nvda) {
    New-Item -ItemType Directory -Force "$R\nvda" | Out-Null
    "[general]`r`n`tshowWelcomeDialogAtStartup = False`r`n[speech]`r`n`tsynth = espeak`r`n" | Set-Content -Encoding ascii "$R\nvda\nvda.ini"
    Start-Process $a.nvda -ArgumentList '-c', "$R\nvda"
    Start-Sleep -Seconds 12
    $nvda = $true
  }

  $env:CAP_GPUI_APP_DATA_DIR = "$R\data"; $env:CAP_GPUI_LOG_DIR = "$R\logs"; $env:CAP_GPUI_NO_TRAY = '1'
  $env:RUST_LOG = 'warn,cap_gpui=info,cap_meetings=info,cap_meeting_platform=debug'
  $env:CAP_GPUI_AUTO_MEETING = "$($a.secs)"; $env:CAP_GPUI_AUTO_MEETING_LINGER = '5'
  $env:CAP_GPUI_AUTO_MEETING_OUT = "$R\summary.json"
  $env:CAP_MEETINGS_MODELS = $a.models
  $launched = [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
  $p = Start-Process -PassThru -FilePath $a.bin -RedirectStandardOutput "$R\app.out" -RedirectStandardError "$R\app.err"
  # The app's UI thread asked to reply (WM_NULL) every 100 ms: how long each reply took.
  $ui = Start-Job -ArgumentList $p.Id, "$R\ui.txt" -ScriptBlock {
    param($id, $out)
    Add-Type @"
using System; using System.Runtime.InteropServices;
public static class CkUi {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);
  // A visible window of the process created by its main thread (the app's UI thread), not one
  // an injected helper (a screen reader's) made on another thread.
  public static IntPtr Find(uint want) {
    uint main = (uint)System.Diagnostics.Process.GetProcessById((int)want).Threads[0].Id;
    IntPtr found = IntPtr.Zero;
    EnumWindows((h, l) => { uint pid; uint tid = GetWindowThreadProcessId(h, out pid); if (pid == want && tid == main && IsWindowVisible(h)) { found = h; return false; } return true; }, IntPtr.Zero);
    return found;
  }
  public static string Ping(IntPtr h) {
    var sw = System.Diagnostics.Stopwatch.StartNew(); IntPtr r;
    var ok = SendMessageTimeout(h, 0, IntPtr.Zero, IntPtr.Zero, 0, 30000, out r);
    return sw.ElapsedMilliseconds + " " + (ok == IntPtr.Zero ? "noreply" : "ok");
  }
}
"@
    $h = [IntPtr]::Zero
    while (Get-Process -Id $id -ErrorAction SilentlyContinue) {
      if ($h -eq [IntPtr]::Zero -or -not [CkUi]::IsWindow($h)) { $h = [CkUi]::Find([uint32]$id) }
      if ($h -ne [IntPtr]::Zero) { "{0} {1}" -f [DateTimeOffset]::Now.ToUnixTimeMilliseconds(), [CkUi]::Ping($h) | Add-Content $out }
      Start-Sleep -Milliseconds 100
    }
  }
  function Dump($why) {
    "STACKS ($why)" | Add-Content "$R\session.txt"
    try {
      (Get-Process -Id $p.Id).Threads | Select-Object Id, ThreadState, WaitReason, @{n='cpu_ms';e={[int]$_.TotalProcessorTime.TotalMilliseconds}} |
        Format-Table -AutoSize | Out-String -Width 200 | Set-Content "$R\threads.txt"
    } catch { "threads: $_" | Add-Content "$R\session.txt" }
    if ($a.procdump -and (Test-Path $a.procdump)) {
      & $a.procdump -accepteula -ma $p.Id "$R\cap.dmp" 2>&1 | Out-String | Add-Content "$R\session.txt"
      if ($a.cdb -and (Test-Path $a.cdb) -and (Test-Path "$R\cap.dmp")) {
        & $a.cdb -z "$R\cap.dmp" -c "!uniqstack -b;q" 2>&1 | Out-String -Width 300 | Set-Content "$R\stacks.txt"
      }
      Remove-Item "$R\cap.dmp" -ErrorAction SilentlyContinue
    }
  }
  $probed = $false
  for ($i = 0; $i -lt 2400; $i++) {
    if (Select-String -Quiet -Path "$R\logs\cap-gpui.log*" -Pattern 'CAP_GPUI_AUTO_MEETING: (recording|start failed)' -ErrorAction SilentlyContinue) { break }
    if ($p.HasExited) { break }
    if ($i -eq 600 -and -not $probed) {
      # 60 s without "recording": what each thread is doing.
      $probed = $true
      "STALL PROBE at 60 s: no recording yet" | Add-Content "$R\session.txt"
      try {
        (Get-Process -Id $p.Id).Threads | Select-Object Id, ThreadState, WaitReason, @{n='cpu_ms';e={[int]$_.TotalProcessorTime.TotalMilliseconds}} |
          Format-Table -AutoSize | Out-String -Width 200 | Set-Content "$R\threads.txt"
      } catch { "threads: $_" | Add-Content "$R\session.txt" }
      if ($a.procdump -and (Test-Path $a.procdump)) {
        & $a.procdump -accepteula -ma $p.Id "$R\cap.dmp" 2>&1 | Out-String | Add-Content "$R\session.txt"
        if ($a.cdb -and (Test-Path $a.cdb) -and (Test-Path "$R\cap.dmp")) {
          & $a.cdb -z "$R\cap.dmp" -c "!uniqstack -b;q" 2>&1 | Out-String -Width 300 | Set-Content "$R\stacks.txt"
        }
        Remove-Item "$R\cap.dmp" -ErrorAction SilentlyContinue
      }
    }
    Start-Sleep -Milliseconds 100
  }
  if (-not (Select-String -Quiet -Path "$R\logs\cap-gpui.log*" -Pattern 'CAP_GPUI_AUTO_MEETING: recording' -ErrorAction SilentlyContinue)) {
    "RIG BROKEN: the app never started recording" | Add-Content "$R\session.txt"
    throw 'no recording'
  }
  Mark 'recording'
  "launch to recording: $([DateTimeOffset]::Now.ToUnixTimeMilliseconds() - $launched) ms (seen by the rig)" | Add-Content "$R\session.txt"

  $before = (Get-Content $a.pageLog -ErrorAction SilentlyContinue | Measure-Object).Count
  Start-Process $a.chrome -ArgumentList @("--user-data-dir=`"$R\browser`"", '--no-first-run', '--no-default-browser-check', '--use-fake-ui-for-media-stream',
    '--autoplay-policy=no-user-gesture-required', '--window-position=0,300', '--window-size=700,400', 'http://localhost:8765/call.html?sink=default') | Out-Null
  for ($i = 0; $i -lt 150; $i++) {
    $hit = Get-Content $a.pageLog -ErrorAction SilentlyContinue | Select-Object -Skip $before | Where-Object { $_ -match ' call playing$' } | Select-Object -First 1
    if ($hit) { "$(($hit -split ' ')[0]) call plays (sink=default)" | Add-Content "$R\timeline.txt"; break }
    Start-Sleep -Milliseconds 200
  }
  Get-Content $a.pageLog -ErrorAction SilentlyContinue | Select-Object -Skip $before | Add-Content "$R\page.txt"

  if ($nvda) {
    Mark "nvda talks $($a.talk) s"
    Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class CkNvdaR {
  [DllImport(@"$($a.nvdaClient)", CharSet = CharSet.Unicode)] public static extern int nvdaController_speakText(string text);
}
"@
    $end = (Get-Date).AddSeconds([int]$a.talk)
    while ((Get-Date) -lt $end) { [void][CkNvdaR]::nvdaController_speakText("the screen reader reads this line aloud"); Start-Sleep -Milliseconds 2500 }
  }
  $deadline = (Get-Date).AddSeconds([int]$a.secs + 240)
  $dumped = $false
  while ((Get-Date) -lt $deadline) {
    if ((Test-Path "$R\summary.json") -and (Get-Item "$R\summary.json").Length -gt 0) { break }
    if ($p.HasExited) { break }
    if (-not $dumped -and (Select-String -Quiet -Path "$R\logs\cap-gpui.log*" -Pattern 'did not open within' -ErrorAction SilentlyContinue)) {
      $dumped = $true; Dump 'an audio open was held past its wait'
    }
    Start-Sleep -Milliseconds 300
  }
  Mark 'summary'
} catch {
  "inner error: $_" | Add-Content "$R\session.txt"
} finally {
  if ($p) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
  if ($ui) { Stop-Job $ui -ErrorAction SilentlyContinue; Remove-Job $ui -Force -ErrorAction SilentlyContinue }
  if (Test-Path "$R\ui.txt") {
    $rows = Get-Content "$R\ui.txt" | ForEach-Object { $f = $_ -split ' '; [pscustomobject]@{ Ms = [double]$f[1]; Ok = $f[2] } }
    "ui: {0} replies, slowest {1:F0} ms, {2} over 250 ms, {3} without a reply" -f $rows.Count, ($rows | Measure-Object Ms -Maximum).Maximum, ($rows | Where-Object { $_.Ms -gt 250 }).Count, ($rows | Where-Object { $_.Ok -ne 'ok' }).Count | Add-Content "$R\session.txt"
  } else { "ui: no replies recorded" | Add-Content "$R\session.txt" }
  if ($stub) { Stop-Process -Id $stub.Id -Force -ErrorAction SilentlyContinue }
  Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" | Where-Object { $_.CommandLine -like "*$R\browser*" } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  if ($nvda) { Start-Process -Wait $a.nvda -ArgumentList '-q' -ErrorAction SilentlyContinue; Start-Sleep -Seconds 3; Stop-Process -Name nvda -Force -ErrorAction SilentlyContinue }
  Start-Sleep -Seconds 1
  Get-Content "$R\logs\cap-gpui.log*" -ErrorAction SilentlyContinue | Set-Content "$R\app.log"
  if (Test-Path "$R\app.err") { "--- stderr ---" | Add-Content "$R\app.log"; Get-Content "$R\app.err" -Tail 60 | Add-Content "$R\app.log" }
  "done" | Set-Content "$R\done.txt"
}
