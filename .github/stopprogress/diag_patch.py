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
                    if let Ok(spec) = std::env::var("CAP_DIAG_ENCODER_PAUSE")
                        && let Some((at, hold)) = spec.split_once(':')
                        && let (Ok(at), Ok(hold)) = (at.parse::<u64>(), hold.parse::<u64>())
                    {
                        static FIRST: std::sync::OnceLock<std::time::Instant> = std::sync::OnceLock::new();
                        static DONE: AtomicBool = AtomicBool::new(false);
                        if FIRST.get_or_init(std::time::Instant::now).elapsed() >= Duration::from_secs(at)
                            && !DONE.swap(true, Ordering::Relaxed)
                        {
                            warn!("STOPPROGRESS_DIAG encoder thread held for {hold} s");
                            std::thread::sleep(Duration::from_secs(hold));
                            warn!("STOPPROGRESS_DIAG encoder thread released");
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

# Audio-only late stop: CAP_DIAG_AUDIO_FINISH_DELAY_S holds the audio muxer's finish,
# CAP_DIAG_AUDIO_LIVE_FRAME_MS throttles the audio mux while recording (so a backlog exists at Stop) and
# CAP_DIAG_AUDIO_DRAIN_FRAME_MS throttles the drain after Stop.
core = root / "crates/recording/src/output_pipeline/core.rs"
ffm = root / "crates/recording/src/output_pipeline/ffmpeg.rs"
sub(ffm, """    fn finish(&mut self, timestamp: Duration) -> anyhow::Result<anyhow::Result<()>> {
        match self.encoder.finish_with_timestamp(timestamp) {
            Ok(result) => Ok(result.map_err(Into::into)),
            Err(FragmentedAudioFinishError::AlreadyFinished) => Ok(Ok(())),""", """    fn finish(&mut self, timestamp: Duration) -> anyhow::Result<anyhow::Result<()>> {
        if let Some(seconds) = std::env::var("CAP_DIAG_AUDIO_FINISH_DELAY_S")
            .ok()
            .and_then(|seconds| seconds.parse::<u64>().ok())
        {
            tracing::warn!("STOPPROGRESS_DIAG audio finish held for {seconds} s");
            std::thread::sleep(Duration::from_secs(seconds));
            tracing::warn!("STOPPROGRESS_DIAG audio finish released");
        }
        match self.encoder.finish_with_timestamp(timestamp) {
            Ok(result) => Ok(result.map_err(Into::into)),
            Err(FragmentedAudioFinishError::AlreadyFinished) => Ok(Ok(())),""")
sub(core, """                        while let Some(frame) = self.audio_rx.next().await {
                            #[cfg(windows)]
                            let Some(frame) = clip_to_stop_cut(stop_cut.as_ref(), frame, timestamps) else {""", """                        while let Some(frame) = self.audio_rx.next().await {
                            if let Some(ms) = std::env::var("CAP_DIAG_AUDIO_LIVE_FRAME_MS")
                                .ok()
                                .and_then(|ms| ms.parse::<u64>().ok())
                            {
                                tokio::time::sleep(Duration::from_millis(ms)).await;
                            }
                            #[cfg(windows)]
                            let Some(frame) = clip_to_stop_cut(stop_cut.as_ref(), frame, timestamps) else {""")
sub(core, """                        match next {
                            Some(frame) => match process_audio_frame(
                                AudioFrameProcessContext {
                                    audio_info: &audio_info,
                                    sample_rate,
                                    master_clock: &master_clock,
                                    muxer: &muxer,
                                    health_tx: &health_tx,
                                    shared_pause: &shared_pause,
                                    capture_time_pause: mixed_audio,""", """                        if next.is_some()
                            && let Some(ms) = std::env::var("CAP_DIAG_AUDIO_DRAIN_FRAME_MS")
                                .ok()
                                .and_then(|ms| ms.parse::<u64>().ok())
                        {
                            if drained == 0 {
                                warn!("STOPPROGRESS_DIAG audio drain throttled to one frame per {ms} ms");
                            }
                            tokio::time::sleep(Duration::from_millis(ms)).await;
                        }
                        match next {
                            Some(frame) => match process_audio_frame(
                                AudioFrameProcessContext {
                                    audio_info: &audio_info,
                                    sample_rate,
                                    master_clock: &master_clock,
                                    muxer: &muxer,
                                    health_tx: &health_tx,
                                    shared_pause: &shared_pause,
                                    capture_time_pause: mixed_audio,""")

# Cost of one folder sample, logged per sample (scratch only).
progress_rs = root / "crates/recording/src/stop_progress.rs"
if progress_rs.exists():
    sub(progress_rs, """        let folder = FolderSample::read(recording_dir);
""", """        let sample_started = Instant::now();
        let folder = FolderSample::read(recording_dir);
        tracing::warn!(
            "STOPPROGRESS_DIAG folder sample took {} us files={:?} bytes={:?}",
            sample_started.elapsed().as_micros(),
            folder.map(|folder| folder.files),
            folder.map(|folder| folder.bytes)
        );
""")

# The desktop app's log keeps warnings only from the engine, so the measurement line is raised to a warning (scratch only).
if progress_rs.exists():
    sub(progress_rs, """    tracing::info!(
        path = %recording_dir.display(),
        outcome,""", """    tracing::warn!(
        path = %recording_dir.display(),
        outcome,""")

# A segment write that does not return for a while (slow storage before the encoder thread joins).
# CAP_DIAG_WRITE_HOLD=<seconds after the first video write>:<seconds held>. On the head the hold sits inside the
# marked write; on main, which has no marker, it sits in the same call one level up.
wb = root / "crates/enc-ffmpeg/src/mux/write_behind.rs"
seg = root / "crates/enc-ffmpeg/src/mux/segmented_stream.rs"
wb.write_text(wb.read_text() + """
pub(crate) fn diag_write_hold() {
    static FIRST: std::sync::OnceLock<Instant> = std::sync::OnceLock::new();
    static DONE: AtomicBool = AtomicBool::new(false);
    let first = *FIRST.get_or_init(Instant::now);
    let Ok(spec) = std::env::var("CAP_DIAG_WRITE_HOLD") else {
        return;
    };
    let Some((at, hold)) = spec.split_once(':') else {
        return;
    };
    let (Ok(at), Ok(hold)) = (at.parse::<u64>(), hold.parse::<u64>()) else {
        return;
    };
    if first.elapsed() >= Duration::from_secs(at) && !DONE.swap(true, Ordering::Relaxed) {
        tracing::warn!("STOPPROGRESS_DIAG segment write held for {hold} s");
        std::thread::sleep(Duration::from_secs(hold));
        tracing::warn!("STOPPROGRESS_DIAG segment write released");
    }
}
""")
if "call.set(true);" in wb.read_text():
    sub(wb, """                if let Some(call) = target.storage_call() {
                    call.set(true);
                }
                let written = packet.write_interleaved(target.output_mut());""", """                if let Some(call) = target.storage_call() {
                    call.set(true);
                    diag_write_hold();
                }
                let written = packet.write_interleaved(target.output_mut());""")
else:
    sub(seg, """        let result = self.inner.write_packet(packet);
        self.failed |= result.is_err();""", """        super::write_behind::diag_write_hold();
        let result = self.inner.write_packet(packet);
        self.failed |= result.is_err();""")
