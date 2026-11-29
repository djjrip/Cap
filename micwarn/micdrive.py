"""micwarn driver: false "microphone disconnected" warnings on Linux.

micdrive.py <apps-root> <harness-root> <out> <plan>
Imports the gate's drive.py helpers (Sandbox, Mock, logs, media) and runs:
  noop:<short>x60,<long>x600   nothing unplugged; Studio + Instant each
  unplug:<n>                   mic unplugged at 20 s, back at 30 s (60 s takes)
  camera:<n>                   camera-only unplug at 20 s, back at 30 s
  cpu:<n>                      idle 60 s + Studio 60 s, CPU sampled (no shots)
Env: MW_SIDES (comma list, interleaved per take), MW_MIC (label),
MW_UNPLUG / MW_REPLUG / MW_STIM (shell), MW_CAM_UNPLUG / MW_CAM_REPLUG.
"""
import json
import os
import subprocess
import sys
import threading
import time
from pathlib import Path

PLAN = sys.argv[4]
sys.argv = sys.argv[:4] + ["none"]
os.environ.setdefault("GATE_SIDES", os.environ.get("MW_SIDES", "base,main"))
sys.path.insert(0, str(Path(__file__).parent))
import drive as D  # noqa: E402

HERE = Path(__file__).parent
SIDES = os.environ["MW_SIDES"].split(",")
MIC = os.environ.get("MW_MIC")
RES = {"plan": PLAN, "mic": MIC, "sides": SIDES, "server": os.environ.get("MW_SERVER"), "takes": []}
OUT = D.OUT


def save():
    (OUT / "micwarn.json").write_text(json.dumps(RES, indent=1, default=str))


def red_pixels(png):
    """Strong red pixels (timer + banner text + crossed mic) in a screenshot."""
    try:
        raw = subprocess.run(
            ["ffmpeg", "-v", "error", "-i", str(png), "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
            capture_output=True,
            timeout=30,
        ).stdout
    except Exception:  # noqa: BLE001
        return None
    import numpy as np

    a = np.frombuffer(raw, dtype=np.uint8).reshape(-1, 3).astype(int)
    return int(((a[:, 0] > 180) & (a[:, 1] < 90) & (a[:, 2] < 90)).sum())


class Shooter:
    """A screenshot every `every` seconds while a take runs; keeps red-pixel
    counts and the frames themselves only around a warning."""

    def __init__(self, tag, every):
        self.tag, self.every, self.counts = tag, every, []
        self.stop = threading.Event()
        self.t = threading.Thread(target=self.run, daemon=True)

    def run(self):
        i = 0
        t0 = time.monotonic()
        while not self.stop.wait(self.every):
            name = f"{self.tag}-{i:03d}"
            rel = D.screenshot(name)
            if rel:
                p = OUT / rel
                self.counts.append([round(time.monotonic() - t0, 1), red_pixels(p), rel])
            i += 1

    def __enter__(self):
        self.t.start()
        return self

    def __exit__(self, *exc):
        self.stop.set()
        self.t.join(timeout=30)


def log_events(proc, t_launch):
    """Watcher and probe events with seconds since launch (log timestamps)."""
    lines = D.text(proc).splitlines()
    keep = []
    for line in lines:
        if any(
            k in line
            for k in (
                "recording microphone disconnected",
                "recording microphone reconnected",
                "reopening the recording microphone failed",
                "recording camera disconnected",
                "recording camera reconnected",
                "MICWARN",
                "Rebuilding stream",
                "Microphone stalled",
                "Recording microphone is gone",
                "Microphone stream error",
                "auto-record start requested",
                "auto-record stop requested",
            )
        ):
            keep.append(line[:400])
    return keep


HOTKEY = os.environ.get("MW_HOTKEY") == "1"
WARN = "recording microphone disconnected"
RECON = "recording microphone reconnected"


def count(proc, needle):
    return D.text(proc).count(needle)


def wait_count(proc, needle, base, timeout, t0):
    """Seconds from t0 until `needle` appears more often than `base` times."""
    deadline = time.monotonic() + max(0, timeout)
    while time.monotonic() < deadline:
        if count(proc, needle) > base:
            return round(time.monotonic() - t0, 2)
        time.sleep(0.1)
    return None


def tone(path):
    r = subprocess.run([sys.executable, str(HERE / "tone_check.py"), str(path)], capture_output=True, text=True, timeout=600)
    try:
        return json.loads(r.stdout)
    except Exception:  # noqa: BLE001
        return {"error": (r.stderr or r.stdout)[-300:]}


def take(side, kind, mode, secs, idx, shots_every=None, cpu=False):
    tag = f"{kind}-{mode}-{secs}-{side}-{idx}"
    rs = {"micName": MIC} if MIC else {}
    if os.environ.get("MW_SYSAUDIO") == "1":
        rs["systemAudio"] = True
    if HOTKEY:
        # A display start on Linux asks for a temporary shortcut first; the
        # stored target is the xmessage window, as auto-record records.
        xid = subprocess.run(["xdotool", "search", "--name", "^xmessage$"], capture_output=True, text=True).stdout.split()
        if xid:
            rs["target"] = {"variant": "window", "id": xid[0]}
    server = D.Mock(tag) if mode == "instant" else None
    sb = D.Sandbox(tag, server=server.url if server else None, store={"recording_settings": rs})
    if HOTKEY:
        # Auto-record switches to the "default" input; a hotkey start records
        # the main window's restored selection (micName) instead.
        start = "startStudioRecording" if mode == "studio" else "startInstantRecording"
        acts = ["idle"] * 3 + [start] + ["idle"] * (secs // 2 - 1) + ["stopRecording"]
        env = {"CAP_GPUI_AUTO_HOTKEY": ",".join(acts)}
    else:
        env = {"CAP_GPUI_AUTO_OVERLAY": "window", "CAP_GPUI_AUTO_WINDOW": "xmessage", "CAP_GPUI_AUTO_RECORD": f"{mode}:{secs}"}
    if kind == "camera":
        env["CAP_GPUI_AUTO_CAMERA"] = "1"
    if not MIC:
        env["CAP_GPUI_AUTO_NO_MIC"] = "1"
    env["RUST_LOG"] = "cap_gpui=info,cap_desktop_gpui=info,cap_recording=info,cap_camera=info"
    stim = subprocess.Popen(os.environ["MW_STIM"] + f" {secs + 120}", shell=True) if os.environ.get("MW_STIM") else None
    entry = {"side": side, "kind": kind, "mode": mode, "secs": secs, "idx": idx}
    proc = sb.launch(side, tag, env)
    t_launch = time.monotonic()
    shooter = Shooter(tag, shots_every) if shots_every else None
    sampler = D.Sampler(proc.pid) if cpu else None
    if shooter:
        shooter.__enter__()
    if sampler:
        sampler.__enter__()
    try:
        t_start = D.wait_log(proc, "recording started", 120)
        entry["started"] = t_start is not None
        if t_start and kind in ("unplug", "camera"):
            time.sleep(max(0, t_start + 20 - time.monotonic()))
            base_w = count(proc, WARN)
            base_r = count(proc, RECON)
            t_un = time.monotonic()
            entry["unplug"] = D.shell(os.environ.get("MW_UNPLUG" if kind == "unplug" else "MW_CAM_UNPLUG"))
            entry["t_unplug"] = round(t_un - t_start, 2)
            entry["unplug_to_warn_s"] = wait_count(proc, WARN, base_w, t_start + 30 - time.monotonic(), t_un)
            time.sleep(max(0, t_start + 30 - time.monotonic()))
            t_re = time.monotonic()
            entry["replug"] = D.shell(os.environ.get("MW_REPLUG" if kind == "unplug" else "MW_CAM_REPLUG"))
            entry["t_replug"] = round(t_re - t_start, 2)
            entry["replug_to_clear_s"] = wait_count(proc, RECON, base_r, 15, t_re)
        stop_mark = "stopRecording" if HOTKEY else "auto-record stop requested"
        t_stop = D.wait_log(proc, stop_mark, secs + 120) if t_start else None
        entry["stop_seen"] = t_stop is not None
        if sampler:
            sampler.__exit__(None, None, None)
            entry["cpu_rec"] = sampler.summary()
            sampler = None
        if mode == "studio" and t_stop:
            done = D.wait_finalized(sb, 180)
            entry["stop_to_complete_s"] = round(done - t_stop, 2) if done else None
        elif t_stop:
            time.sleep(25)
    finally:
        if shooter:
            shooter.__exit__(None, None, None)
            entry["shots"] = shooter.counts
        if sampler:
            sampler.__exit__(None, None, None)
    entry["t_start_mono"] = t_start
    entry["events"] = log_events(proc, t_launch)
    entry["warnings"] = sum("recording microphone disconnected" in e for e in entry["events"])
    entry["reconnects"] = sum("recording microphone reconnected" in e for e in entry["events"])
    entry["probe_fails"] = sum("MICWARN probe failed" in e for e in entry["events"])
    entry["log_errors"] = D.tail(proc, 12, grep=["ERROR", "panicked"])
    D.kill(proc)
    try:
        (OUT / "logs").mkdir(exist_ok=True)
        import shutil

        shutil.copy(proc.log_path, OUT / "logs" / f"{tag}.log")
    except Exception:  # noqa: BLE001
        pass
    if stim:
        D.kill(stim)
        subprocess.run("pkill -f micwarnstim || true", shell=True)
    if server:
        entry["upload"] = server.finish()
    projects = sb.projects()
    if projects:
        entry["status"] = D.meta_status(projects[0])
        entry["mic_tracks"] = {}
        for label, path in D.mic_sources(projects[0]):
            entry["mic_tracks"][label] = {"tone": tone(path), "rms_db": D.rms_per_second(path)}
        if os.environ.get("MW_SYSAUDIO") == "1":
            entry["all_audio"] = {}
            content = projects[0] / "content"
            for f in sorted(content.rglob("*")):
                if f.is_file() and f.suffix in (".m4a", ".ogg", ".mp4") and not f.name.startswith("init"):
                    entry["all_audio"][str(f.relative_to(projects[0]))] = tone(f)
    # keep only shots near a warning (and 2 baseline ones) to save space
    if entry.get("shots"):
        keep_all = entry["warnings"] > 0 or kind == "unplug"
        for i, s in enumerate(entry["shots"]):
            if not keep_all and i not in (2, len(entry["shots"]) // 2):
                try:
                    (OUT / s[2]).unlink()
                except OSError:
                    pass
                s[2] = None
    RES["takes"].append(entry)
    save()
    D.log("take", tag, "warn", entry["warnings"], "recon", entry["reconnects"], "fails", entry["probe_fails"], entry.get("status"))
    return entry


def idle_cpu(side, idx):
    sb = D.Sandbox(f"idle-{side}-{idx}", store={"recording_settings": {"micName": MIC} if MIC else {}})
    proc = sb.launch(side, "idle", {})
    time.sleep(15)
    with D.Sampler(proc.pid) as s:
        time.sleep(60)
    D.kill(proc)
    RES.setdefault("idle", []).append({"side": side, "idx": idx, "cpu": s.summary()})
    save()


def main():
    D.build_helpers()
    for part in PLAN.split(";"):
        name, _, arg = part.partition(":")
        if name == "noop":
            for spec in arg.split(","):
                n, _, secs = spec.partition("x")
                for i in range(int(n)):
                    for mode in ("studio", "instant"):
                        order = SIDES[i % len(SIDES):] + SIDES[: i % len(SIDES)]
                        for side in order:
                            take(side, "noop", mode, int(secs), i, shots_every=3 if int(secs) <= 60 else 10)
        elif name in ("unplug", "camera"):
            for i in range(int(arg)):
                for mode in ("studio", "instant"):
                    order = SIDES[i % len(SIDES):] + SIDES[: i % len(SIDES)]
                    for side in order:
                        take(side, name, mode, 60, i, shots_every=2)
        elif name == "cpu":
            for i in range(int(arg)):
                order = SIDES[i % len(SIDES):] + SIDES[: i % len(SIDES)]
                for side in order:
                    idle_cpu(side, i)
                    take(side, "cpu", "studio", 60, i, cpu=True)
    save()


if __name__ == "__main__":
    main()
