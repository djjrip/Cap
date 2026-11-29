// micprobe <record-pcm|none> <probe-pcm> <seconds> [interval-ms]
// Records from <record-pcm> through cpal ALSA (as the Cap feed does) and,
// every interval, runs the exact check MicrophoneFeed::is_connected runs for
// a software PCM: from_pcm_id(probe).supported_input_configs() is_ok ||
// supported_output_configs() is_ok. Prints one JSON line per failed probe and
// a summary with the recording stream's continuity.
use cpal::traits::{DeviceTrait, StreamTrait};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

fn dev(id: &str) -> cpal::Device {
    cpal::platform::AlsaDevice::from_pcm_id(id).into()
}

#[derive(Default)]
struct Rec {
    frames: u64,
    callbacks: u64,
    last: Option<Instant>,
    max_gap_ms: f64,
    gaps_over_50ms: u64,
    errors: Vec<String>,
}

fn esc(s: &str) -> String {
    s.replace('\\', "\\\\").replace('"', "\\\"")
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let rec_pcm = args[1].clone();
    let probe_pcm = args[2].clone();
    let secs: u64 = args[3].parse().unwrap();
    let interval = Duration::from_millis(args.get(4).map(|s| s.parse().unwrap()).unwrap_or(1000));

    let rec = Arc::new(Mutex::new(Rec::default()));
    let mut rate = 0u32;
    let mut channels = 0u16;
    let _stream = if rec_pcm != "none" {
        let d = dev(&rec_pcm);
        let cfg = d.default_input_config().expect("default_input_config");
        rate = cfg.sample_rate().0;
        channels = cfg.channels();
        let r1 = rec.clone();
        let r2 = rec.clone();
        let stream = d
            .build_input_stream_raw(
                &cfg.config(),
                cfg.sample_format(),
                move |data: &cpal::Data, _: &cpal::InputCallbackInfo| {
                    let now = Instant::now();
                    let mut r = r1.lock().unwrap();
                    r.frames += (data.len() / channels as usize) as u64;
                    r.callbacks += 1;
                    if let Some(last) = r.last {
                        let gap = now.duration_since(last).as_secs_f64() * 1000.0;
                        if gap > r.max_gap_ms {
                            r.max_gap_ms = gap;
                        }
                        if gap > 50.0 {
                            r.gaps_over_50ms += 1;
                        }
                    }
                    r.last = Some(now);
                },
                move |e| r2.lock().unwrap().errors.push(format!("{e}")),
                None,
            )
            .expect("build_input_stream");
        stream.play().expect("play");
        std::thread::sleep(Duration::from_millis(500));
        Some(stream)
    } else {
        None
    };

    let start = Instant::now();
    let frames_at_start = rec.lock().unwrap().frames;
    let mut probes = 0u64;
    let mut fails = 0u64;
    let mut slow = 0u64;
    let mut max_ms = 0f64;
    let mut kinds: std::collections::BTreeMap<String, u64> = Default::default();
    while start.elapsed() < Duration::from_secs(secs) {
        std::thread::sleep(interval);
        let t = Instant::now();
        let d = dev(&probe_pcm);
        let input = d.supported_input_configs().map(|c| c.count());
        let output = match &input {
            Ok(_) => None,
            Err(_) => Some(d.supported_output_configs().map(|c| c.count())),
        };
        drop(d);
        let ms = t.elapsed().as_secs_f64() * 1000.0;
        probes += 1;
        max_ms = max_ms.max(ms);
        if ms > 250.0 {
            slow += 1;
        }
        let ok = input.is_ok() || matches!(output, Some(Ok(_)));
        if !ok {
            fails += 1;
            let i = input.as_ref().err().map(|e| format!("{e}")).unwrap_or_default();
            let o = output
                .as_ref()
                .and_then(|o| o.as_ref().err().map(|e| format!("{e}")))
                .unwrap_or_default();
            *kinds.entry(format!("in={i} | out={o}")).or_default() += 1;
            println!(
                "{{\"fail\":true,\"t\":{:.3},\"ms\":{:.1},\"in\":\"{}\",\"out\":\"{}\"}}",
                start.elapsed().as_secs_f64(),
                ms,
                esc(&i),
                esc(&o)
            );
        }
    }
    let elapsed = start.elapsed().as_secs_f64();
    let r = rec.lock().unwrap();
    let got = (r.frames - frames_at_start) as f64;
    let expect = rate as f64 * elapsed;
    let kinds_json: Vec<String> = kinds
        .iter()
        .map(|(k, v)| format!("\"{}\":{}", esc(k), v))
        .collect();
    println!(
        "{{\"summary\":true,\"rec\":\"{}\",\"probe\":\"{}\",\"probes\":{},\"fails\":{},\"slow_probes\":{},\"max_probe_ms\":{:.1},\"kinds\":{{{}}},\"rate\":{},\"channels\":{},\"frames_ratio\":{:.4},\"max_cb_gap_ms\":{:.1},\"gaps_over_50ms\":{},\"stream_errors\":{:?}}}",
        esc(&rec_pcm),
        esc(&probe_pcm),
        probes,
        fails,
        slow,
        max_ms,
        kinds_json.join(","),
        rate,
        channels,
        if expect > 0.0 { got / expect } else { 0.0 },
        r.max_gap_ms,
        r.gaps_over_50ms,
        r.errors
    );
}
