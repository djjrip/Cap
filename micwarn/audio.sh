#!/usr/bin/env bash
# audio.sh setup <pulseaudio|pipewire> | stim | unplug | replug | loop-setup | loop-stim
# setup: starts the sound server, a null sink "capmic" whose monitor is the
# default source (the gate's mic), writes env to $GITHUB_ENV.
# For PipeWire the default source is a remapped virtual source "capmic_src"
# (not a .monitor name), so ALSA "default" reads as a real microphone.
set -euo pipefail
state=/tmp/micwarn-capmic.id
cmd=$1
case $cmd in
  setup)
    server=$2
    if [ "$server" = pulseaudio ]; then
      sudo apt-get install -y -qq pulseaudio pulseaudio-utils libasound2-plugins alsa-utils ffmpeg stress-ng >/dev/null
      pulse_dir=$(mktemp -d)
      pulseaudio -n --daemonize=yes --exit-idle-time=-1 \
        -L "module-native-protocol-unix socket=$pulse_dir/native auth-anonymous=1" \
        -L "module-null-sink sink_name=cap_output" -L "module-always-sink"
      echo "PULSE_SERVER=unix:$pulse_dir/native" >> "$GITHUB_ENV"
      export PULSE_SERVER="unix:$pulse_dir/native"
    else
      sudo apt-get install -y -qq pipewire pipewire-pulse wireplumber pipewire-alsa pipewire-bin pulseaudio-utils libasound2-plugins alsa-utils ffmpeg stress-ng dbus-x11 >/dev/null
      export XDG_RUNTIME_DIR=/tmp/micwarn-xdg
      mkdir -p "$XDG_RUNTIME_DIR"; chmod 700 "$XDG_RUNTIME_DIR"
      dbus-daemon --session --fork --address="unix:path=$XDG_RUNTIME_DIR/bus"
      export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
      { echo "XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR"; echo "DBUS_SESSION_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS"; } >> "$GITHUB_ENV"
      nohup pipewire > /tmp/pw.log 2>&1 &
      sleep 1
      nohup wireplumber > /tmp/wp.log 2>&1 &
      nohup pipewire-pulse > /tmp/pwp.log 2>&1 &
    fi
    for _ in $(seq 60); do pactl info >/dev/null 2>&1 && break; sleep 0.25; done
    pactl info | grep -E "Server Name|Server Version|Default" || true
    pactl load-module module-null-sink sink_name=cap_output >/dev/null 2>&1 || true
    pactl set-default-sink cap_output || true
    bash "$0" replug
    aplay -L | grep -E '^(default|pulse|pipewire|jack|oss|sysdefault|hw:|plughw:)' | head -30 || true
    ;;
  replug)
    id=$(pactl load-module module-null-sink sink_name=capmic sink_properties=device.description=CapMic)
    echo "$id" > "$state"
    if [ -n "${XDG_RUNTIME_DIR:-}" ] && pactl info | grep -qi pipewire; then
      rid=$(pactl load-module module-remap-source source_name=capmic_src master=capmic.monitor source_properties=device.description=CapMicSource)
      echo "$rid" >> "$state"
      pactl set-default-source capmic_src
    else
      pactl set-default-source capmic.monitor
    fi
    echo "loaded capmic $(tr '\n' ' ' < "$state")" ;;
  unplug)
    tac "$state" | while read -r id; do pactl unload-module "$id"; done
    echo "unloaded capmic $(tr '\n' ' ' < "$state")"
    pactl list short sources ;;
  stim)
    nohup ffmpeg -nostdin -loglevel error -re -f lavfi -i "sine=f=440:d=${2:-95}" -f pulse -device capmic micwarnstim > /tmp/micwarn-stim.log 2>&1 &
    echo started ;;
  loop-setup)
    if sudo modprobe snd-aloop 2>/dev/null || { sudo apt-get install -y -qq "linux-modules-extra-$(uname -r)" >/dev/null 2>&1 && sudo modprobe snd-aloop; }; then
      sleep 1; arecord -l | grep -i loopback && echo "LOOP=1" >> "$GITHUB_ENV" || true
    else
      echo "no snd-aloop"
    fi
    sudo chmod 666 /dev/snd/* || true ;;
  loop-stim)
    nohup ffmpeg -nostdin -loglevel error -re -f lavfi -i "sine=f=440:d=${2:-95}" -ac 2 -ar 48000 -f alsa hw:Loopback,0,0 > /tmp/micwarn-loopstim.log 2>&1 &
    echo started ;;
esac
