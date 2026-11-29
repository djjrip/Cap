"""Diag: log the error of every failing software-PCM probe in is_connected."""
import pathlib
import sys

path = pathlib.Path(sys.argv[1]) / "crates/recording/src/feeds/microphone.rs"
text = path.read_text()
old = """            let device = alsa_device(name);
            device.supported_input_configs().is_ok() || device.supported_output_configs().is_ok()
"""
new = """            let device = alsa_device(name);
            let micwarn_started = std::time::Instant::now();
            let micwarn_input = device.supported_input_configs().map(|_| ());
            let micwarn_ok = micwarn_input.is_ok() || {
                let micwarn_output = device.supported_output_configs().map(|_| ());
                if let (Err(input), Err(output)) = (&micwarn_input, &micwarn_output) {
                    tracing::warn!(
                        pcm = name,
                        ms = micwarn_started.elapsed().as_millis() as u64,
                        "MICWARN probe failed: input: {input} | output: {output}"
                    );
                }
                micwarn_output.is_ok()
            };
            if std::env::var_os("MICWARN_DIAG_ALL").is_some() {
                tracing::info!(
                    pcm = name,
                    ok = micwarn_ok,
                    ms = micwarn_started.elapsed().as_millis() as u64,
                    "MICWARN probe"
                );
            }
            micwarn_ok
"""
assert text.count(old) == 1, "probe lines moved"
path.write_text(text.replace(old, new))
print("diag patched")
