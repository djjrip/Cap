"""Sample-level continuity of a 440 Hz test tone in an audio file.

tone_check.py <file> [freq]
Demodulates the tone (complex mix down, 2-period boxcar), then reports
- dropouts: runs >= 2 ms where the amplitude is < 30% of the median,
- phase jumps: places where the tone's phase steps by > 0.35 rad between
  5 ms blocks (a lost or repeated chunk of k samples shifts it by 2*pi*f*k/fs),
- the slow phase drift (clock skew), which is not a discontinuity.
Prints one JSON object.
"""
import json
import subprocess
import sys

import numpy as np

FS = 48000


def main():
    path = sys.argv[1]
    f = float(sys.argv[2]) if len(sys.argv) > 2 else 440.0
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-map", "0:a:0", "-ac", "1", "-ar", str(FS), "-f", "f32le", "-"],
        capture_output=True,
        timeout=300,
    ).stdout
    x = np.frombuffer(raw, dtype=np.float32).astype(np.float64)
    out = {"file": path, "seconds": round(len(x) / FS, 3)}
    if len(x) < FS:
        out["error"] = "too short"
        print(json.dumps(out))
        return
    n = np.arange(len(x))
    z = x * np.exp(-2j * np.pi * f * n / FS)
    w = int(round(2 * FS / f))
    k = np.ones(w) / w
    zf = np.convolve(z, k, mode="same")
    amp = np.abs(zf) * 2
    med = float(np.median(amp))
    out["tone_amp_median"] = round(med, 5)
    low = amp < 0.3 * med
    # dropouts
    drops = []
    i = 0
    L = len(low)
    while i < L:
        if low[i]:
            j = i
            while j < L and low[j]:
                j += 1
            if j - i >= int(0.002 * FS):
                drops.append([round(i / FS, 3), round((j - i) / FS * 1000, 1)])
            i = j
        else:
            i += 1
    # ignore the first/last 50 ms (stream edges)
    edge = 0.05
    secs = len(x) / FS
    out["dropouts"] = [d for d in drops if 0.5 < d[0] < secs - 0.5]
    out["edge_dropouts"] = [d for d in drops if not (0.5 < d[0] < secs - 0.5)]
    # phase per 5 ms block, only where the tone is present
    B = int(0.005 * FS)
    nb = len(x) // B
    ph = np.angle(zf[: nb * B].reshape(nb, B).mean(axis=1))
    good = amp[: nb * B].reshape(nb, B).min(axis=1) > 0.6 * med
    jumps = []
    prev = None
    drift = []
    for b in range(nb):
        if not good[b]:
            prev = None
            continue
        if prev is not None:
            d = np.angle(np.exp(1j * (ph[b] - ph[prev])))
            if b == prev + 1:
                drift.append(d)
                if abs(d) > 0.35:
                    jumps.append([round(b * B / FS, 3), round(float(d), 3)])
        prev = b
    out["phase_jumps"] = [j for j in jumps if 0.5 < j[0] < secs - 0.5]
    out["edge_jumps"] = [j for j in jumps if not (0.5 < j[0] < secs - 0.5)]
    out["drift_rad_per_block_median"] = round(float(np.median(drift)), 5) if drift else None
    out["tone_present_fraction"] = round(float(good.mean()), 4)
    print(json.dumps(out))


if __name__ == "__main__":
    main()
