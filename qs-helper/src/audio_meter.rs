use crate::audio::probe_audio_state;
use serde::Serialize;
use std::collections::{HashMap, HashSet};
use std::io::{self, Read, Write};
use std::os::unix::process::CommandExt;
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

#[cfg(target_os = "linux")]
extern "C" {
    fn prctl(option: i32, arg2: usize, arg3: usize, arg4: usize, arg5: usize) -> i32;
}

#[cfg(target_os = "linux")]
const PR_SET_PDEATHSIG: i32 = 1;
#[cfg(target_os = "linux")]
const SIGKILL_NUM: usize = 9;

const SAMPLE_RATE: u32 = 4000;
const CHUNK_SAMPLES: usize = 160; // ~40ms at 4000Hz
const FRAME_MS: u64 = 40; // ~25fps
const STALE_MS: u64 = 260;
const DISCOVERY_INTERVAL_MS: u64 = 1500;

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
enum MeterKey {
    Sink(String),
    Source(String),
    Stream(i64),
}

impl MeterKey {
    fn parec_args(&self) -> Vec<String> {
        let mut args = vec![
            "--format=float32le".to_string(),
            "--channels=1".to_string(),
            format!("--rate={SAMPLE_RATE}"),
            "--latency-msec=30".to_string(),
            "--raw".to_string(),
        ];
        match self {
            MeterKey::Sink(name) => {
                args.push("-d".to_string());
                args.push(format!("{name}.monitor"));
            }
            MeterKey::Source(name) => {
                args.push("-d".to_string());
                args.push(name.clone());
            }
            MeterKey::Stream(idx) => {
                args.push(format!("--monitor-stream={idx}"));
            }
        }
        args
    }
}

struct SharedLevel {
    raw_bits: AtomicU32,
    last_ms: AtomicU64,
}

impl SharedLevel {
    fn new() -> Self {
        Self {
            raw_bits: AtomicU32::new(0.0f32.to_bits()),
            last_ms: AtomicU64::new(0),
        }
    }

    fn store(&self, level: f32, now_ms: u64) {
        self.raw_bits.store(level.to_bits(), Ordering::Relaxed);
        self.last_ms.store(now_ms, Ordering::Relaxed);
    }

    fn load_fresh(&self, now_ms: u64) -> f32 {
        let last = self.last_ms.load(Ordering::Relaxed);
        if last == 0 || now_ms.saturating_sub(last) > STALE_MS {
            return 0.0;
        }
        f32::from_bits(self.raw_bits.load(Ordering::Relaxed))
    }
}

struct MeterWorker {
    child: Child,
    shared: Arc<SharedLevel>,
    alive: Arc<AtomicBool>,
}

impl MeterWorker {
    fn spawn(key: &MeterKey, start: Instant) -> Option<Self> {
        let mut cmd = Command::new("parec");
        cmd.args(key.parec_args())
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());

        #[cfg(target_os = "linux")]
        unsafe {
            cmd.pre_exec(|| {
                prctl(PR_SET_PDEATHSIG, SIGKILL_NUM, 0, 0, 0);
                Ok(())
            });
        }

        let mut child = cmd.spawn().ok()?;
        let mut stdout = child.stdout.take()?;
        let shared = Arc::new(SharedLevel::new());
        let alive = Arc::new(AtomicBool::new(true));

        let shared_cl = Arc::clone(&shared);
        let alive_cl = Arc::clone(&alive);
        thread::spawn(move || {
            let mut buf = [0u8; CHUNK_SAMPLES * 4];
            loop {
                if !read_exact_or_partial(&mut stdout, &mut buf) {
                    break;
                }
                let mut sum_sq: f64 = 0.0;
                let mut count: usize = 0;
                for frame in buf.as_chunks::<4>().0 {
                    let s = f32::from_le_bytes(*frame);
                    if s.is_finite() {
                        let d = s as f64;
                        sum_sq += d * d;
                        count += 1;
                    }
                }
                let rms = if count > 0 {
                    (sum_sq / count as f64).sqrt() as f32
                } else {
                    0.0
                };
                let lvl = rms_to_level(rms);
                let now_ms = start.elapsed().as_millis() as u64;
                shared_cl.store(lvl, now_ms);
            }
            shared_cl.store(0.0, 0);
            alive_cl.store(false, Ordering::Relaxed);
        });

        Some(Self {
            child,
            shared,
            alive,
        })
    }

    fn is_alive(&self) -> bool {
        self.alive.load(Ordering::Relaxed)
    }
}

impl Drop for MeterWorker {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn read_exact_or_partial<R: Read>(reader: &mut R, buf: &mut [u8]) -> bool {
    let mut filled = 0;
    while filled < buf.len() {
        match reader.read(&mut buf[filled..]) {
            Ok(0) => return false,
            Ok(n) => filled += n,
            Err(ref e) if e.kind() == io::ErrorKind::Interrupted => continue,
            Err(_) => return false,
        }
    }
    true
}

pub fn rms_to_level(rms: f32) -> f32 {
    if !rms.is_finite() || rms < 0.002 {
        return 0.0;
    }
    let db = 20.0 * rms.log10();
    ((db + 42.0) / 40.0).clamp(0.0, 1.0)
}

pub fn smooth_level(prev: f32, raw: f32) -> f32 {
    let next = if raw > prev {
        prev + (raw - prev) * 0.35
    } else {
        prev * 0.88
    };
    if next < 0.01 {
        0.0
    } else {
        next.clamp(0.0, 1.0)
    }
}

fn discover_active_targets(test_source: Option<&str>) -> HashSet<MeterKey> {
    let state = probe_audio_state();
    let mut targets = HashSet::new();
    if !state.available {
        return targets;
    }
    for dev in &state.outputs {
        if !dev.mute && dev.running_state.to_uppercase() != "SUSPENDED" {
            targets.insert(MeterKey::Sink(dev.name.clone()));
        }
    }
    if let Some(target_src) = test_source {
        for dev in &state.inputs {
            if dev.name == target_src && !dev.mute {
                targets.insert(MeterKey::Source(dev.name.clone()));
            }
        }
    }
    for stream in &state.streams {
        if !stream.mute {
            targets.insert(MeterKey::Stream(stream.index));
        }
    }
    targets
}

#[derive(Serialize)]
struct MeterFrame {
    sinks: HashMap<String, f32>,
    sources: HashMap<String, f32>,
    streams: HashMap<String, f32>,
}

fn round3(v: f32) -> f32 {
    (v * 1000.0).round() / 1000.0
}

pub fn cmd_audio_meter(args: &[String]) -> i32 {
    let mut test_source: Option<String> = None;
    let mut i = 0;
    while i < args.len() {
        if args[i] == "--test-source" {
            if let Some(src) = args.get(i + 1) {
                let trimmed = src.trim();
                if !trimmed.is_empty() {
                    test_source = Some(trimmed.to_string());
                }
                i += 1;
            }
        }
        i += 1;
    }

    let start = Instant::now();
    let stop = Arc::new(AtomicBool::new(false));
    let workers: Arc<Mutex<HashMap<MeterKey, MeterWorker>>> = Arc::new(Mutex::new(HashMap::new()));

    // Discovery thread keeps parec workers synced with active unmuted devices/streams
    // without blocking the emission loop.
    let stop_disc = Arc::clone(&stop);
    let workers_disc = Arc::clone(&workers);
    thread::spawn(move || {
        while !stop_disc.load(Ordering::Relaxed) {
            let desired = discover_active_targets(test_source.as_deref());
            {
                let mut map = workers_disc.lock().unwrap();
                map.retain(|k, w| desired.contains(k) && w.is_alive());
                for key in desired {
                    if let std::collections::hash_map::Entry::Vacant(e) = map.entry(key) {
                        if let Some(w) = MeterWorker::spawn(e.key(), start) {
                            e.insert(w);
                        }
                    }
                }
            }
            let mut slept = 0u64;
            while slept < DISCOVERY_INTERVAL_MS && !stop_disc.load(Ordering::Relaxed) {
                thread::sleep(Duration::from_millis(100));
                slept += 100;
            }
        }
    });

    let mut smoothed: HashMap<MeterKey, f32> = HashMap::new();
    let mut last_had_nonzero = true;
    let stdout = io::stdout();
    let mut out = io::BufWriter::new(stdout.lock());

    loop {
        thread::sleep(Duration::from_millis(FRAME_MS));
        let now_ms = start.elapsed().as_millis() as u64;

        let snapshot: Vec<(MeterKey, f32)> = {
            let map = workers.lock().unwrap();
            map.iter()
                .map(|(k, w)| (k.clone(), w.shared.load_fresh(now_ms)))
                .collect()
        };

        let active_keys: HashSet<MeterKey> = snapshot.iter().map(|(k, _)| k.clone()).collect();
        smoothed.retain(|k, _| active_keys.contains(k));

        let mut sinks = HashMap::new();
        let mut sources = HashMap::new();
        let mut streams = HashMap::new();
        let mut any_nonzero = false;

        for (key, raw) in snapshot {
            let prev = smoothed.get(&key).copied().unwrap_or(0.0);
            let next = smooth_level(prev, raw);
            smoothed.insert(key.clone(), next);
            let v = round3(next);
            if v > 0.0 {
                any_nonzero = true;
            }
            match key {
                MeterKey::Sink(name) => {
                    sinks.insert(name, v);
                }
                MeterKey::Source(name) => {
                    sources.insert(name, v);
                }
                MeterKey::Stream(idx) => {
                    streams.insert(idx.to_string(), v);
                }
            }
        }

        if any_nonzero || last_had_nonzero {
            let frame = MeterFrame {
                sinks,
                sources,
                streams,
            };
            if let Ok(line) = serde_json::to_string(&frame) {
                if writeln!(out, "{line}").is_err() || out.flush().is_err() {
                    break;
                }
            }
            last_had_nonzero = any_nonzero;
        }
    }

    stop.store(true, Ordering::Relaxed);
    if let Ok(mut map) = workers.lock() {
        map.clear();
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_rms_to_perceptual_level() {
        assert_eq!(rms_to_level(0.0), 0.0);
        assert_eq!(rms_to_level(0.001), 0.0);
        assert_eq!(rms_to_level(f32::NAN), 0.0);
        assert!((rms_to_level(0.1) - 0.55).abs() < 0.01);
        assert!((rms_to_level(0.5) - 0.899).abs() < 0.01);
        assert_eq!(rms_to_level(1.0), 1.0);
        assert_eq!(rms_to_level(1.5), 1.0);
    }

    #[test]
    fn smooths_with_attack_and_decay() {
        let up = smooth_level(0.0, 1.0);
        assert!((up - 0.35).abs() < 1e-5);
        let down = smooth_level(0.5, 0.0);
        assert!((down - 0.44).abs() < 1e-5);
        assert_eq!(smooth_level(0.01, 0.0), 0.0);
    }
}
