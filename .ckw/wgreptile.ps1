# CK scratch (never ships): real-app rows for the Greptile fixes and the release items. -Mode:
#   late      (a) automatic starts from a stand-in Zoom (python.exe copied as Zoom.exe holding the mic)
#             with no microphone and the computer audio's first open held for good: is the refusal told
#             (AutoStartFailed -> the Notes window message), and does a second automatic start come?
#   announce  (c) NVDA (IO log) while the Notes window shows a live meeting whose lines are all "Yes"
#             (fixed-words stub, a scripted mic speaking 1.2 s every 6 s): how often NVDA says it.
#   warp      item 2: editor playback of the reference recording and the camera bench, CPU and frames.
#   tray      item 5: the tray icon clicked during a note recording, screenshot of what opens.
# Binaries: $env:BS_BIN_BASE / $env:BS_BIN_HEAD (and $env:BS_BIN_MAIN for warp).
param([string]$Work, [string]$Mode)
$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force $Work | Out-Null
$Here = $PSScriptRoot
$Root = (Resolve-Path "$Here\..").Path
$py = (Get-Command python).Source
"os: $((Get-CimInstance Win32_OperatingSystem).Caption) $((Get-CimInstance Win32_OperatingSystem).Version); video: $((Get-CimInstance Win32_VideoController | ForEach-Object { $_.Name }) -join ', ')" | Tee-Object -Append "$Work\summary.txt"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text;
public static class CkW {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, UIntPtr e);
  public static string Title() { var b = new StringBuilder(256); GetWindowText(GetForegroundWindow(), b, 256); return b.ToString(); }
  public static void Click(int x, int y) { SetCursorPos(x, y); mouse_event(2, 0, 0, 0, UIntPtr.Zero); mouse_event(4, 0, 0, 0, UIntPtr.Zero); }
}
"@
function Shot($path) {
  try {
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
  } catch { "shot ${path}: $_" | Add-Content "$Work\summary.txt" }
}
function Profile($R, $settings) {
  New-Item -ItemType Directory -Force "$R\data\meetings", "$R\logs" | Out-Null
  $settings | Set-Content -Encoding ascii "$R\data\meetings\settings.json"
  "{`"general_settings`":{`"hasCompletedOnboarding`":true,`"hasCompletedStartup`":true,`"enableNotifications`":false,`"enableTelemetry`":false,`"recordingCountdown`":0,`"serverUrl`":`"http://127.0.0.1:8899`"},`"auth`":{`"secret`":{`"api_key`":`"ci-test-key`"},`"user_id`":`"citestuser0001`",`"plan`":{`"upgraded`":true,`"manual`":false,`"last_checked`":$([DateTimeOffset]::Now.ToUnixTimeSeconds())},`"organizations`":[]}}" | Set-Content -Encoding ascii "$R\data\store"
}
function AppEnv($R) {
  $env:CAP_GPUI_APP_DATA_DIR = "$R\data"; $env:CAP_GPUI_LOG_DIR = "$R\logs"; $env:CAP_GPUI_RECORDINGS_DIR = "$R\rec"
  $env:RUST_LOG = 'warn,cap_gpui=info'
}
function Clean($names) { foreach ($k in $names) { Remove-Item "Env:\$k" -ErrorAction SilentlyContinue } }
$all = 'CAP_GPUI_AUTO_MEETING', 'CAP_GPUI_AUTO_MEETING_LINGER', 'CAP_GPUI_AUTO_MEETING_OUT', 'CAP_GPUI_AUTO_MEETING_MIC_SCRIPT', 'CAP_GPUI_DOCS_OPEN', 'CAP_GPUI_TEST_NO_MIC', 'CAP_GPUI_TEST_AUDIO_OPEN_HOLD', 'CAP_GPUI_NO_TRAY', 'CAP_GPUI_AUTO_EDITOR', 'CAP_GPUI_AUTO_PLAYBACK', 'CAP_GPUI_AUTO_NO_MIC', 'CAP_GPUI_AUTO_CAMERA_BENCH', 'CK_STUB_TEXT'

switch ($Mode) {
'late' {
  # Automatic starts from the calendar: one meeting in a local ICS feed starting 60 s after launch,
  # auto-record "scheduled". No microphone (hook) and the computer audio's first open held for good
  # (hook, the first open only): the first start is refused late. Then, while the meeting is still on,
  # does the planner start it again (head: refused -> told -> Idle -> started), or stay stuck (base)?
  foreach ($b in 'base', 'head') {
    $bin = if ($b -eq 'head') { $env:BS_BIN_HEAD } else { $env:BS_BIN_BASE }
    $R = "$Work\late-$b"; Clean $all
    New-Item -ItemType Directory -Force "$R\feed" | Out-Null
    $now = [DateTime]::UtcNow
    $f = { param($sec) $now.AddSeconds($sec).ToString('yyyyMMddTHHmmssZ') }
    "BEGIN:VCALENDAR`r`nVERSION:2.0`r`nX-WR-CALNAME:Work`r`nBEGIN:VEVENT`r`nUID:ck-late-1`r`nDTSTART:$(& $f 60)`r`nDTEND:$(& $f 130)`r`nSUMMARY:Planning`r`nLOCATION:https://zoom.us/j/1234567890`r`nURL:https://zoom.us/j/1234567890`r`nEND:VEVENT`r`nBEGIN:VEVENT`r`nUID:ck-late-2`r`nDTSTART:$(& $f 160)`r`nDTEND:$(& $f 900)`r`nSUMMARY:Standup`r`nLOCATION:https://zoom.us/j/1234567891`r`nURL:https://zoom.us/j/1234567891`r`nEND:VEVENT`r`nEND:VCALENDAR`r`n" | Set-Content -Encoding ascii -NoNewline "$R\feed\feed.ics"
    $feed = Start-Process -PassThru -WindowStyle Hidden $py -ArgumentList '-m', 'http.server', '8787', '--bind', '127.0.0.1', '--directory', "$R\feed"
    Profile $R '{"enabled": true, "setupCompleted": true, "notifications": {"scheduled": true, "detected": false, "leadSecs": 60}, "automation": {"autoRecord": "scheduled", "countdownSecs": 3}, "transcription": {"engine": "cloud", "live": true}}'
    '{"sources":[{"id":"ics-ck","name":"Work","config":{"kind":"ics","url":"http://127.0.0.1:8787/feed.ics"},"status":{}}]}' | Set-Content -Encoding ascii "$R\data\meetings\calendars.json"
    $stub = Start-Process -PassThru -WindowStyle Hidden $py -ArgumentList "`"$Root\scripts\ci\meetings\stub_server.py`" 8899 `"$R\stub.jsonl`""
    AppEnv $R; $env:CAP_GPUI_NO_TRAY = '1'; $env:CAP_GPUI_TEST_NO_MIC = '1'; $env:CAP_GPUI_TEST_AUDIO_OPEN_HOLD = 'never'
    $env:RUST_LOG = 'warn,cap_gpui=info,cap_meetings=info'
    $p = Start-Process -PassThru -FilePath $bin -RedirectStandardOutput "$R\app.out" -RedirectStandardError "$R\app.err"
    Start-Sleep -Seconds 85
    Shot "$R\after-first-start.png"
    Start-Sleep -Seconds 125
    Shot "$R\end.png"
    $wins = [System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $p.Id))) | ForEach-Object { $_.Current.Name }
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Stop-Process -Id $stub.Id, $feed.Id -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    Get-Content "$R\logs\cap-gpui.log*" -ErrorAction SilentlyContinue | Set-Content "$R\app.log"
    $count = { param($pat) (Select-String -Path "$R\app.log" -Pattern $pat -ErrorAction SilentlyContinue | Measure-Object).Count }
    "[late-$b] automatic starts reaching the capture (no-mic waits): $(& $count 'no microphone: the meeting starts once'); refused: $(& $count 'meeting recording did not start'); told (AutoStartFailed handled): $(& $count 'an automatic meeting start failed'); empty note trashed: $(& $count 'empty note of a start that did not go ahead is in the trash'); note kept: $(& $count 'holds the person.s words; it stays'); second meeting recording (computer audio opened): $(& $count 'computer audio opened'); windows at the end: $($wins -join ' | ')" | Tee-Object -Append "$Work\summary.txt"
    Select-String -Path "$R\app.log" -Pattern 'no microphone|did not start|automatic meeting start failed|did not open within|computer audio opened|did not go ahead|countdown|auto.?record|prompt|AUTO|recording started' -ErrorAction SilentlyContinue | Select-Object -First 30 | ForEach-Object { "[late-$b] log: $($_.Line.Substring(0, [Math]::Min(200, $_.Line.Length)))" } | Tee-Object -Append "$Work\summary.txt"
  }
}
'announce' {
  # A 1.2 s piece of the "you" voice, spoken every 6 s by the scripted mic.
  ffmpeg -v error -y -ss 0.5 -t 3 -i "$Root\apps\desktop-gpui\tests\fixtures\meetings\you.opus" -f f32le -ac 1 -ar 48000 "$Work\burst.f32"
  (0..5 | ForEach-Object { "$(4000 + $_ * 9000) $Work\burst.f32" }) | Set-Content -Encoding ascii "$Work\mic_script.txt"
  ffmpeg -v error -y -ss 0.5 -t 3 -i "$Root\apps\desktop-gpui\tests\fixtures\meetings\you.opus" -ac 1 -ar 48000 -c:a pcm_s16le "$Work\burst.wav"
  New-Item -ItemType Directory -Force "$Work\nvda" | Out-Null
  "[general]`r`n`tshowWelcomeDialogAtStartup = False`r`n[update]`r`n`tallowUsageStats = False`r`n`taskedAllowUsageStats = True`r`n`tautoCheck = False`r`n[speech]`r`n`tsynth = espeak`r`n" | Set-Content -Encoding ascii "$Work\nvda\nvda.ini"
  foreach ($b in 'base', 'head') {
    $bin = if ($b -eq 'head') { $env:BS_BIN_HEAD } else { $env:BS_BIN_BASE }
    $R = "$Work\announce-$b"; Clean $all
    Profile $R '{"enabled": true, "setupCompleted": true, "notifications": {"scheduled": false, "detected": false}, "transcription": {"engine": "cloud", "live": true}}'
    $env:CK_STUB_TEXT = 'Yes'
    $stub = Start-Process -PassThru -WindowStyle Hidden $py -ArgumentList "`"$Here\fixed_stub.py`" 8899 `"$R\stub.jsonl`""
    Remove-Item Env:\CK_STUB_TEXT
    Start-Process $env:CD_NVDA -ArgumentList '-c', "$Work\nvda", "--log-file=$R\nvda.log", '--log-level=12'
    Start-Sleep -Seconds 12
    AppEnv $R; $env:CAP_GPUI_NO_TRAY = '1'; $env:CAP_GPUI_DOCS_OPEN = 'live'
    $env:CAP_GPUI_AUTO_MEETING = '70'; $env:CAP_GPUI_AUTO_MEETING_LINGER = '3'; $env:CAP_GPUI_AUTO_MEETING_OUT = "$R\summary.json"
    $env:CAP_GPUI_AUTO_MEETING_MIC_SCRIPT = "$Work\mic_script.txt"
    $p = Start-Process -PassThru -FilePath $bin -RedirectStandardOutput "$R\app.out" -RedirectStandardError "$R\app.err"
    for ($i = 0; $i -lt 900; $i++) { if (Select-String -Quiet -Path "$R\logs\cap-gpui.log*" -Pattern 'CAP_GPUI_AUTO_MEETING: recording' -ErrorAction SilentlyContinue) { break }; Start-Sleep -Milliseconds 100 }
    $t0 = [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
    Start-Sleep -Seconds 4
    $notes = [System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $p.Id))) | Where-Object { $_.Current.Name -like '*Notes*' } | Select-Object -First 1
    if ($notes) {
      $r = $notes.Current.BoundingRectangle
      [CkW]::Click([int]($r.X + $r.Width / 2), [int]($r.Y + 12)); Start-Sleep -Milliseconds 500
      [void][CkW]::SetForegroundWindow([IntPtr]$notes.Current.NativeWindowHandle)
    }
    Start-Sleep -Seconds 1
    "[announce-$b] foreground: $([CkW]::Title())" | Tee-Object -Append "$Work\summary.txt"
    $play = Start-Job -ArgumentList "$Work\burst.wav" -ScriptBlock { param($w) $sp = New-Object System.Media.SoundPlayer $w; foreach ($k in 1..5) { $sp.PlaySync(); Start-Sleep -Seconds 10 } }
    for ($i = 0; $i -lt 900; $i++) { if ((Test-Path "$R\summary.json") -and (Get-Item "$R\summary.json").Length -gt 0) { break }; Start-Sleep -Milliseconds 200 }
    Stop-Job $play -ErrorAction SilentlyContinue; Remove-Job $play -Force -ErrorAction SilentlyContinue
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Stop-Process -Id $stub.Id -Force -ErrorAction SilentlyContinue
    Start-Process -Wait $env:CD_NVDA -ArgumentList '-q' -ErrorAction SilentlyContinue; Start-Sleep -Seconds 3
    Get-Content "$R\logs\cap-gpui.log*" -ErrorAction SilentlyContinue | Set-Content "$R\app.log"
    $lines = 0
    try { $s = Get-Content "$R\summary.json" -Raw | ConvertFrom-Json; $lines = @($s.utterances | Where-Object { $_.final -and $_.text -match 'Yes' }).Count } catch { }
    $spoken = Select-String -Path "$R\nvda.log" -Pattern 'Speaking.*Yes' -ErrorAction SilentlyContinue
    $fg = (Select-String -Path "$R\nvda.log" -Pattern 'Notes' -ErrorAction SilentlyContinue | Measure-Object).Count
    "[announce-$b] final 'Yes' lines in the transcript: $lines; NVDA said a line with 'Yes': $(($spoken | Measure-Object).Count) times (NVDA log lines naming Notes: $fg)" | Tee-Object -Append "$Work\summary.txt"
    $spoken | Select-Object -First 10 | ForEach-Object { "[announce-$b] nvda: $($_.Line.Substring(0, [Math]::Min(160, $_.Line.Length)))" } | Tee-Object -Append "$Work\summary.txt"
  }
}
'warp' {
  $fixture = "$env:GITHUB_WORKSPACE\performance-fixtures\reference-recording.cap"
  foreach ($round in 1, 2, 3) {
    $order = if ($round % 2) { @('main', 'head') } else { @('head', 'main') }
    foreach ($b in $order) {
      $bin = if ($b -eq 'head') { $env:BS_BIN_HEAD } else { $env:BS_BIN_MAIN }
      foreach ($what in 'camera', 'light', 'playback') {
        $R = "$Work\warp-$what-$b-$round"; Clean $all
        Profile $R '{"enabled": false}'
        AppEnv $R; $env:CAP_GPUI_NO_TRAY = '1'; $env:CAP_GPUI_AUTO_NO_MIC = '1'
        if ($what -eq 'light') {
          # Light: 1280x720 at 30 fps screen in both segments, a 160x90 camera.
          $proj = "$R\project.cap"; Copy-Item -Recurse -Force $fixture $proj
          if (-not (Test-Path "$Work\display30.mp4")) {
            ffmpeg -v error -y -f lavfi -i "testsrc2=size=1280x720:rate=30" -t 40 -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 30 "$Work\display30.mp4"
            ffmpeg -v error -y -f lavfi -i "testsrc2=size=160x90:rate=30" -t 40 -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 30 "$Work\camtiny.mp4"
          }
          foreach ($k in 0, 1) {
            $sg = "$proj\content\segments\segment-$k"
            Copy-Item -Force "$Work\display30.mp4" "$sg\display.mp4"; Copy-Item -Force "$Work\camtiny.mp4" "$sg\camera.mp4"
          }
          (Get-Content "$proj\recording-meta.json" -Raw) -replace '"fps": 5[0-9]', '"fps": 30' | Set-Content -Encoding utf8 "$proj\recording-meta.json"
          $env:CAP_GPUI_AUTO_EDITOR = $proj; $env:CAP_GPUI_AUTO_PLAYBACK = '20'
        } elseif ($what -eq 'playback') {
          $proj = "$R\project.cap"; Copy-Item -Recurse -Force $fixture $proj
          $seg = "$proj\content\segments\segment-0"
          if (-not (Test-Path "$Work\display60.mp4")) {
            ffmpeg -v error -y -f lavfi -i "smptehdbars=size=1920x1080:rate=60" -f lavfi -i "testsrc2=size=320x180:rate=60" -filter_complex "[0][1]overlay=40:40" -t 25 -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 60 "$Work\display60.mp4"
            ffmpeg -v error -y -f lavfi -i "testsrc2=size=1280x720:rate=30" -t 25 -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 30 "$Work\camera30.mp4"
          }
          Copy-Item -Force "$Work\display60.mp4" "$seg\display.mp4"; Copy-Item -Force "$Work\camera30.mp4" "$seg\camera.mp4"
          (Get-Content "$proj\recording-meta.json" -Raw) -replace '"fps": 59', '"fps": 60' | Set-Content -Encoding utf8 "$proj\recording-meta.json"
          $env:CAP_GPUI_AUTO_EDITOR = $proj; $env:CAP_GPUI_AUTO_PLAYBACK = '20'
        } else { $env:CAP_GPUI_AUTO_CAMERA_BENCH = '1' }
        $p = Start-Process -PassThru -FilePath $bin -RedirectStandardOutput "$R\app.out" -RedirectStandardError "$R\app.err"
        $cpu = @(); $done = $false
        for ($i = 0; $i -lt 240; $i++) {
          Start-Sleep -Milliseconds 500
          $q = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
          if ($q) { $cpu += [pscustomobject]@{ T = [DateTimeOffset]::Now.ToUnixTimeMilliseconds(); C = $q.CPU } }
          $text = (Get-Content "$R\app.out", "$R\app.err", "$R\logs\cap-gpui.log*" -ErrorAction SilentlyContinue) -join "`n"
          if ($what -ne 'camera' -and $text -match 'playback fps=') { $done = $true; break }
          if ($what -eq 'camera' -and $text -match 'camera-bench: (frame draw|only|camera window did not)') { Start-Sleep -Seconds 1; $done = $true; break }
          if (-not $q) { break }
        }
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 1
        $text = (Get-Content "$R\app.out", "$R\app.err", "$R\logs\cap-gpui.log*" -ErrorAction SilentlyContinue) -join "`n"
        # CPU over the last 20 s of samples (the playback, or the bench's measured frames).
        $tail = $cpu | Select-Object -Last 40
        $pct = if ($tail.Count -ge 2) { ($tail[-1].C - $tail[0].C) / (($tail[-1].T - $tail[0].T) / 1000) * 100 } else { -1 }
        $lineOut = if ($what -ne 'camera') { ([regex]::Match($text, 'playback fps=[^\r\n]*')).Value } else { (([regex]::Matches($text, 'camera-bench: [^\r\n]*') | ForEach-Object { $_.Value }) -join ' || ') }
        "[warp-$what-$b-$round] cpu {0:F0}% of one core; {1}" -f $pct, $(if ($lineOut) { $lineOut.Substring(0, [Math]::Min(300, $lineOut.Length)) } else { "no report (done=$done)" }) | Tee-Object -Append "$Work\summary.txt"
      }
    }
  }
}
'tray' {
  $bin = $env:BS_BIN_HEAD; $R = "$Work\tray-head"; Clean $all
  Profile $R '{"enabled": true, "setupCompleted": true, "transcription": {"engine": "cloud", "live": true}}'
  $stub = Start-Process -PassThru -WindowStyle Hidden $py -ArgumentList "`"$Root\scripts\ci\meetings\stub_server.py`" 8899 `"$R\stub.jsonl`""
  AppEnv $R; $env:CAP_GPUI_AUTO_MEETING = '90'
  $p = Start-Process -PassThru -FilePath $bin -RedirectStandardOutput "$R\app.out" -RedirectStandardError "$R\app.err"
  for ($i = 0; $i -lt 900; $i++) { if (Select-String -Quiet -Path "$R\logs\cap-gpui.log*" -Pattern 'CAP_GPUI_AUTO_MEETING: recording' -ErrorAction SilentlyContinue) { break }; Start-Sleep -Milliseconds 100 }
  Start-Sleep -Seconds 4
  Shot "$R\tray-before.png"
  # The Cap tray button, in the taskbar's notification area or its overflow.
  $root = [System.Windows.Automation.AutomationElement]::RootElement
  $btn = $null
  if (-not $btn) {
    Add-Type -Namespace CkT -Name W -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string n);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr p, IntPtr a, string c, string n);
'@
    $tray = [CkT.W]::FindWindow('Shell_TrayWnd', $null)
    $notify = [CkT.W]::FindWindowEx($tray, [IntPtr]::Zero, 'TrayNotifyWnd', $null)
    $chevH = [CkT.W]::FindWindowEx($notify, [IntPtr]::Zero, 'Button', $null)
    $chev = $null
    if ($chevH -ne [IntPtr]::Zero) { $chev = [System.Windows.Automation.AutomationElement]::FromHandle($chevH) }
    if ($chev) { $r = $chev.Current.BoundingRectangle; [CkW]::Click([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2)); Start-Sleep -Seconds 3; Shot "$R\tray-overflow.png" }
    $scopes = @([System.Windows.Automation.AutomationElement]::FromHandle($tray))
    $over = [CkT.W]::FindWindow('NotifyIconOverflowWindow', $null)
    if ($over -ne [IntPtr]::Zero) { $scopes = @([System.Windows.Automation.AutomationElement]::FromHandle($over)) + $scopes }
    $names = foreach ($sc in $scopes) { $sc.FindAll([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button))) | ForEach-Object { $_.Current.Name } }
    "[tray] chevron: $(if ($chev) { $chev.Current.Name } else { 'none' }); overflow window: $($over -ne [IntPtr]::Zero); taskbar buttons: $(($names | Where-Object { $_ }) -join ' | ')" | Tee-Object -Append "$Work\summary.txt"
    $btn = foreach ($sc in $scopes) { $sc.FindAll([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button))) | Where-Object { $_.Current.Name -like 'Cap*' } }
    $btn = $btn | Select-Object -First 1
  }
  if ($btn) {
    $r = $btn.Current.BoundingRectangle
    "[tray] Cap tray button: '$($btn.Current.Name)' at $($r.X),$($r.Y)" | Tee-Object -Append "$Work\summary.txt"
    [CkW]::Click([int]($r.X + $r.Width / 2), [int]($r.Y + $r.Height / 2)); Start-Sleep -Seconds 2
    Shot "$R\tray-one-click.png"
    $menu = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, (New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, [System.Windows.Automation.ControlType]::MenuItem))) | ForEach-Object { $_.Current.Name } | Select-Object -First 8
    "[tray] after ONE click: menu items: $($menu -join ' | '); still recording: $(-not (Select-String -Quiet -Path "$R\logs\cap-gpui.log*" -Pattern 'meeting recording stopped|stop_recording|StopCapture' -ErrorAction SilentlyContinue))" | Tee-Object -Append "$Work\summary.txt"
  } else { "[tray] RIG: no Cap tray button found" | Tee-Object -Append "$Work\summary.txt" }
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Stop-Process -Id $stub.Id -Force -ErrorAction SilentlyContinue
}
}
Get-Content "$Work\summary.txt"
exit 0
