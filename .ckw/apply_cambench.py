"""Scratch (CI only): wire the Windows camera bench into a checkout. Usage: apply_cambench.py <repo> <bench.rs>"""
import pathlib, shutil, sys

repo, bench = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
src = repo / "apps/desktop-gpui/src"
shutil.copy(bench, src / "camera_bench_win.rs")
m = src / "main.rs"
s = m.read_text()
a = "#[cfg(target_os = \"macos\")]\nmod camera_bench;\n"
assert s.count(a) == 1
s = s.replace(a, a + "#[cfg(target_os = \"windows\")]\nmod camera_bench_win;\n")
b = "            camera_bench::run(cx);\n        }\n"
assert s.count(b) == 1
s = s.replace(b, b + "        #[cfg(target_os = \"windows\")]\n        if std::env::var(\"CAP_GPUI_AUTO_CAMERA_BENCH\").is_ok_and(|v| v == \"1\") {\n            camera_bench_win::run(cx);\n        }\n")
m.write_text(s)
print("camera bench wired")
