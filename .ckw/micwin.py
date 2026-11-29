"""micwin.py <run dir>: the call's mic opens S s into playback. From the meeting's start (the app log's
"recording" line): when the mic opened, when Cap followed the call (and any follow before it), the
other side's audio in the 10 s after the mic opened (others.ogg, 50 ms frames above -45 dBFS) and
the system words whose lines start in that window."""
import glob
import json
import re
import subprocess
import sys
from datetime import datetime

import numpy as np

R = sys.argv[1]


def ts(line):
    m = re.match(r"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d+)Z", line)
    return datetime.fromisoformat(m.group(1) + "+00:00").timestamp() * 1000 if m else None


log = open(f"{R}/app.log", errors="replace").read().splitlines()
rec = next((ts(l) for l in log if "CAP_GPUI_AUTO_MEETING: recording" in l), None)
mic = None
for f in glob.glob(f"{R}/native-*.out"):
    for l in open(f, errors="replace"):
        m = re.match(r"mic open at (\d+)", l)
        if m:
            mic = int(m.group(1))
if rec is None or mic is None:
    print(f"micwin: recording {rec} mic {mic}: cannot place the window")
    sys.exit(0)
t_mic = (mic - rec) / 1000
follows = [(ts(l) - rec) / 1000 for l in log if "follows the call to another output" in l and ts(l)]
before = [f for f in follows if f < t_mic]
after = [f for f in follows if f >= t_mic]
pcm = subprocess.run(["ffmpeg", "-v", "error", "-i", f"{R}/audio/others.ogg", "-f", "f32le", "-ac", "1", "-ar", "16000", "-"],
                     capture_output=True).stdout
x = np.frombuffer(pcm, dtype=np.float32)
frame = 800
n = len(x) // frame
rms = np.sqrt((x[: n * frame].reshape(n, frame) ** 2).mean(axis=1) + 1e-12)
db = 20 * np.log10(rms)
a, b = int(t_mic * 20), int((t_mic + 10) * 20)
win_ms = int((db[a:b] > -45).sum() * 50)
pre_ms = int((db[max(0, a - 200):a] > -45).sum() * 50)
words = 0
try:
    s = json.load(open(f"{R}/summary.json"))
    for u in s.get("utterances") or []:
        if u.get("final") and str(u.get("source", "")).lower() == "system":
            st = (u.get("startMs") or 0) / 1000
            if t_mic <= st < t_mic + 10:
                words += len((u.get("text") or "").split())
except Exception as e:
    words = f"? ({e})"
print(f"mic opens at {t_mic:.1f} s; follows the call: "
      f"{'at ' + format(after[0] - t_mic, '.1f') + ' s after the mic' if after else 'never'}"
      f"{'; WRONG follow before the mic at ' + ', '.join(format(f, '.1f') for f in before) if before else ''}; "
      f"other side in the 10 s after: {win_ms} ms audible, {words} system words (10 s before: {pre_ms} ms)")
