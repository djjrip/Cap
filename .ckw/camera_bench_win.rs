//! Scratch (CI only, never shipped): `CAP_GPUI_AUTO_CAMERA_BENCH=1` on Windows.
//! The camera preview's per-frame cost: the real camera window, synthetic
//! 1280x720 frames at 30 fps handed to `CameraWindow::frame_arrived` (what
//! `deliver_camera_frame` does once the camera feed accepts a frame; the
//! runner has no camera), each frame a new image as the feed makes them, and
//! the window's `Window::draw` timed after each one.

use std::{
    sync::Arc,
    time::{Duration, Instant},
};

use gpui::App;

use crate::{
    app_windows::{self, AppWindows},
    camera_window::CameraPreviewFrame,
    draw_bench,
};

const W: usize = 1280;
const H: usize = 720;
const FPS: u64 = 30;
const WARMUP: usize = 60;
const MEASURED: usize = 600;

pub fn run(cx: &mut App) {
    app_windows::open_camera_window(cx);
    let Some(handle) = cx.global::<AppWindows>().camera else {
        eprintln!("camera-bench: camera window did not open");
        std::process::exit(1);
    };
    let sources: Vec<Vec<u8>> = (0..4u8)
        .map(|seed| {
            let mut px = vec![0u8; W * H * 4];
            for y in 0..H {
                for x in 0..W {
                    let i = (y * W + x) * 4;
                    px[i] = (x as u8).wrapping_add(seed.wrapping_mul(40));
                    px[i + 1] = (y as u8).wrapping_add(seed);
                    px[i + 2] = ((x + y) as u8).wrapping_mul(3);
                    px[i + 3] = 255;
                }
            }
            px
        })
        .collect();

    cx.spawn(async move |cx| {
        let interval = Duration::from_micros(1_000_000 / FPS);
        let mut draw_us = Vec::with_capacity(MEASURED);
        let mut delivered = 0usize;
        let mut measured_from = Instant::now();
        for index in 0..WARMUP + MEASURED {
            if index == WARMUP {
                measured_from = Instant::now();
            }
            cx.background_executor().timer(interval).await;
            let Some(rgba) =
                image::RgbaImage::from_raw(W as u32, H as u32, sources[index % 4].clone())
            else {
                continue;
            };
            let frame = CameraPreviewFrame {
                timestamp: cap_timestamp::Timestamp::Instant(Instant::now()),
                image: Arc::new(gpui::RenderImage::new(smallvec::smallvec![image::Frame::new(
                    rgba
                )])),
                dims: (W, H),
            };
            let (ok, elapsed) = cx.update(|cx| {
                let ok = handle
                    .update(cx, |view, window, cx| view.frame_arrived(frame, window, cx))
                    .is_ok();
                (ok, draw_bench::timed_draw(handle.into(), cx))
            });
            if index >= WARMUP {
                if ok {
                    delivered += 1;
                }
                if let Some(elapsed) = elapsed {
                    draw_us.push(elapsed.as_secs_f64() * 1e6);
                }
            }
        }
        let secs = measured_from.elapsed().as_secs_f64();
        if draw_us.len() < MEASURED / 2 {
            eprintln!("camera-bench: only {} of {MEASURED} draws completed", draw_us.len());
            std::process::exit(1);
        }
        let drawn = draw_us.len();
        draw_us.sort_by(|a, b| a.partial_cmp(b).expect("no NaN draw times"));
        let at = |q: f64| draw_us[((drawn as f64 * q) as usize).min(drawn - 1)];
        println!(
            "camera-bench: delivered {delivered} frames in {secs:.1} s ({:.1} fps), drawn {drawn} ({:.1} fps); draw p50 {:.0} us, p95 {:.0} us, p99 {:.0} us, max {:.0} us ({W}x{H} images at {FPS} fps)",
            delivered as f64 / secs,
            drawn as f64 / secs,
            at(0.5),
            at(0.95),
            at(0.99),
            draw_us[drawn - 1]
        );
        draw_bench::report("camera-bench", "frame draw", &mut draw_us);
        std::process::exit(0);
    })
    .detach();
}
