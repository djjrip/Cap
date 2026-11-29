"""diag_patch.py <repo>: scratch-only, env-gated fault injection for the stopprogress rig. Never part of the PR.

CAP_DIAG_ENCODER_THREAD=hang:<frame> | die:<frame> | panic:<frame>
    the Windows Studio screen encoder thread never returns / returns an error / panics at that frame.
CAP_DIAG_STALL_WINDOW_S=<seconds>
    (head only) overrides the no-progress window, so healthy quiet gaps can be measured in full.
"""
import pathlib, sys

root = pathlib.Path(sys.argv[1])
m4s = root / "crates/recording/src/output_pipeline/win_fragmented_m4s.rs"
studio = root / "crates/recording/src/studio_recording.rs"


def sub(path, old, new, required=True):
    text = path.read_text()
    if old not in text:
        if required:
            raise SystemExit(f"{path.name}: {old[:70]!r} not found")
        print(f"{path.name}: skipped (not present): {old.strip()[:50]!r}")
        return
    print(f"{path.name}: replacing first of {text.count(old)}: {old.strip()[:50]!r}")
    path.write_text(text.replace(old, new, 1))


sub(m4s, """                 -> anyhow::Result<()> {
                    let encode_start = std::time::Instant::now();
""", """                 -> anyhow::Result<()> {
                    if let Ok(spec) = std::env::var("CAP_DIAG_ENCODER_THREAD")
                        && let Some((kind, frame)) = spec.split_once(':')
                        && frame.parse::<u64>().ok() == Some(*total_frames)
                    {
                        warn!("STOPPROGRESS_DIAG encoder thread {kind} at frame {}", *total_frames);
                        match kind {
                            "hang" => loop {
                                std::thread::sleep(Duration::from_secs(3600));
                            },
                            "panic" => panic!("STOPPROGRESS_DIAG encoder thread panic"),
                            _ => return Err(anyhow!("STOPPROGRESS_DIAG encoder thread died")),
                        }
                    }
                    let encode_start = std::time::Instant::now();
""")

sub(studio, """        self.stalled_for(STUDIO_FINISH_STALL).await;""", """        let window = std::env::var("CAP_DIAG_STALL_WINDOW_S")
            .ok()
            .and_then(|seconds| seconds.parse().ok())
            .map_or(STUDIO_FINISH_STALL, Duration::from_secs);
        warn!("STOPPROGRESS_DIAG stall window {window:?}");
        self.stalled_for(window).await;""", required=False)
