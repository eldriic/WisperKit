//! Modèles whisper.cpp (ggml) proposés dans les réglages, et leur stockage local
//! (~/.local/share/wisperkit/models). Mêmes fichiers que la version Windows.

use std::collections::HashMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Condvar, Mutex};

#[derive(Debug, PartialEq, Eq)]
pub struct WhisperModel {
    pub id: &'static str,
    pub title: &'static str,
    /// Texte anglais traduit dans l'interface (mêmes clés que macOS).
    pub detail: &'static str,
    pub size: &'static str,
    pub file_name: &'static str,
}

const BASE_URL: &str = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/";

pub const MODELS: &[WhisperModel] = &[
    WhisperModel {
        id: "large-v3-turbo-q5_0",
        title: "large-v3-turbo",
        detail: "Best accuracy / speed trade-off",
        size: "550 MB",
        file_name: "ggml-large-v3-turbo-q5_0.bin",
    },
    WhisperModel {
        id: "large-v3-q5_0",
        title: "large-v3",
        detail: "Most accurate, slower",
        size: "1.1 GB",
        file_name: "ggml-large-v3-q5_0.bin",
    },
    WhisperModel {
        id: "small",
        title: "small",
        detail: "Fast, less accurate on jargon",
        size: "470 MB",
        file_name: "ggml-small.bin",
    },
    WhisperModel {
        id: "base",
        title: "base",
        detail: "Very fast, for testing",
        size: "140 MB",
        file_name: "ggml-base.bin",
    },
];

impl WhisperModel {
    pub fn default_model() -> &'static WhisperModel {
        &MODELS[0]
    }

    pub fn named(id: &str) -> &'static WhisperModel {
        MODELS.iter().find(|m| m.id == id).unwrap_or(Self::default_model())
    }

    pub fn url(&self) -> String {
        format!("{BASE_URL}{}", self.file_name)
    }

    pub fn is_turbo(&self) -> bool {
        self.id.contains("turbo")
    }
}

type Progress = Box<dyn Fn(f64) + Send>;

/// Téléchargement partagé : plusieurs demandes du même modèle attendent le même fichier .part.
#[derive(Default)]
struct Inflight {
    done: Mutex<Option<Result<PathBuf, String>>>,
    cond: Condvar,
    listeners: Mutex<Vec<Progress>>,
}

pub struct ModelStore {
    pub directory: PathBuf,
    inflight: Mutex<HashMap<&'static str, Arc<Inflight>>>,
}

impl ModelStore {
    pub fn new(directory: PathBuf) -> Self {
        Self { directory, inflight: Mutex::new(HashMap::new()) }
    }

    pub fn default_store() -> Self {
        Self::new(crate::settings::paths::data().join("models"))
    }

    pub fn path_for(&self, model: &WhisperModel) -> PathBuf {
        self.directory.join(model.file_name)
    }

    /// Le fichier final n'existe qu'une fois le téléchargement terminé (écriture dans un .part
    /// puis renommage) : un téléchargement interrompu n'est jamais pris pour un modèle installé.
    pub fn is_installed(&self, model: &WhisperModel) -> bool {
        self.path_for(model).is_file()
    }

    pub fn remove(&self, model: &WhisperModel) -> std::io::Result<()> {
        match std::fs::remove_file(self.path_for(model)) {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e),
            _ => Ok(()),
        }
    }

    pub fn disk_usage(&self) -> u64 {
        std::fs::read_dir(&self.directory)
            .map(|dir| dir.flatten().filter_map(|e| e.metadata().ok()).map(|m| m.len()).sum())
            .unwrap_or(0)
    }

    /// Télécharge le modèle si besoin (bloquant, progression 0…1) et renvoie son chemin.
    /// Un appel pendant un téléchargement du même modèle s'y joint au lieu d'en lancer un second.
    pub fn ensure(
        &self,
        model: &'static WhisperModel,
        progress: impl Fn(f64) + Send + 'static,
    ) -> Result<PathBuf, String> {
        let target = self.path_for(model);
        if target.is_file() {
            return Ok(target);
        }
        let (job, owner) = {
            let mut map = self.inflight.lock().unwrap();
            match map.get(model.id) {
                Some(job) => (job.clone(), false),
                None => {
                    let job = Arc::new(Inflight::default());
                    map.insert(model.id, job.clone());
                    (job, true)
                }
            }
        };
        job.listeners.lock().unwrap().push(Box::new(progress));
        if owner {
            let result = download(&model.url(), &target, |f| {
                for listener in job.listeners.lock().unwrap().iter() {
                    listener(f);
                }
            })
            .map(|_| target.clone())
            .map_err(|e| e.to_string());
            self.inflight.lock().unwrap().remove(model.id);
            *job.done.lock().unwrap() = Some(result.clone());
            job.cond.notify_all();
            result
        } else {
            let mut done = job.done.lock().unwrap();
            while done.is_none() {
                done = job.cond.wait(done).unwrap();
            }
            done.clone().unwrap()
        }
    }
}

fn download(url: &str, target: &Path, progress: impl Fn(f64)) -> anyhow::Result<()> {
    std::fs::create_dir_all(target.parent().unwrap())?;
    let part = target.with_extension("bin.part");
    let result = (|| -> anyhow::Result<()> {
        let response = ureq::get(url).header("User-Agent", "WisperKit").call()?;
        let total: Option<u64> =
            response.headers().get("content-length").and_then(|v| v.to_str().ok()).and_then(|v| v.parse().ok());
        let mut reader = response.into_body().into_reader();
        let mut file = std::fs::File::create(&part)?;
        let mut buffer = vec![0u8; 1 << 16];
        let mut done: u64 = 0;
        let mut last = 0.0;
        loop {
            let read = reader.read(&mut buffer)?;
            if read == 0 {
                break;
            }
            file.write_all(&buffer[..read])?;
            done += read as u64;
            if let Some(total) = total.filter(|t| *t > 0) {
                let fraction = done as f64 / total as f64;
                if fraction - last >= 0.005 {
                    progress(fraction);
                    last = fraction;
                }
            }
        }
        file.sync_all()?;
        // Connexion coupée en cours de route : le fichier tronqué ne doit jamais devenir un modèle « installé ».
        if done == 0 || total.is_some_and(|t| t > 0 && t != done) {
            anyhow::bail!("Incomplete download ({done} of {} bytes).", total.map_or("?".into(), |t| t.to_string()));
        }
        std::fs::rename(&part, target)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = std::fs::remove_file(&part);
    }
    progress(1.0);
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn named_falls_back_to_default() {
        assert_eq!(WhisperModel::named("base").file_name, "ggml-base.bin");
        assert_eq!(WhisperModel::named("nope").id, "large-v3-turbo-q5_0");
        assert!(WhisperModel::default_model().is_turbo());
    }

    #[test]
    fn partial_file_is_not_installed() {
        let dir = std::env::temp_dir().join(format!("wk-models-{}", std::process::id()));
        let store = ModelStore::new(dir.clone());
        let model = WhisperModel::named("base");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(store.path_for(model).with_extension("bin.part"), b"x").unwrap();
        assert!(!store.is_installed(model));
        std::fs::write(store.path_for(model), b"x").unwrap();
        assert!(store.is_installed(model));
        store.remove(model).unwrap();
        assert!(!store.is_installed(model));
        std::fs::remove_dir_all(dir).ok();
    }
}
