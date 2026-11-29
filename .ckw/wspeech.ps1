# wspeech.ps1 -Work <dir> (builder CD, from BS's comms.ps1): Windows call-output scenarios through the real app, base and head binaries
# ($env:BS_BIN_BASE, $env:BS_BIN_HEAD) on the same machine and inputs. Scratch, never ships.
#
# Devices: the VB-Audio cable (its Speakers the default output; "CABLE Output" the microphone,
# which hears whatever plays on the cable) and VoiceMeeter's input (a second output, the default
# communications device). Calls: call.html in Chrome or Edge (WebRTC, holds the microphone) and
# duplex.py (a native app, WASAPI shared or exclusive). $env:BS_CASES picks the cases.
param([string]$Work)
$ErrorActionPreference = 'Continue'
$Here = $PSScriptRoot
$Root = (Resolve-Path "$Here\..").Path
$Fix = "$Root\apps\desktop-gpui\tests\fixtures\meetings"
$Models = $env:CAP_MEETINGS_MODELS
$py = (Get-Command python).Source
New-Item -ItemType Directory -Force $Work | Out-Null
function Epoch { [DateTimeOffset]::Now.ToUnixTimeMilliseconds() }
$Cases = if ($env:BS_CASES) { $env:BS_CASES -split ' ' } else { @() }
"os: $((Get-CimInstance Win32_OperatingSystem).Caption) $((Get-CimInstance Win32_OperatingSystem).Version) cores=$([Environment]::ProcessorCount) ram=$([math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)) GB" | Tee-Object "$Work\machine.txt"

# Audio for the call page and the players.
$Page = "$Work\page"; New-Item -ItemType Directory -Force $Page | Out-Null
Copy-Item "$Here\call.html" $Page
ffmpeg -v error -y -i "$Fix\others.opus" -ac 2 -ar 48000 -c:a pcm_s16le "$Page\others.wav"
ffmpeg -v error -y -i "$Fix\others.opus" -ac 2 -ar 48000 -c:a pcm_s16le "$Work\others.wav"
ffmpeg -v error -y -i "$Fix\you.opus" -ac 2 -ar 48000 -c:a pcm_s16le "$Work\youonly.wav"
Copy-Item "$Fix\truth.json" "$Work\meeting-truth.json"
foreach ($f in "$Page\others.wav", "$Work\others.wav", "$Work\youonly.wav") { if (-not (Test-Path $f)) { "RIG BROKEN: $f missing" | Tee-Object -Append "$Work\summary.txt"; exit 1 } }
$M = "$([Environment]::GetFolderPath('LocalApplicationData'))\so.cap.desktop\transcription_models"
New-Item -ItemType Directory -Force $M | Out-Null
Get-ChildItem $Models | ForEach-Object {
  if (Test-Path "$M\$($_.Name)") { return }
  if ($_.PSIsContainer) { cmd /c mklink /J "$M\$($_.Name)" $_.FullName | Out-Null } else { Copy-Item $_.FullName $M\ }
}
$chrome = @('C:\Program Files\Google\Chrome\Application\chrome.exe', 'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe') | Where-Object { Test-Path $_ } | Select-Object -First 1
$edge = @('C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe', 'C:\Program Files\Microsoft\Edge\Application\msedge.exe') | Where-Object { Test-Path $_ } | Select-Object -First 1
$serveLog = "$Work\page.log"
$server = Start-Process -PassThru -WindowStyle Hidden $py -ArgumentList "`"$Here\serve.py`" `"$Page`" 8765 `"$serveLog`""

# The second output.
if (-not (Get-PnpDevice -Class AudioEndpoint -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -like '*VoiceMeeter*' })) {
  $vm = "$env:TEMP\voicemeeter"; New-Item -ItemType Directory -Force $vm | Out-Null
  foreach ($name in 'VoicemeeterSetup_v1130.zip', 'VoicemeeterSetup_v1122.zip') {
    try { Invoke-WebRequest -UseBasicParsing "https://download.vb-audio.com/Download_CABLE/$name" -OutFile "$vm\vm.zip"; break } catch { "download $name failed" | Add-Content "$Work\devices.txt" }
  }
  Expand-Archive -Force "$vm\vm.zip" "$vm\pack"
  Get-ChildItem -Recurse "$vm\pack" -Filter *.cat | ForEach-Object {
    $signer = (Get-AuthenticodeSignature $_.FullName).SignerCertificate
    if ($signer) { [IO.File]::WriteAllBytes("$vm\signer.cer", $signer.Export('Cert')); certutil -addstore TrustedPublisher "$vm\signer.cer" | Out-Null }
  }
  $exe = Get-ChildItem -Recurse "$vm\pack" -Filter 'voicemeeterSetup*.exe' | Select-Object -First 1
  Start-Process -Wait -FilePath $exe.FullName -ArgumentList '-i', '-h'
  Start-Sleep -Seconds 8
}
if (-not (Get-Module -ListAvailable AudioDeviceCmdlets)) {
  Install-PackageProvider NuGet -Force -Scope CurrentUser | Out-Null
  Install-Module AudioDeviceCmdlets -Force -Scope CurrentUser -AllowClobber
}
Import-Module AudioDeviceCmdlets
& $py -m pip install -q sounddevice soundfile numpy 2>&1 | Out-Null
$speakers = Get-AudioDevice -List | Where-Object { $_.Type -eq 'Playback' -and $_.Name -like '*Virtual Cable*' } | Select-Object -First 1
$second = Get-AudioDevice -List | Where-Object { $_.Type -eq 'Playback' -and $_.Name -like '*VoiceMeeter*' -and $_.Name -notlike '*Aux*' } | Select-Object -First 1
$cableMic = Get-AudioDevice -List | Where-Object { $_.Type -eq 'Recording' -and $_.Name -like 'CABLE Output*' } | Select-Object -First 1
$secondEndpoint = Get-PnpDevice -Class AudioEndpoint | Where-Object { $_.FriendlyName -like 'VoiceMeeter Input*' } | Select-Object -First 1
$secondPart = ($second.Name -split ' \(')[0]
function Roles($default, $comms) {
  Set-AudioDevice -ID $default.ID -DefaultOnly | Out-Null
  Set-AudioDevice -ID $comms.ID -CommunicationOnly | Out-Null
  if ($cableMic) { Set-AudioDevice -ID $cableMic.ID | Out-Null }
}
function Devices($label) {
  "--- $label" | Add-Content "$Work\devices.txt"
  Get-AudioDevice -List | Format-Table Index, Type, Default, DefaultCommunication, Name, ID -AutoSize | Out-String -Width 400 | Add-Content "$Work\devices.txt"
}
Roles $speakers $second
Devices 'setup'
if (-not $second) { 'NO SECOND OUTPUT' | Tee-Object -Append "$Work\devices.txt"; exit 1 }

function Mark($R, $what) { "$(Epoch) $what" | Add-Content "$R\timeline.txt"; Write-Host "[$(Split-Path -Leaf $R)] $what" }

$script:procs = @()
function Browser($R, $exe, $query) {
  $dir = "$R\browser"
  $bargs = @("--user-data-dir=`"$dir`"", '--no-first-run', '--no-default-browser-check', '--use-fake-ui-for-media-stream',
    '--autoplay-policy=no-user-gesture-required', '--window-position=0,500', '--window-size=700,400', "http://localhost:8765/call.html?$query")
  $before = (Get-Content $serveLog -ErrorAction SilentlyContinue | Measure-Object).Count
  Start-Process $exe -ArgumentList $bargs | Out-Null
  for ($i = 0; $i -lt 150; $i++) {
    $new = Get-Content $serveLog -ErrorAction SilentlyContinue | Select-Object -Skip $before
    $hit = $new | Where-Object { $_ -match ' call playing$' } | Select-Object -First 1
    if ($hit) { "$(($hit -split ' ')[0]) call plays ($query)" | Add-Content "$R\timeline.txt"; break }
    Start-Sleep -Milliseconds 200
  }
  Get-Content $serveLog -ErrorAction SilentlyContinue | Select-Object -Skip $before | Add-Content "$R\page.txt"
  $script:browserDirs += $dir
}
function Native($R, $wav, $part, $loops, [switch]$Exclusive, [switch]$NoMic, [switch]$IsCall, $MicAfter = $null) {
  $a = @("`"$Here\duplex.py`"", "`"$wav`"", "`"$part`"", $loops)
  if ($Exclusive) { $a += '--exclusive' }
  if ($NoMic) { $a += '--no-mic' }
  if ($MicAfter) { $a += '--mic-after'; $a += "$MicAfter" }
  $p = Start-Process -PassThru -WindowStyle Hidden $py -ArgumentList $a -RedirectStandardOutput "$R\native-$($script:procs.Count).out" -RedirectStandardError "$R\native-$($script:procs.Count).err"
  $script:procs += $p
  if ($IsCall) { Mark $R "call plays (native $part)" } else { Mark $R "other app plays $wav to $part" }
}

# The app's UI thread, asked to reply (WM_NULL through SendMessageTimeout) every 100 ms: how long
# each reply took. A thread held in a driver call cannot reply until it returns.
$UiProbe = {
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
function UiReport($Case, $Build, $R, $launched) {
  if (-not (Test-Path "$R\ui.txt")) { "[$Case-$Build] ui: no replies recorded" | Tee-Object -Append "$Work\summary.txt"; return }
  $rows = Get-Content "$R\ui.txt" | ForEach-Object { $f = $_ -split ' '; [pscustomobject]@{ T = [double]$f[0]; Ms = [double]$f[1]; Ok = $f[2] } }
  $rec = Select-String -Path "$R\app.log" -Pattern '^(\S+)\s.*CAP_GPUI_AUTO_MEETING: recording' | Select-Object -First 1
  $recAt = if ($rec) { [DateTimeOffset]::Parse($rec.Matches[0].Groups[1].Value).ToUnixTimeMilliseconds() } else { 0 }
  $sorted = $rows | Sort-Object Ms
  $p99 = $sorted[[Math]::Min($sorted.Count - 1, [Math]::Floor($sorted.Count * 0.99))].Ms
  $slow = ($rows | Where-Object { $_.Ms -gt 250 }).Count
  $noreply = ($rows | Where-Object { $_.Ok -ne 'ok' }).Count
  # A reply that ends inside [start - 3 s, start + 1 s] spans the start.
  $around = ($rows | Where-Object { $recAt -and $_.T + $_.Ms -ge $recAt - 3000 -and $_.T -le $recAt + 1000 } | Measure-Object Ms -Maximum).Maximum
  "[$Case-$Build] ui: {0} replies, slowest {1:F0} ms, p99 {2:F0} ms, {3} over 250 ms, {4} without a reply; around the start slowest {5:F0} ms; launch to recording {6:F0} ms" -f $rows.Count, ($rows | Measure-Object Ms -Maximum).Maximum, $p99, $slow, $noreply, $around, ($(if ($recAt) { $recAt - $launched } else { -1 })) | Tee-Object -Append "$Work\summary.txt"
}
# The Notes window's text, read through UI Automation every second: when a notice was on screen.
function NoticeWatch($R, $secs) {
  $script:later += Start-Job -ArgumentList $script:appPid, $secs, "$R\notice.txt" -ScriptBlock {
    param($id, $secs, $out)
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing
    function Shot($path) {
      try {
        $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
        $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
        $g = [System.Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
        $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png); $g.Dispose(); $bmp.Dispose()
      } catch {}
    }
    $began = Get-Date; $shotHit = $false; $shot7 = $false
    $end = (Get-Date).AddSeconds($secs)
    while ((Get-Date) -lt $end) {
      $hits = @()
      try {
        $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty, $id)
        foreach ($w in [System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)) {
          foreach ($e in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
            $n = $e.Current.Name
            if ($n -match 'open the audio device|Retrying computer audio|went wrong with the audio') { $hits += $n }
          }
        }
      } catch { $hits += "uia error: $_" }
      "{0} {1}" -f [DateTimeOffset]::Now.ToUnixTimeMilliseconds(), $(if ($hits.Count) { ($hits | Select-Object -Unique) -join ' | ' } else { '-' }) | Add-Content $out
      if ($hits.Count -and -not $shotHit -and $hits[0] -notmatch '^uia error') { $shotHit = $true; Shot ($out -replace 'notice.txt$', 'notice-seen.png') }
      if (-not $shot7 -and ((Get-Date) - $began).TotalSeconds -ge 7) { $shot7 = $true; Shot ($out -replace 'notice.txt$', 'at-7s.png') }
      Start-Sleep -Seconds 1
    }
  }
}
function NoticeReport($Case, $Build, $R) {
  if (-not (Test-Path "$R\notice.txt")) { return }
  $t0 = [double]((Get-Content "$R\timeline.txt" | Where-Object { $_ -match ' recording$' } | Select-Object -First 1) -split ' ')[0]
  $rows = Get-Content "$R\notice.txt" | ForEach-Object { $i = $_.IndexOf(' '); [pscustomobject]@{ T = [double]$_.Substring(0, $i); Text = $_.Substring($i + 1) } }
  $seen = $rows | Where-Object { $_.Text -ne '-' -and $_.Text -notmatch '^uia error' }
  if ($seen) {
    "[$Case-$Build] notice: on screen from {0:F1} s to {1:F1} s after recording ({2} of {3} looks): {4}" -f (($seen[0].T - $t0) / 1000), (($seen[-1].T - $t0) / 1000), $seen.Count, $rows.Count, $seen[0].Text | Tee-Object -Append "$Work\summary.txt"
    $after = $rows | Where-Object { $_.T -gt $seen[-1].T }
    if ($after) { "[$Case-$Build] notice: gone at {0:F1} s and after ({1} looks)" -f (($after[0].T - $t0) / 1000), $after.Count | Tee-Object -Append "$Work\summary.txt" }
  } else {
    "[$Case-$Build] notice: never on screen ({0} looks; {1})" -f $rows.Count, (($rows | Select-Object -Last 1).Text) | Tee-Object -Append "$Work\summary.txt"
  }
}

function Meeting($Case, $Build, $Bin, $Secs, [scriptblock]$Timeline, [switch]$Voice) {
  $R = "$Work\$Case-$Build"
  New-Item -ItemType Directory -Force "$R\data\meetings", "$R\logs" | Out-Null
  $script:browserDirs = @(); $script:procs = @()
  '{"enabled": true, "setupCompleted": true, "transcription": {"engine": "local", "live": true}}' | Set-Content -Encoding ascii "$R\data\meetings\settings.json"
  "{`"general_settings`":{`"hasCompletedOnboarding`":true,`"hasCompletedStartup`":true,`"enableNotifications`":false,`"enableTelemetry`":false,`"recordingCountdown`":0,`"serverUrl`":`"http://127.0.0.1:8899`"},`"auth`":{`"secret`":{`"api_key`":`"ci-test-key`"},`"user_id`":`"citestuser0001`",`"plan`":{`"upgraded`":true,`"manual`":false,`"last_checked`":$([DateTimeOffset]::Now.ToUnixTimeSeconds())},`"organizations`":[]}}" | Set-Content -Encoding ascii "$R\data\store"
  $stub = Start-Process -PassThru -WindowStyle Hidden $py -ArgumentList "`"$Root\scripts\ci\meetings\stub_server.py`" 8899 `"$R\stub.jsonl`""
  Start-Sleep -Seconds 1
  $player = $null
  if ($Voice) { $player = New-Object System.Media.SoundPlayer "$Work\youonly.wav"; $player.PlayLooping() }
  $env:CAP_GPUI_APP_DATA_DIR = "$R\data"; $env:CAP_GPUI_LOG_DIR = "$R\logs"; $env:CAP_GPUI_NO_TRAY = '1'
  $env:RUST_LOG = 'warn,cap_gpui=info,cap_meetings=info,cap_meeting_platform=debug'
  $env:CAP_GPUI_AUTO_MEETING = "$Secs"; $env:CAP_GPUI_AUTO_MEETING_LINGER = '5'
  $env:CAP_GPUI_AUTO_MEETING_OUT = "$R\summary.json"
  Remove-Item Env:\CAP_GPUI_AUTO_MEETING_MIC_SCRIPT -ErrorAction SilentlyContinue
  $launched = Epoch
  $p = Start-Process -PassThru -FilePath $Bin -RedirectStandardOutput "$R\app.out" -RedirectStandardError "$R\app.err"
  $script:appPid = $p.Id
  $ui = Start-Job -ArgumentList $p.Id, "$R\ui.txt" -ScriptBlock $UiProbe
  if ($env:BS_AFFINITY) { try { $p.ProcessorAffinity = [IntPtr][int]$env:BS_AFFINITY } catch { Mark $R "affinity failed: $_" } }
  $log = "$R\logs\cap-gpui.log*"
  for ($i = 0; $i -lt 900; $i++) { if (Select-String -Quiet -Path $log -Pattern 'CAP_GPUI_AUTO_MEETING: (recording|start failed)' -ErrorAction SilentlyContinue) { break }; if ($p.HasExited) { break }; Start-Sleep -Milliseconds 100 }
  if (-not (Select-String -Quiet -Path $log -Pattern 'CAP_GPUI_AUTO_MEETING: recording' -ErrorAction SilentlyContinue)) {
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Stop-Process -Id $stub.Id -Force -ErrorAction SilentlyContinue
    Get-Content "$R\logs\cap-gpui.log*" -ErrorAction SilentlyContinue | Set-Content "$R\app.log"
    "RIG BROKEN: [$Case-$Build] the app never started recording" | Tee-Object -Append "$Work\summary.txt"; exit 1
  }
  Mark $R 'recording'
  $sampler = Start-Job -ArgumentList $p.Id, "$R\usage.txt" -ScriptBlock {
    param($id, $out)
    while ($true) {
      $q = Get-Process -Id $id -ErrorAction SilentlyContinue
      if (-not $q) { break }
      "{0} {1:F2} {2} {3}" -f [DateTimeOffset]::Now.ToUnixTimeMilliseconds(), $q.CPU, $q.WorkingSet64, $q.Threads.Count | Add-Content $out
      Start-Sleep -Seconds 5
    }
  }
  & $Timeline $R
  $deadline = (Get-Date).AddSeconds($Secs + 240)
  while ((Get-Date) -lt $deadline) {
    if ((Test-Path "$R\summary.json") -and (Get-Item "$R\summary.json").Length -gt 0) { break }
    if ($p.HasExited) { break }
    Start-Sleep -Milliseconds 300
  }
  Mark $R 'summary'
  Stop-Job $sampler -ErrorAction SilentlyContinue; Remove-Job $sampler -Force -ErrorAction SilentlyContinue
  Stop-Job $ui -ErrorAction SilentlyContinue; Remove-Job $ui -Force -ErrorAction SilentlyContinue
  if ($p.HasExited -and -not (Test-Path "$R\summary.json")) { Mark $R ("app exited early, code 0x{0:X8}" -f $p.ExitCode) }
  if ($player) { $player.Stop() }
  foreach ($x in $script:procs) { Stop-Process -Id $x.Id -Force -ErrorAction SilentlyContinue }
  foreach ($d in $script:browserDirs) {
    Get-CimInstance Win32_Process -Filter "Name='chrome.exe' or Name='msedge.exe'" | Where-Object { $_.CommandLine -like "*$d*" } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  }
  foreach ($x in @($p, $stub)) { Stop-Process -Id $x.Id -Force -ErrorAction SilentlyContinue }
  Start-Sleep -Seconds 1
  Get-Content "$R\logs\cap-gpui.log*" | Set-Content "$R\app.log"
  if (Test-Path "$R\app.err") { "--- stderr ---" | Add-Content "$R\app.log"; Get-Content "$R\app.err" -Tail 60 | Add-Content "$R\app.log" }
  & $py "$Here\report.py" $R | Set-Content "$R\report.txt"
  if (Test-Path "$R\usage.txt") {
    $u = Get-Content "$R\usage.txt" | ForEach-Object { $f = $_ -split ' '; [pscustomobject]@{ T = [double]$f[0]; C = [double]$f[1]; M = [double]$f[2] } }
    if ($u.Count -ge 2) {
      $cpu = ($u[-1].C - $u[0].C) / (($u[-1].T - $u[0].T) / 1000) * 100
      "cpu {0:F1}% of one core over {1:F0} s, peak working set {2:F0} MB" -f $cpu, (($u[-1].T - $u[0].T) / 1000), (($u | Measure-Object M -Maximum).Maximum / 1MB) | Add-Content "$R\report.txt"
    }
  }
  $marks = Get-Content "$R\timeline.txt"
  $t0 = [double](($marks | Select-Object -First 1) -split ' ')[0]
  $callAt = $marks | Where-Object { $_ -match 'call plays' } | Select-Object -First 1
  $offset = if ($callAt) { ([double]($callAt -split ' ')[0] - $t0) / 1000 } else { 0 }
  & $py "$Here\score.py" $R "$Work\meeting-truth.json" $offset | Add-Content "$R\report.txt"
  Get-Content "$R\report.txt" | Select-String 'recall|cpu |final lines|follows|back on the default|call.s output|exited early|panicked' | ForEach-Object { "[$Case-$Build] $_" } | Tee-Object -Append "$Work\summary.txt"
  UiReport $Case $Build $R $launched
  Roles $speakers $second
}

function Both($Case, $Secs, [scriptblock]$Timeline, [switch]$Voice) {
  if ($Cases.Count -and ($Cases -notcontains $Case)) { return }
  $order = if ($script:flip) { @('head', 'base') } else { @('base', 'head') }
  $script:flip = -not $script:flip
  foreach ($b in $order) {
    $bin = if ($b -eq 'head') { $env:BS_BIN_HEAD } else { $env:BS_BIN_BASE }
    if (-not $bin) { continue }
    Meeting $Case $b $bin $Secs $Timeline -Voice:$Voice
  }
}



# ---- builder CK: NVDA on the output a call is followed to (appended to BS/CD's rig preamble) ----
# The call plays on the communications output (VoiceMeeter) while the speakers stay the default,
# so Cap follows the call there. NVDA talks through its controller client every 2.5 s, either on
# that same output (shared) or on the default (apart). Reader words and call recall are counted
# in the meeting's computer audio, base vs head. $env:CK_CASES picks the cases.
$CkCases = if ($env:CK_CASES) { $env:CK_CASES -split ' ' } else { @('nvda-shared', 'nvda-apart', 'nosr-comms') }
$secondId = $second.ID
function NvdaConfig($dir, $device) {
  New-Item -ItemType Directory -Force $dir | Out-Null
  $speech = "[speech]`r`n`tsynth = espeak`r`n"
  $audio = ''
  if ($device) {
    $speech += "`toutputDevice = $($second.Name)`r`n"
    $audio = "[audio]`r`n`toutputDevice = $device`r`n"
  }
  "[general]`r`n`tshowWelcomeDialogAtStartup = False`r`n$speech$audio" | Set-Content -Encoding ascii "$dir\nvda.ini"
}
NvdaConfig "$Work\nvda-shared" $secondId
NvdaConfig "$Work\nvda-apart" $null
function NvdaOn($cfg) { Start-Process $env:CD_NVDA -ArgumentList '-c', $cfg; Start-Sleep -Seconds 12 }
function NvdaOff { Start-Process -Wait $env:CD_NVDA -ArgumentList '-q' -ErrorAction SilentlyContinue; Start-Sleep -Seconds 3; Stop-Process -Name nvda -Force -ErrorAction SilentlyContinue }
function NvdaTalk($R, $secs) {
  Mark $R "nvda talks $secs s"
  $job = Start-Job -ArgumentList $env:CD_NVDA_CLIENT, $secs -ScriptBlock {
    param($dll, $secs)
    Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class CkNvda {
  [DllImport(@"$dll", CharSet = CharSet.Unicode)] public static extern int nvdaController_speakText(string text);
}
"@
    $end = (Get-Date).AddSeconds($secs)
    while ((Get-Date) -lt $end) { [void][CkNvda]::nvdaController_speakText("the screen reader reads this line aloud"); Start-Sleep -Milliseconds 2500 }
  }
  $script:talkers += @(@{ Job = $job; Np = $null })
}
function Sessions($R) {
  $script:probe = Start-Job -ArgumentList "$Here\sessprobe.ps1", "$R\sessions.txt" -ScriptBlock {
    param($probe, $out)
    & $probe -Seconds 20 -Out $out | Out-Null
  }
}
$script:talkers = @()
$script:later = @()
function Later($R, $secs, $what, [scriptblock]$act, $arg) {
  $script:later += Start-Job -ArgumentList $secs, $what, "$R\timeline.txt", $act.ToString(), $arg -ScriptBlock {
    param($secs, $what, $timeline, $act, $arg)
    Start-Sleep -Seconds $secs
    try { & ([scriptblock]::Create($act)) $arg; $ok = 'done' } catch { $ok = "failed: $_" }
    "$([DateTimeOffset]::Now.ToUnixTimeMilliseconds()) $what ($ok)" | Add-Content $timeline
  }
}
function CkCase($Case, $Builds, $Secs, [scriptblock]$Timeline, [string]$Cfg, [hashtable]$AppEnv = @{}, [scriptblock]$Before = $null) {
  if ($CkCases -notcontains $Case) { return }
  foreach ($b in $Builds) {
    $bin = if ($b -eq 'head') { $env:BS_BIN_HEAD } elseif ($b -eq 'dbg') { $env:BS_BIN_DBG } elseif ($b -eq 'old') { $env:BS_BIN_OLD } else { $env:BS_BIN_BASE }
    if (-not $bin) { "[$Case-$b] skipped: no $b build in this run"; continue }
    if ($Cfg) { NvdaOn $Cfg }
    foreach ($k in $AppEnv.Keys) { Set-Item "Env:\$k" $AppEnv[$k] }
    if ($Before) { & $Before }
    Meeting $Case $b $bin $Secs $Timeline
    foreach ($k in $AppEnv.Keys) { Remove-Item "Env:\$k" -ErrorAction SilentlyContinue }
    foreach ($j in $script:later) { Wait-Job $j -Timeout 60 | Out-Null; Receive-Job $j -ErrorAction SilentlyContinue | Out-Null; Remove-Job $j -Force -ErrorAction SilentlyContinue }
    $script:later = @()
    if ($secondEndpoint) { Enable-PnpDevice -InstanceId $secondEndpoint.InstanceId -Confirm:$false -ErrorAction SilentlyContinue; & pnputil /enable-device "$($secondEndpoint.InstanceId)" | Out-Null; Start-Sleep -Seconds 3 }
    Remove-Item "$Work\remote.flag" -ErrorAction SilentlyContinue
    Roles $speakers $second
    foreach ($t in $script:talkers) { Stop-Job $t.Job -ErrorAction SilentlyContinue; Remove-Job $t.Job -Force -ErrorAction SilentlyContinue }
    $script:talkers = @()
    if ($script:probe) { Wait-Job $script:probe -Timeout 30 | Out-Null; Remove-Job $script:probe -Force -ErrorAction SilentlyContinue; $script:probe = $null }
    if ($script:churn) { Wait-Job $script:churn -Timeout 30 | Out-Null; Remove-Job $script:churn -Force -ErrorAction SilentlyContinue; $script:churn = $null }
    if ($Cfg) { NvdaOff }
    $R = "$Work\$Case-$b"
    & $py "$Here\nwords.py" $R | Tee-Object -Append "$R\report.txt" | ForEach-Object { "[$Case-$b] $_" } | Tee-Object -Append "$Work\summary.txt"
    & $py "$Here\tone440.py" $R | ForEach-Object { "[$Case-$b] $_" } | Tee-Object -Append "$Work\summary.txt"
    & $py "$Here\captsys.py" $R | ForEach-Object { "[$Case-$b] $_" } | Tee-Object -Append "$Work\summary.txt"
    & $py "$Here\tonems.py" $R | ForEach-Object { "[$Case-$b] $_" } | Tee-Object -Append "$Work\summary.txt"
    Select-String -Path "$R\app.log" -Pattern 'call output looks' | Select-Object -Last 4 | ForEach-Object { "[$Case-$b] looks: $($_.Line.Substring([Math]::Max(0, $_.Line.Length - 160)))" } | Tee-Object -Append "$Work\summary.txt"
    if (Test-Path "$R\sessions.txt") { Get-Content "$R\sessions.txt" | ForEach-Object { "[$Case-$b] heard: $_" } | Tee-Object -Append "$Work\summary.txt" }
    $switches = (Select-String -Path "$R\app.log" -Pattern 'only the call is read|left out of computer audio|default output is read as before|read as before|follows the call' | Measure-Object).Count
    "[$Case-$b] loopback switch log lines: $switches" | Tee-Object -Append "$Work\summary.txt"
    NoticeReport $Case $b $R
    if ($Case -like 'mic-later*') { & $py "$Here\micwin.py" $R | ForEach-Object { "[$Case-$b] $_" } | Tee-Object -Append "$Work\summary.txt" }
    if ($Case -like 'dbg-nomic*' -or $Case -like 'dbg-follow*') {
      $docs = @(Get-ChildItem "$R\data\documents" -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '.*' } | ForEach-Object { $_.Name })
      "[$Case-$b] library entries left: $($docs.Count) ($($docs -join ', '))" | Tee-Object -Append "$Work\summary.txt"
      if (Test-Path "$R\usage.txt") { "[$Case-$b] app threads over time: $((Get-Content "$R\usage.txt" | ForEach-Object { ($_ -split ' ')[3] }) -join ' ')" | Tee-Object -Append "$Work\summary.txt" }
      if (Test-Path "$R\summary.json") { "[$Case-$b] system health at stop: $((Get-Content "$R\summary.json" -Raw | ConvertFrom-Json).beforeStop.active.system.health)" | Tee-Object -Append "$Work\summary.txt" }
    }
    Select-String -Path "$R\app.log" -Pattern 'screen reader|follows the call|only the call|another output|remote desktop|stayed silent|default output|restart|panicked|watch stops|stops first|did not open|audio opened|open is held|still opening|could not open|no microphone|did not start|no longer held|the open is held' | Select-Object -First 14 | ForEach-Object { "[$Case-$b] log: $($_.Line.Substring(0, [Math]::Min(220, $_.Line.Length)))" } | Tee-Object -Append "$Work\summary.txt"
  }
}
"second output: $($second.Name) id $secondId" | Tee-Object -Append "$Work\summary.txt"
# Builder CK round 3: music (a 440 Hz tone) on the second output while the call, or other sound with
# no call, plays on the default output.
ffmpeg -v error -y -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=90" -ac 2 -c:a pcm_s16le "$Work\music.wav"
ffmpeg -v error -y -i "$Fix\others.opus" -ac 2 -ar 48000 -c:a pcm_s16le "$Work\othersonly.wav"
$speakersPart = ($speakers.Name -split ' \(')[0]
ffmpeg -v error -y -f lavfi -i "sine=frequency=440:sample_rate=48000:duration=6" -ac 2 -c:a pcm_s16le "$Work\music6.wav"
# Music on the second output for 6 s, then 6 s of nothing, 10 times (2 min): the other output
# starts and stops playing while the meeting records.
function Churn($R) {
  $script:churn = Start-Job -ArgumentList $py, "$Here\duplex.py", "$Work\music6.wav", $secondPart, "$R\timeline.txt" -ScriptBlock {
    param($py, $duplex, $wav, $part, $timeline)
    for ($i = 1; $i -le 10; $i++) {
      "$([DateTimeOffset]::Now.ToUnixTimeMilliseconds()) music on $i" | Add-Content $timeline
      & $py $duplex $wav $part 1 --no-mic | Out-Null
      "$([DateTimeOffset]::Now.ToUnixTimeMilliseconds()) music off $i" | Add-Content $timeline
      Start-Sleep -Seconds 6
    }
  }
}
$rounds = if ($env:CK_ROUNDS) { [int]$env:CK_ROUNDS } else { 2 }
foreach ($round in 1..$rounds) {
  # NVDA and the call on the default output, music on the second output: base records the
  # music too, head only the call.
  CkCase 'nvda-music-call' @('base', 'head') 60 { param($R) Browser $R $chrome 'sink=default'; Native $R "$Work\music.wav" $secondPart 1 -NoMic; NvdaTalk $R 45 } "$Work\nvda-apart"
  # The same with no call app (sound with no microphone on the default output): head reads the
  # default output as Cap does without the exclusion.
  CkCase 'nvda-music-nocall' @('base', 'head') 60 { param($R) Mark $R 'call plays (none)'; Native $R "$Work\othersonly.wav" $speakersPart 1 -NoMic; Native $R "$Work\music.wav" $secondPart 1 -NoMic; NvdaTalk $R 45 } "$Work\nvda-apart"
  # The second output starts and stops 10 times with NVDA and the call on the default output.
  CkCase 'nvda-music-churn' @('base', 'head') 150 { param($R) Browser $R $chrome 'sink=default'; Churn $R; NvdaTalk $R 140 } "$Work\nvda-apart"
  # The same without a reader.
  CkCase 'nosr-music-churn' @('base', 'head') 150 { param($R) Browser $R $chrome 'sink=default'; Churn $R } ''
  # Builder CK round 5: NVDA and the call on the default output, and a 440 Hz tone from the same
  # browser page (the call's own audio service) on the second output. Base reads the call's
  # process tree on every output and records the tone; head reads the default output as main.
  CkCase 'nvda-tab-elsewhere' @('base', 'head') 60 { param($R) Browser $R $chrome "sink=default&tone=$([uri]::EscapeDataString($secondPart))"; NvdaTalk $R 45 } "$Work\nvda-apart"
  # The same without a reader: the default output on both.
  CkCase 'nosr-tab-elsewhere' @('base', 'head') 60 { param($R) Browser $R $chrome "sink=default&tone=$([uri]::EscapeDataString($secondPart))" } ''
  # Builder CK round 6, device changes mid-meeting (base main vs head). NVDA and the call on the
  # default output, the default output switched to the second output at 25 s.
  CkCase 'nvda-default-switch' @('base', 'head') 70 { param($R) Browser $R $chrome 'sink=default'; Later $R 25 'default output switched to the second output' { Import-Module AudioDeviceCmdlets; Set-AudioDevice -ID $args[0] -DefaultOnly | Out-Null } $second.ID; NvdaTalk $R 60 } "$Work\nvda-apart"
  # NVDA and the call on the default output (the second output made default first), that device
  # removed at 25 s.
  CkCase 'nvda-default-removed' @('base', 'head') 70 { param($R) Browser $R $chrome 'sink=default'; Later $R 25 'default output removed' { $id = $args[0]; try { Disable-PnpDevice -InstanceId $id -Confirm:$false -ErrorAction Stop } catch { & pnputil /disable-device "$id" | Out-Null; if ($LASTEXITCODE) { throw "pnputil $LASTEXITCODE" } } } $secondEndpoint.InstanceId; NvdaTalk $R 60 } "$Work\nvda-apart" @{} { Roles $second $second }
  # NVDA on the default output, the call followed to the second output, that device removed at 25 s.
  CkCase 'nvda-followed-removed' @('base', 'head') 70 { param($R) Browser $R $chrome 'sink=communications'; Later $R 25 'followed output removed' { $id = $args[0]; try { Disable-PnpDevice -InstanceId $id -Confirm:$false -ErrorAction Stop } catch { & pnputil /disable-device "$id" | Out-Null; if ($LASTEXITCODE) { throw "pnputil $LASTEXITCODE" } } } $secondEndpoint.InstanceId; NvdaTalk $R 60 } "$Work\nvda-apart"
  # No reader, the call followed to the second output, that device removed at 25 s.
  CkCase 'nosr-followed-removed' @('base', 'head') 70 { param($R) Browser $R $chrome 'sink=communications'; Later $R 25 'followed output removed' { $id = $args[0]; try { Disable-PnpDevice -InstanceId $id -Confirm:$false -ErrorAction Stop } catch { & pnputil /disable-device "$id" | Out-Null; if ($LASTEXITCODE) { throw "pnputil $LASTEXITCODE" } } } $secondEndpoint.InstanceId } ''
  # Test hooks on a debug build of head (base main ignores them). The reader loopback refused:
  CkCase 'dbg-refuse' @('base', 'dbg') 60 { param($R) Browser $R $chrome 'sink=default'; NvdaTalk $R 50 } "$Work\nvda-apart" @{ CAP_GPUI_TEST_READER_EXCLUDE_FAIL = '1' }
  # The reader-free loopback delivering only silence:
  CkCase 'dbg-zeros' @('base', 'dbg') 60 { param($R) Browser $R $chrome 'sink=default'; NvdaTalk $R 50 } "$Work\nvda-apart" @{ CAP_GPUI_TEST_READER_FREE_ZEROS = '1' }
  # A remote desktop session from 20 s to 40 s (the flag file), NVDA and the call on the default:
  CkCase 'dbg-flip' @('base', 'dbg') 70 { param($R) Browser $R $chrome 'sink=default'; Later $R 20 'remote session begins' { New-Item -ItemType File -Force $args[0] | Out-Null } "$Work\remote.flag"; Later $R 40 'remote session ends' { Remove-Item -Force $args[0] } "$Work\remote.flag"; NvdaTalk $R 60 } "$Work\nvda-apart" @{ CAP_GPUI_TEST_REMOTE_SESSION = "$Work\remote.flag" }
  # Builder CK round 7: the tone from the call's own page starts on the second output 20 s into the
  # call while NVDA runs: how long it is recorded before it is left out (tonems.py).
  # As nvda-tab-starts-mid without a screen reader: what happens when the call's own audio ends and
  # only its tab's tone plays on the other output.
  CkCase 'nosr-tab-starts-mid' @('base', 'head') 70 { param($R) Browser $R $chrome "sink=default&tone=$([uri]::EscapeDataString($secondPart))&toneat=20" } ''
  CkCase 'nvda-tab-starts-mid' @('base', 'old', 'head') 70 { param($R) Browser $R $chrome "sink=default&tone=$([uri]::EscapeDataString($secondPart))&toneat=20"; NvdaTalk $R 60 } "$Work\nvda-apart"
  # Reverse case: NVDA and the call both on the followed second output (call-only there), and a
  # tone from the call's own page starting on the default output (the speakers) 20 s in.
  CkCase 'nvda-followed-tab-default' @('base', 'head') 70 { param($R) Browser $R $chrome 'sink=communications&tone=Virtual%20Cable&toneat=20'; Sessions $R; NvdaTalk $R 60 } "$Work\nvda-shared"
  # One output (the second disabled first), no reader: what the call output watch costs on the
  # common laptop.
  CkCase 'nosr-one-output' @('head') 130 { param($R) Browser $R $chrome 'sink=default' } '' @{} { Disable-PnpDevice -InstanceId $secondEndpoint.InstanceId -Confirm:$false -ErrorAction SilentlyContinue; & pnputil /disable-device "$($secondEndpoint.InstanceId)" | Out-Null; Start-Sleep -Seconds 3 }
  # No reader: as before on both.
  CkCase 'nosr-music-call' @('base', 'head') 60 { param($R) Browser $R $chrome 'sink=default'; Native $R "$Work\music.wav" $secondPart 1 -NoMic } ''
  # NVDA on the call's output: base records NVDA with the call, head only the call.
  CkCase 'nvda-shared' @('base', 'head') 60 { param($R) Browser $R $chrome 'sink=communications'; Sessions $R; NvdaTalk $R 45 } "$Work\nvda-shared"
  # NVDA on the default output, the call followed elsewhere: as before on both.
  CkCase 'nvda-apart' @('base', 'head') 60 { param($R) Browser $R $chrome 'sink=communications'; Sessions $R; NvdaTalk $R 45 } "$Work\nvda-apart"
  # No reader, the call followed: as before on both.
  CkCase 'nosr-comms' @('base', 'head') 60 { param($R) Browser $R $chrome 'sink=communications' } ''
  # Fix D: an ordinary console start, main (base) vs head in turn, three times each: how long the
  # app's UI thread took to reply around the start, and launch to recording.
  foreach ($n in 1, 2, 3) {
    CkCase "open-start-$n" $(if ($n % 2) { @('base', 'head') } else { @('head', 'base') }) 15 { param($R) Native $R "$Work\others.wav" $speakersPart 1 -NoMic } ''
  }
  # Fix D, test hook (head only): the first open of the default output held 9 s (it times out at
  # 5 s and is kept when it finishes), held for good (another open starts once it has been held
  # 10 s), and held for good with the meeting stopped while it is held. The Notes window is open
  # on the meeting; its notice is read through UI Automation.
  CkCase 'dbg-open-slow' @('head') 40 { param($R) Native $R "$Work\others.wav" $speakersPart 1 -NoMic; NoticeWatch $R 30 } '' @{ CAP_GPUI_TEST_AUDIO_OPEN_HOLD = '9000'; CAP_GPUI_DOCS_OPEN = 'live' }
  CkCase 'dbg-open-never' @('head') 50 { param($R) Native $R "$Work\others.wav" $speakersPart 1 -NoMic; NoticeWatch $R 46 } '' @{ CAP_GPUI_TEST_AUDIO_OPEN_HOLD = 'never'; CAP_GPUI_DOCS_OPEN = 'live' }
  # D2, test hooks (head only): no microphone with the computer audio's first open held for good
  # (refused like main: no note left) or held 3 s (starts normally); and the call followed to the
  # second output whose open is held for good (the default output is read, the notice shows, held
  # opens stop at three).
  CkCase 'dbg-nomic-never' @('head') 25 { param($R) Native $R "$Work\others.wav" $speakersPart 1 -NoMic } '' @{ CAP_GPUI_TEST_NO_MIC = '1'; CAP_GPUI_TEST_AUDIO_OPEN_HOLD = 'never' }
  CkCase 'dbg-nomic-slow' @('head') 25 { param($R) Native $R "$Work\others.wav" $speakersPart 1 -NoMic } '' @{ CAP_GPUI_TEST_NO_MIC = '1'; CAP_GPUI_TEST_AUDIO_OPEN_HOLD = '3000' }
  CkCase 'dbg-follow-never' @('head') 110 { param($R) Browser $R $chrome 'sink=communications'; NoticeWatch $R 100 } '' @{ CAP_GPUI_TEST_FOLLOW_OPEN_HOLD = 'never'; CAP_GPUI_DOCS_OPEN = 'live' }
  # Tuning risk: the call app plays from the start, unchanged, and opens the microphone 20 s in. On
  # the default output and on the second output (the follow case); main (base), the untuned head
  # (old) and the tuned head (head).
  CkCase 'mic-later-default' @('base', 'old', 'head') 60 { param($R) Native $R "$Work\others.wav" $speakersPart 1 -IsCall -MicAfter 20 } ''
  CkCase 'mic-later-second' @('base', 'old', 'head') 60 { param($R) Native $R "$Work\others.wav" $secondPart 1 -IsCall -MicAfter 20 } ''
  CkCase 'dbg-open-never-stop' @('head') 15 { param($R) Native $R "$Work\others.wav" $speakersPart 1 -NoMic; NoticeWatch $R 14 } '' @{ CAP_GPUI_TEST_AUDIO_OPEN_HOLD = 'never'; CAP_GPUI_DOCS_OPEN = 'live' }
  Get-ChildItem $Work -Directory | Where-Object { $_.Name -match '^(nvda-shared|nvda-apart|nosr-comms|nvda-music-call|nvda-music-nocall|nosr-music-call|nvda-music-churn|nosr-music-churn|nvda-tab-elsewhere|nosr-tab-elsewhere|nvda-tab-starts-mid|nvda-followed-tab-default|nosr-one-output|nvda-default-switch|nvda-default-removed|nvda-followed-removed|nosr-followed-removed|dbg-refuse|dbg-zeros|dbg-flip)-(base|head|dbg|old)$' } | ForEach-Object { Rename-Item $_.FullName "$($_.FullName)-r$round" }
}

# ---- builder CK: when the call output watch exists (lifecycle rows) ------------------------------
# The app in one state for 60 s, base vs head: CPU over those 60 s and the names of its threads (a
# full dump read by cdb), so "cap-meeting-call-output" (and every cap-meeting-* thread) can be seen
# or not. States: idle (Notes on, its window open, no meeting), studio / instant (an ordinary screen
# recording, CAP_GPUI_AUTO_RECORD), tray (the tray on, every window closed).
$procdump = "$Work\procdump64.exe"
if (-not (Test-Path $procdump)) { try { Invoke-WebRequest -UseBasicParsing 'https://live.sysinternals.com/procdump64.exe' -OutFile $procdump } catch { "procdump: $_" | Add-Content "$Work\summary.txt" } }
$cdb = @("${env:ProgramFiles(x86)}\Windows Kits\10\Debuggers\x64\cdb.exe", "$env:ProgramFiles\Windows Kits\10\Debuggers\x64\cdb.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
function Lifecycle($Case, $Build, $Bin, $State) {
  $R = "$Work\$Case-$Build"
  New-Item -ItemType Directory -Force "$R\data\meetings", "$R\logs" | Out-Null
  '{"enabled": true, "setupCompleted": true, "transcription": {"engine": "local", "live": true}}' | Set-Content -Encoding ascii "$R\data\meetings\settings.json"
  "{`"general_settings`":{`"hasCompletedOnboarding`":true,`"hasCompletedStartup`":true,`"enableNotifications`":false,`"enableTelemetry`":false,`"recordingCountdown`":0,`"serverUrl`":`"http://127.0.0.1:8899`"},`"auth`":{`"secret`":{`"api_key`":`"ci-test-key`"},`"user_id`":`"citestuser0001`",`"plan`":{`"upgraded`":true,`"manual`":false,`"last_checked`":$([DateTimeOffset]::Now.ToUnixTimeSeconds())},`"organizations`":[]}}" | Set-Content -Encoding ascii "$R\data\store"
  $stub = Start-Process -PassThru -WindowStyle Hidden $py -ArgumentList "`"$Root\scripts\ci\meetings\stub_server.py`" 8899 `"$R\stub.jsonl`""
  $env:CAP_GPUI_APP_DATA_DIR = "$R\data"; $env:CAP_GPUI_LOG_DIR = "$R\logs"; $env:CAP_GPUI_RECORDINGS_DIR = "$R\rec"
  $env:RUST_LOG = 'warn,cap_gpui=info,cap_meetings=info,cap_meeting_platform=debug'
  foreach ($k in 'CAP_GPUI_AUTO_MEETING', 'CAP_GPUI_DOCS_OPEN', 'CAP_GPUI_AUTO_RECORD', 'CAP_GPUI_NO_TRAY') { Remove-Item "Env:\$k" -ErrorAction SilentlyContinue }
  switch ($State) {
    'idle' { $env:CAP_GPUI_DOCS_OPEN = '1'; $env:CAP_GPUI_NO_TRAY = '1' }
    'studio' { $env:CAP_GPUI_AUTO_RECORD = 'studio:90'; $env:CAP_GPUI_NO_TRAY = '1' }
    'instant' { $env:CAP_GPUI_AUTO_RECORD = 'instant:90'; $env:CAP_GPUI_NO_TRAY = '1' }
    'tray' { }
    'meeting' { $env:CAP_GPUI_AUTO_MEETING = '120'; $env:CAP_GPUI_AUTO_MEETING_LINGER = '5'; $env:CAP_GPUI_NO_TRAY = '1' }
  }
  $p = Start-Process -PassThru -FilePath $Bin -RedirectStandardOutput "$R\app.out" -RedirectStandardError "$R\app.err"
  Start-Sleep -Seconds 15
  if ($State -eq 'tray') { [void]$p.CloseMainWindow(); Start-Sleep -Seconds 5 }
  $q = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
  if (-not $q) { "[$Case-$Build] RIG BROKEN: the app is not running in state $State" | Tee-Object -Append "$Work\summary.txt"; Stop-Process -Id $stub.Id -Force -ErrorAction SilentlyContinue; return }
  $c0 = $q.CPU; $t0 = Get-Date
  Start-Sleep -Seconds 60
  $q = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
  $cpu = if ($q) { ($q.CPU - $c0) / ((Get-Date) - $t0).TotalSeconds * 100 } else { -1 }
  $windows = (Get-Process -Id $p.Id -ErrorAction SilentlyContinue).MainWindowTitle
  $names = '(no dump)'
  if ((Test-Path $procdump) -and $cdb) {
    & $procdump -accepteula -ma $p.Id "$R\cap.dmp" 2>&1 | Out-Null
    if (Test-Path "$R\cap.dmp") {
      $t = & $cdb -z "$R\cap.dmp" -c "~;q" 2>&1 | Out-String -Width 300
      $t | Set-Content "$R\threads.txt"
      $all = [regex]::Matches($t, 'Unfrozen "([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
      $names = "threads $(($t -split "`n" | Where-Object { $_ -match '^\s*[.#]?\s*\d+\s+Id:' }).Count); named cap-meeting-*: $((($all | Where-Object { $_ -like 'cap-meeting-*' }) | Sort-Object -Unique) -join ', '); call-output watch: $(($all | Where-Object { $_ -eq 'cap-meeting-call-output' }).Count)"
      Remove-Item "$R\cap.dmp" -ErrorAction SilentlyContinue
    }
  }
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Stop-Process -Id $stub.Id -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 2
  Get-Content "$R\logs\cap-gpui.log*" -ErrorAction SilentlyContinue | Set-Content "$R\app.log"
  $rec = (Select-String -Path "$R\app.log" -Pattern 'recording started|auto.record|AUTO_RECORD|Recording' -ErrorAction SilentlyContinue | Select-Object -First 1).Line
  "[$Case-$Build] state ${State}: cpu {0:F1}% of one core over 60 s; window '{1}'; {2}; first recording log line: {3}" -f $cpu, $windows, $names, $(if ($rec) { $rec.Substring(0, [Math]::Min(140, $rec.Length)) } else { '-' }) | Tee-Object -Append "$Work\summary.txt"
}
foreach ($st in 'idle', 'studio', 'instant', 'tray', 'meeting') {
  $case = "life-$st"
  if ($CkCases -notcontains $case) { continue }
  foreach ($b in 'base', 'head') {
    $bin = if ($b -eq 'head') { $env:BS_BIN_HEAD } else { $env:BS_BIN_BASE }
    if ($bin) { Lifecycle $case $b $bin $st }
  }
}
Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue
Get-Content "$Work\summary.txt"
exit 0
