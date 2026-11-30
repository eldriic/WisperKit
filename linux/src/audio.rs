//! Micro (PipeWire / PulseAudio / ALSA via leurs outils en ligne de commande, qui suivent
//! le périphérique par défaut du système), niveau sonore de la vague et petits sons.

use std::io::{Read, Write};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;

pub const SAMPLE_RATE: usize = 16_000;

/// RMS du bloc en dBFS (-140 pour un silence numérique).
pub fn decibels(chunk: &[f32]) -> f64 {
    if chunk.is_empty() {
        return -140.0;
    }
    let sum: f64 = chunk.iter().map(|s| (*s as f64) * (*s as f64)).sum();
    20.0 * (sum / chunk.len() as f64).sqrt().max(1e-7).log10()
}

/// Niveau 0…1 de la vague, adapté au micro : le 0 suit le bruit de fond et le 1 la voix la plus
/// forte récente (même algorithme que la version Windows). Gardé d'une dictée à l'autre.
pub struct LevelMeter {
    floor: f64,
    peak: f64,
    pub session_peak_db: f64,
}

impl LevelMeter {
    /// Écart minimal entre bruit de fond et pleine échelle : le souffle seul ne remplit jamais la vague.
    const MIN_SPAN: f64 = 18.0;
    const GATE: f64 = 4.0;
    const FLOOR_RISE: f64 = 0.025;
    const PEAK_FALL: f64 = 0.15;

    pub fn new() -> Self {
        Self { floor: -50.0, peak: f64::NEG_INFINITY, session_peak_db: -140.0 }
    }

    /// Un bloc de ~50 ms.
    pub fn next(&mut self, chunk: &[f32]) -> f32 {
        if chunk.is_empty() {
            return 0.0;
        }
        let db = decibels(chunk);
        self.session_peak_db = self.session_peak_db.max(db);
        self.floor = if db < self.floor { db } else { self.floor + Self::FLOOR_RISE };
        self.peak = db.max((self.peak - Self::PEAK_FALL).max(self.floor + Self::MIN_SPAN));
        let level = ((db - self.floor - Self::GATE) / (self.peak - self.floor - Self::GATE)).clamp(0.0, 1.0);
        level.powf(0.8) as f32
    }
}

struct Session {
    child: Child,
    reader: JoinHandle<()>,
}

/// Enregistreur : un processus de capture écrit du f32 16 kHz mono brut sur sa sortie standard.
pub struct Recorder {
    samples: Arc<Mutex<Vec<f32>>>,
    level: Arc<AtomicU32>,
    meter: Arc<Mutex<LevelMeter>>,
    session: Option<Session>,
    pub tool: Option<&'static str>,
}

impl Recorder {
    pub fn new() -> Self {
        Self {
            samples: Arc::default(),
            level: Arc::default(),
            meter: Arc::new(Mutex::new(LevelMeter::new())),
            session: None,
            tool: capture_tool(),
        }
    }

    /// Niveau 0…1 partagé avec l'indicateur (mis à jour toutes les 50 ms pendant l'écoute).
    pub fn level_handle(&self) -> Arc<AtomicU32> {
        self.level.clone()
    }

    pub fn session_peak_db(&self) -> f64 {
        self.meter.lock().unwrap().session_peak_db
    }

    pub fn start(&mut self) -> anyhow::Result<()> {
        self.stop();
        let tool = self
            .tool
            .ok_or_else(|| anyhow::anyhow!("No audio capture tool found (install pipewire-bin or alsa-utils)."))?;
        let rate = SAMPLE_RATE.to_string();
        let mut command = Command::new(tool);
        match tool {
            "pw-record" => command.args([
                "--raw",
                "--format",
                "f32",
                "--rate",
                &rate,
                "--channels",
                "1",
                "--latency",
                "20ms",
                "--media-category",
                "Capture",
                "--media-role",
                "Communication",
                "-P",
                "node.description=WisperKit",
                "-",
            ]),
            "parec" => command.args([
                "--raw",
                "--format=float32le",
                &format!("--rate={rate}"),
                "--channels=1",
                "--latency-msec=20",
                "--client-name=WisperKit",
            ]),
            _ => command.args(["-q", "-t", "raw", "-f", "FLOAT_LE", "-r", &rate, "-c", "1"]),
        };
        let mut child = command.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn()?;
        let mut stdout = child.stdout.take().unwrap();
        self.samples.lock().unwrap().clear();
        self.level.store(0, Ordering::Relaxed);
        self.meter.lock().unwrap().session_peak_db = -140.0;

        let (samples, level, meter) = (self.samples.clone(), self.level.clone(), self.meter.clone());
        let reader = std::thread::spawn(move || {
            let block = SAMPLE_RATE / 20 * 4; // 50 ms de f32
            let mut buffer = vec![0u8; block];
            let mut pending: Vec<u8> = Vec::new();
            loop {
                let n = match stdout.read(&mut buffer) {
                    Ok(0) | Err(_) => break,
                    Ok(n) => n,
                };
                pending.extend_from_slice(&buffer[..n]);
                let usable = pending.len() / 4 * 4;
                let chunk: Vec<f32> = pending[..usable]
                    .as_chunks::<4>()
                    .0
                    .iter()
                    .map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]]))
                    .collect();
                pending.drain(..usable);
                if chunk.is_empty() {
                    continue;
                }
                let value = meter.lock().unwrap().next(&chunk);
                level.store(value.to_bits(), Ordering::Relaxed);
                samples.lock().unwrap().extend_from_slice(&chunk);
            }
        });

        // Un outil qui échoue (pas de serveur audio, pas de micro) quitte aussitôt.
        std::thread::sleep(std::time::Duration::from_millis(30));
        if let Ok(Some(status)) = child.try_wait() {
            let _ = reader.join();
            anyhow::bail!("Microphone unavailable ({tool} exited with {status}).");
        }
        self.session = Some(Session { child, reader });
        Ok(())
    }

    /// Arrête l'enregistrement et renvoie les échantillons 16 kHz mono.
    pub fn stop(&mut self) -> Vec<f32> {
        if let Some(mut session) = self.session.take() {
            // SIGINT plutôt que SIGKILL : l'outil vide son tampon (fin de la dernière syllabe).
            unsafe {
                libc_kill(session.child.id() as i32, 2);
            }
            let deadline = std::time::Instant::now() + std::time::Duration::from_millis(400);
            while std::time::Instant::now() < deadline {
                if let Ok(Some(_)) = session.child.try_wait() {
                    break;
                }
                std::thread::sleep(std::time::Duration::from_millis(10));
            }
            let _ = session.child.kill();
            let _ = session.child.wait();
            let _ = session.reader.join();
        }
        self.level.store(0, Ordering::Relaxed);
        std::mem::take(&mut *self.samples.lock().unwrap())
    }
}

impl Drop for Recorder {
    fn drop(&mut self) {
        self.stop();
    }
}

unsafe extern "C" {
    #[link_name = "kill"]
    fn libc_kill(pid: i32, sig: i32) -> i32;
}

pub fn which(tool: &str) -> bool {
    std::env::var_os("PATH")
        .map(|paths| std::env::split_paths(&paths).any(|dir| dir.join(tool).is_file()))
        .unwrap_or(false)
}

fn capture_tool() -> Option<&'static str> {
    ["pw-record", "parec", "arecord"].into_iter().find(|t| which(t))
}

/// Petits signaux sonores synthétisés (mêmes notes que la version Windows).
pub mod sounds {
    use super::*;

    pub fn start() {
        play(&[(880.0, 70)]);
    }
    pub fn stop() {
        play(&[(660.0, 60)]);
    }
    pub fn delivered() {
        play(&[(990.0, 60), (1320.0, 90)]);
    }
    pub fn error() {
        play(&[(220.0, 160)]);
    }

    fn play(notes: &[(f64, u32)]) {
        let notes = notes.to_vec();
        std::thread::spawn(move || {
            const RATE: f64 = 44_100.0;
            let mut bytes = Vec::new();
            for (hz, ms) in notes {
                let n = (RATE * ms as f64 / 1000.0) as usize;
                for i in 0..n {
                    let env = (i as f64 / (RATE * 0.005)).min((n - i) as f64 / (RATE * 0.02)).min(1.0);
                    let s = ((2.0 * std::f64::consts::PI * hz * i as f64 / RATE).sin() * 0.18 * env) as f32;
                    bytes.extend_from_slice(&s.to_le_bytes());
                }
            }
            let mut command = if which("pw-play") {
                let mut c = Command::new("pw-play");
                c.args([
                    "--raw",
                    "--format",
                    "f32",
                    "--rate",
                    "44100",
                    "--channels",
                    "1",
                    "--media-role",
                    "Notification",
                    "-",
                ]);
                c
            } else if which("pacat") {
                let mut c = Command::new("pacat");
                c.args(["--raw", "--format=float32le", "--rate=44100", "--channels=1", "--client-name=WisperKit"]);
                c
            } else if which("aplay") {
                let mut c = Command::new("aplay");
                c.args(["-q", "-t", "raw", "-f", "FLOAT_LE", "-r", "44100", "-c", "1"]);
                c
            } else {
                return;
            };
            // Pas de sortie audio : silencieux.
            if let Ok(mut child) = command.stdin(Stdio::piped()).stdout(Stdio::null()).stderr(Stdio::null()).spawn() {
                if let Some(mut stdin) = child.stdin.take() {
                    let _ = stdin.write_all(&bytes);
                }
                let _ = child.wait();
            }
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn silence_is_flat_and_voice_moves_the_wave() {
        let mut meter = LevelMeter::new();
        let quiet = vec![0.001f32; 800];
        for _ in 0..40 {
            assert!(meter.next(&quiet) < 0.05);
        }
        let voice: Vec<f32> = (0..800).map(|i| (i as f32 * 0.3).sin() * 0.05).collect();
        assert!(meter.next(&voice) > 0.5);
    }

    #[test]
    fn decibels_of_full_scale() {
        let full = vec![1.0f32; 100];
        assert!((decibels(&full)).abs() < 1e-6);
        assert_eq!(decibels(&[]), -140.0);
    }
}
