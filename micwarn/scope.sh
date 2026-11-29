#!/usr/bin/env bash
# scope.sh: on a running sound server with NO microphone (only an output),
# what is the default source, and what do ALSA "default" / "pulse" record?
set -uo pipefail
tone_db() { # file -> dBFS and 440 Hz share
  python3 - "$1" <<'EOF'
import subprocess, sys, numpy as np
raw = subprocess.run(["ffmpeg","-v","error","-i",sys.argv[1],"-ac","1","-ar","48000","-f","f32le","-"],capture_output=True).stdout
x = np.frombuffer(raw, dtype=np.float32).astype(float)
if len(x) < 4800: print("empty"); sys.exit()
x = x[4800:]
rms = np.sqrt((x**2).mean()) + 1e-12
n = np.arange(len(x)); z = abs((x*np.exp(-2j*np.pi*440*n/48000)).mean())*2
print(f"rms {20*np.log10(rms):.1f} dBFS, 440Hz amp {z:.4f}")
EOF
}
show() {
  echo "-- $1"
  echo "default source: $(pactl get-default-source 2>&1)"
  echo "default sink:   $(pactl get-default-sink 2>&1)"
  pactl list short sources 2>&1 | sed 's/^/  source: /'
  pactl list short sinks 2>&1 | sed 's/^/  sink: /'
}
record() {
  for pcm in default pulse pipewire; do
    aplay -L 2>/dev/null | grep -qx "$pcm" || continue
    timeout 10 arecord -q -D "$pcm" -f S16_LE -r 48000 -c 2 -d 3 "/tmp/scope-$pcm.wav" 2>/tmp/scope-$pcm.err
    echo "  ALSA $pcm records: $(tone_db /tmp/scope-$pcm.wav 2>&1) $(head -c 200 /tmp/scope-$pcm.err)"
  done
}
show "server up, nothing loaded by us"
# a desktop's speakers: an output only, playing a 440 Hz tone (system sound)
pactl load-module module-null-sink sink_name=alsa_output.speakers sink_properties=device.description=Speakers >/dev/null
pactl set-default-sink alsa_output.speakers
sleep 1
show "speakers (output only) added, no microphone"
nohup ffmpeg -nostdin -loglevel error -re -f lavfi -i "sine=f=440:d=30" -f pulse -device alsa_output.speakers scopetone >/dev/null 2>&1 &
sleep 1
record
# a microphone appears (remapped source, not a monitor)
pactl load-module module-null-sink sink_name=micbus >/dev/null
rid=$(pactl load-module module-remap-source source_name=alsa_input.mic master=micbus.monitor source_properties=device.description=Mic)
sleep 1
show "microphone plugged in (no set-default by us)"
pactl unload-module "$rid"
sleep 1
show "microphone unplugged again"
pkill -f scopetone || true
