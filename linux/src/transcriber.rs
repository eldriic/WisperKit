//! Transcription whisper.cpp (whisper-rs) sur un fil dédié : le modèle est chargé une fois
//! puis gardé en mémoire. Le fil reçoit des tâches et renvoie les résultats par un canal.

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, mpsc};

use whisper_rs::{FullParams, SamplingStrategy, WhisperContext, WhisperContextParameters};

use crate::text::DecodingPlan;

pub enum Job {
    Load { path: PathBuf, model_id: &'static str, use_gpu: bool },
    Transcribe { generation: u64, samples: Vec<f32>, language: String, translate: bool, cancel: Arc<AtomicBool> },
}

pub enum Outcome {
    /// `runtime` : carte graphique utilisée, ou « CPU ».
    Loaded {
        model_id: &'static str,
        result: Result<String, String>,
    },
    Transcribed {
        generation: u64,
        result: Result<String, String>,
    },
}

/// Témoin de plantage GPU : un fichier écrit avant chaque appel GPU et effacé après. S'il existe
/// encore au lancement suivant, le processus est mort dans le pilote : on repasse sur le processeur.
pub mod gpu_guard {
    use std::path::PathBuf;

    fn path() -> PathBuf {
        crate::settings::paths::data().join("gpu-in-use")
    }

    /// Vrai si le dernier usage du GPU ne s'est pas terminé. Efface le témoin.
    pub fn consume_crash() -> bool {
        std::fs::remove_file(path()).is_ok()
    }

    pub fn enter() {
        let p = path();
        let _ = std::fs::create_dir_all(p.parent().unwrap());
        let _ = std::fs::write(p, b"");
    }

    pub fn exit() {
        let _ = std::fs::remove_file(path());
    }
}

pub fn spawn(outcomes: impl Fn(Outcome) + Send + 'static) -> mpsc::Sender<Job> {
    let (tx, rx) = mpsc::channel::<Job>();
    std::thread::Builder::new()
        .name("whisper".into())
        .spawn(move || {
            whisper_rs::install_logging_hooks();
            let mut context: Option<(WhisperContext, &'static str, bool)> = None;
            for job in rx {
                match job {
                    Job::Load { path, model_id, use_gpu } => {
                        context = None;
                        let mut params = WhisperContextParameters::default();
                        params.use_gpu(use_gpu);
                        params.flash_attn(use_gpu);
                        if use_gpu {
                            gpu_guard::enter();
                        }
                        let result = WhisperContext::new_with_params(&path, params);
                        gpu_guard::exit();
                        let result = result
                            .map(|ctx| {
                                context = Some((ctx, model_id, use_gpu));
                                runtime(use_gpu)
                            })
                            .map_err(|e| e.to_string());
                        outcomes(Outcome::Loaded { model_id, result });
                    }
                    Job::Transcribe { generation, samples, language, translate, cancel } => {
                        if cancel.load(Ordering::Relaxed) {
                            continue;
                        }
                        let result = match &context {
                            None => Err("The model is not loaded yet.".to_string()),
                            Some((ctx, model_id, use_gpu)) => {
                                let turbo = crate::models::WhisperModel::named(model_id).is_turbo();
                                let plan = DecodingPlan::make(&language, translate, turbo);
                                if *use_gpu {
                                    gpu_guard::enter();
                                }
                                let r = transcribe(ctx, &samples, &plan, cancel.clone());
                                gpu_guard::exit();
                                r
                            }
                        };
                        if !cancel.load(Ordering::Relaxed) {
                            outcomes(Outcome::Transcribed { generation, result });
                        }
                    }
                }
            }
        })
        .expect("whisper thread");
    tx
}

/// Ce qui fait réellement les calculs : premier GPU Vulkan vu par ggml, sinon le processeur.
fn runtime(use_gpu: bool) -> String {
    #[cfg(feature = "vulkan")]
    if use_gpu && let Some(device) = whisper_rs::vulkan::list_devices().into_iter().next() {
        return format!("{} (Vulkan)", device.name);
    }
    let _ = use_gpu;
    "CPU".into()
}

fn transcribe(
    ctx: &WhisperContext,
    samples: &[f32],
    plan: &DecodingPlan,
    cancel: Arc<AtomicBool>,
) -> Result<String, String> {
    let mut state = ctx.create_state().map_err(|e| e.to_string())?;
    let mut params = FullParams::new(SamplingStrategy::BeamSearch { beam_size: 5, patience: -1.0 });
    let threads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).min(8);
    params.set_n_threads(threads as i32);
    params.set_translate(plan.translate_task);
    params.set_language(Some(plan.language.as_deref().unwrap_or("auto")));
    params.set_no_context(true);
    params.set_suppress_blank(true);
    params.set_print_special(false);
    params.set_print_progress(false);
    params.set_print_realtime(false);
    params.set_print_timestamps(false);
    // Annulation (Échap) : whisper.cpp interroge ce drapeau entre deux étapes de calcul.
    // (set_abort_callback_safe de whisper-rs 0.16 relit sa closure avec le mauvais type : on passe
    // directement un pointeur vers le drapeau, gardé en vie par `cancel` jusqu'à la fin de l'appel.)
    unsafe extern "C" fn should_abort(flag: *mut std::ffi::c_void) -> bool {
        unsafe { (*(flag as *const AtomicBool)).load(Ordering::Relaxed) }
    }
    unsafe {
        params.set_abort_callback(Some(should_abort));
        params.set_abort_callback_user_data(Arc::as_ptr(&cancel) as *mut std::ffi::c_void);
    }

    // Whisper travaille sur des fenêtres de 30 s ; en dessous d'une seconde il hallucine :
    // on complète par du silence.
    let mut padded;
    let data = if samples.len() < crate::audio::SAMPLE_RATE + crate::audio::SAMPLE_RATE / 4 {
        padded = samples.to_vec();
        padded.resize(crate::audio::SAMPLE_RATE + crate::audio::SAMPLE_RATE / 4, 0.0);
        &padded[..]
    } else {
        samples
    };
    state.full(params, data).map_err(|e| e.to_string())?;
    let mut parts = Vec::new();
    for segment in state.as_iter() {
        if let Ok(text) = segment.to_str_lossy() {
            parts.push(text.into_owned());
        }
    }
    drop(cancel);
    Ok(parts.join(" "))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Test d'intégration avec un vrai modèle et un enregistrement (f32 16 kHz mono brut) :
    /// `WK_MODEL=ggml-base.bin WK_AUDIO=jfk.f32 cargo test -- --ignored`.
    #[test]
    #[ignore]
    fn transcribes_a_real_recording() {
        let (Ok(model), Ok(audio)) = (std::env::var("WK_MODEL"), std::env::var("WK_AUDIO")) else {
            panic!("set WK_MODEL and WK_AUDIO");
        };
        let bytes = std::fs::read(audio).unwrap();
        let samples: Vec<f32> = bytes.chunks_exact(4).map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]])).collect();
        let use_gpu = std::env::var_os("WK_GPU").is_some();
        let (tx, rx) = mpsc::channel();
        let jobs = spawn(move |o| tx.send(o).unwrap());
        jobs.send(Job::Load { path: model.into(), model_id: "base", use_gpu }).unwrap();
        let Outcome::Loaded { result: Ok(runtime), .. } = rx.recv().unwrap() else { panic!("load failed") };
        eprintln!("runtime: {runtime}");
        for (language, translate) in [("auto", false), ("en", false)] {
            let started = std::time::Instant::now();
            jobs.send(Job::Transcribe {
                generation: 1,
                samples: samples.clone(),
                language: language.into(),
                translate,
                cancel: Arc::default(),
            })
            .unwrap();
            let Outcome::Transcribed { result, .. } = rx.recv().unwrap() else { panic!("unexpected outcome") };
            let text = result.unwrap();
            let text = crate::text::clean(&text);
            eprintln!("[{language}] {:.2}s: {text}", started.elapsed().as_secs_f64());
            assert!(text.to_lowercase().contains("ask not what your country can do for you"));
        }
    }
}
