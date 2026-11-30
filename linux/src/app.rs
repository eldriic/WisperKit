//! État global de l'app (équivalent d'AppModel.swift / AppController.cs) : réglages, modèle,
//! machine à états de la dictée (repos → écoute → transcription → repos), icône, indicateur.
//! Tout vit sur le fil de l'interface GTK ; les autres fils lui écrivent par un canal.

use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, mpsc};

use gtk::glib;
use gtk::prelude::*;

use crate::audio::{self, Recorder, sounds};
use crate::hud::{Hud, Phase};
use crate::i18n::{l, lf};
use crate::insert::{self, DeliveryResult, InsertionMethod};
use crate::ipc::{Command, Reply};
use crate::log;
use crate::models::{ModelStore, WhisperModel};
use crate::settings::{Settings, TriggerMode};
use crate::transcriber::{self, Job, Outcome};
use crate::tray::{self, Badge};

pub enum Msg {
    Command(Command, Option<Reply>),
    Whisper(Outcome),
    ModelProgress(&'static str, f64),
    ModelFailed(&'static str, String),
    DownloadProgress(&'static str, f64),
    DownloadDone(&'static str, Result<(), String>),
    Delivered(DeliveryResult),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DictationState {
    Idle,
    Recording,
    Transcribing,
    Failed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ModelStatus {
    Missing,
    Downloading,
    Loading,
    Ready,
    Failed,
}

/// Dictées plus courtes ignorées (appui accidentel).
const MINIMUM_DURATION: f64 = 0.3;

pub struct App {
    pub settings: Settings,
    settings_path: std::path::PathBuf,
    pub tx: async_channel::Sender<Msg>,
    whisper: mpsc::Sender<Job>,
    pub store: Arc<ModelStore>,
    recorder: Recorder,
    pub state: DictationState,
    pub error: Option<String>,
    pub last_text: Option<String>,
    pub model_status: ModelStatus,
    pub model_progress: f64,
    pub model_error: Option<String>,
    /// Le modèle chargé utilise la carte graphique.
    pub loaded_gpu: Option<bool>,
    /// Carte graphique ou processeur réellement utilisé par le modèle chargé.
    pub runtime: Option<String>,
    /// Téléchargements lancés depuis la page Modèle (hors modèle actif).
    pub downloads: HashMap<&'static str, f64>,
    pub gpu_crashed: bool,
    generation: u64,
    cancel: Option<Arc<AtomicBool>>,
    escape: EscapeBinding,
    pub app: adw::Application,
}

type Listener = Box<dyn Fn(&Shell)>;

/// Ce qui entoure l'état : fenêtres, icône, indicateur. Séparé de `App` pour ne jamais
/// rappeler l'interface pendant qu'un emprunt mutable de l'état est actif.
pub struct Shell {
    pub app: RefCell<App>,
    pub hud: Rc<Hud>,
    tray: Option<ksni::blocking::Handle<tray::Tray>>,
    refresh_pending: Cell<bool>,
    listeners: RefCell<Vec<Listener>>,
    pub prefs: RefCell<Option<adw::PreferencesWindow>>,
}

impl App {
    pub fn active_model(&self) -> &'static WhisperModel {
        WhisperModel::named(&self.settings.model_id)
    }

    pub fn can_dictate(&self) -> bool {
        self.model_status == ModelStatus::Ready
    }

    pub fn is_busy(&self) -> bool {
        matches!(self.state, DictationState::Recording | DictationState::Transcribing)
    }

    pub fn status_line(&self) -> String {
        match self.state {
            DictationState::Recording => l("Listening…"),
            DictationState::Transcribing => l("Transcribing…"),
            DictationState::Failed => l(self.error.as_deref().unwrap_or("")),
            DictationState::Idle => match self.model_status {
                ModelStatus::Missing => l("No model"),
                ModelStatus::Downloading => lf("Downloading %d%%", &[&((self.model_progress * 100.0) as i32)]),
                ModelStatus::Loading => l("Loading model…"),
                ModelStatus::Failed => lf(
                    "Model download failed: %@ (retry from the Model tab).",
                    &[&self.model_error.as_deref().unwrap_or("")],
                ),
                ModelStatus::Ready => lf("Ready · %@", &[&self.active_model().title]),
            },
        }
    }

    fn save(&self) {
        if let Err(e) = self.settings.save(&self.settings_path) {
            log::write(&format!("enregistrement des réglages impossible : {e}"));
        }
    }

    fn insertion_method(&self) -> InsertionMethod {
        if self.settings.never_use_clipboard { InsertionMethod::Type } else { InsertionMethod::Paste }
    }
}

impl Shell {
    pub fn new(app: adw::Application) -> Rc<Self> {
        let settings_path = Settings::default_path();
        let mut settings = Settings::load(&settings_path);
        crate::i18n::set_language(&settings.interface_language);

        let mut gpu_crashed = false;
        if transcriber::gpu_guard::consume_crash() && settings.use_gpu {
            gpu_crashed = true;
            settings.use_gpu = false;
            log::write("plantage pendant l'usage du GPU au lancement précédent : passage au processeur");
        }

        let (tx, rx) = async_channel::unbounded::<Msg>();
        let whisper = {
            let tx = tx.clone();
            transcriber::spawn(move |outcome| {
                let _ = tx.send_blocking(Msg::Whisper(outcome));
            })
        };
        let recorder = Recorder::new();
        let hud = Hud::new(recorder.level_handle());
        let tray = {
            let tx = tx.clone();
            tray::spawn(move |command| {
                let _ = tx.send_blocking(Msg::Command(command, None));
            })
        };
        log::write(&format!(
            "démarrage {} v{} micro={} clavier={:?} presse-papiers={:?} indicateur={} barre={}",
            std::env::current_exe().map(|p| p.display().to_string()).unwrap_or_default(),
            env!("CARGO_PKG_VERSION"),
            recorder.tool.unwrap_or("absent"),
            insert::keyboards().iter().map(|k| k.name()).collect::<Vec<_>>(),
            insert::clipboard_tool(),
            hud.is_supported(),
            tray.is_some(),
        ));

        let state = App {
            settings,
            settings_path,
            tx,
            whisper,
            store: Arc::new(ModelStore::default_store()),
            recorder,
            state: DictationState::Idle,
            error: None,
            last_text: None,
            model_status: ModelStatus::Missing,
            model_progress: 0.0,
            model_error: None,
            loaded_gpu: None,
            runtime: None,
            downloads: HashMap::new(),
            gpu_crashed,
            generation: 0,
            cancel: None,
            escape: EscapeBinding::new(),
            app,
        };
        if gpu_crashed {
            state.save();
        }
        let shell = Rc::new(Shell {
            app: RefCell::new(state),
            hud,
            tray,
            refresh_pending: Cell::new(false),
            listeners: RefCell::new(Vec::new()),
            prefs: RefCell::new(None),
        });

        let weak = Rc::downgrade(&shell);
        glib::spawn_future_local(async move {
            while let Ok(msg) = rx.recv().await {
                let Some(shell) = weak.upgrade() else { break };
                shell.handle(msg);
            }
        });
        shell.load_active_model();
        shell.refresh();
        shell
    }

    /// Rafraîchit icône, menu et réglages au prochain tour de boucle (regroupe les changements).
    pub fn refresh(self: &Rc<Self>) {
        if self.refresh_pending.replace(true) {
            return;
        }
        let this = self.clone();
        glib::idle_add_local_once(move || {
            this.refresh_pending.set(false);
            this.update_tray();
            for listener in this.listeners.borrow().iter() {
                listener(&this);
            }
        });
    }

    pub fn on_change(&self, listener: impl Fn(&Shell) + 'static) {
        self.listeners.borrow_mut().push(Box::new(listener));
    }

    pub fn clear_listeners(&self) {
        self.listeners.borrow_mut().clear();
    }

    fn update_tray(&self) {
        let Some(tray) = &self.tray else { return };
        let app = self.app.borrow();
        let recording = app.state == DictationState::Recording;
        let snapshot = tray::Snapshot {
            status: app.status_line(),
            badge: match (app.state, app.model_status) {
                (DictationState::Recording, _) => Badge::Recording,
                (DictationState::Transcribing, _) => Badge::Transcribing,
                (DictationState::Failed, _) | (_, ModelStatus::Failed) => Badge::Warning,
                (_, ModelStatus::Downloading | ModelStatus::Loading) => Badge::Busy,
                _ => Badge::None,
            },
            toggle_label: if recording { l("Stop dictation") } else { l("Start dictation") },
            toggle_enabled: app.can_dictate() || recording,
            last_label: l("Last dictation"),
            last_text: app.last_text.clone(),
            settings_label: l("Settings…"),
            quit_label: l("Quit"),
        };
        tray.update(move |t| t.snapshot = snapshot);
    }

    /// Change un réglage, l'applique et l'enregistre.
    pub fn update(self: &Rc<Self>, change: impl FnOnce(&mut Settings)) {
        let (language_changed, gpu_changed) = {
            let mut app = self.app.borrow_mut();
            let before = app.settings.clone();
            change(&mut app.settings);
            app.save();
            if !app.settings.escape_cancels {
                app.escape.set(false);
            }
            (before.interface_language != app.settings.interface_language, before.use_gpu != app.settings.use_gpu)
        };
        if language_changed {
            let language = self.app.borrow().settings.interface_language.clone();
            crate::i18n::set_language(&language);
            crate::prefs::rebuild(self);
        }
        if gpu_changed && !self.app.borrow().is_busy() {
            // Rechargement immédiat : pas besoin de relancer l'app sous Linux.
            self.load_active_model();
        }
        self.refresh();
    }

    // ---- Messages ----

    fn handle(self: &Rc<Self>, msg: Msg) {
        match msg {
            Msg::Command(command, reply) => {
                let answer = self.command(command);
                if let Some(reply) = reply {
                    let _ = reply.send(answer);
                }
            }
            Msg::Whisper(Outcome::Loaded { model_id, result }) => {
                let mut app = self.app.borrow_mut();
                if app.active_model().id != model_id {
                    return;
                }
                match result {
                    Ok(runtime) => {
                        app.model_status = ModelStatus::Ready;
                        log::write(&format!("modèle prêt : {model_id} runtime={runtime}"));
                        app.runtime = Some(runtime);
                    }
                    Err(e) => {
                        app.model_status = ModelStatus::Failed;
                        app.loaded_gpu = None;
                        log::write(&format!("échec du chargement de {model_id} : {e}"));
                        app.model_error = Some(e);
                    }
                }
                drop(app);
                self.refresh();
            }
            Msg::Whisper(Outcome::Transcribed { generation, result }) => self.finish(generation, result),
            Msg::ModelProgress(id, fraction) => {
                let mut app = self.app.borrow_mut();
                if app.active_model().id == id && app.model_status == ModelStatus::Downloading {
                    app.model_progress = fraction;
                    if fraction >= 1.0 {
                        app.model_status = ModelStatus::Loading;
                    }
                }
                drop(app);
                self.refresh();
            }
            Msg::ModelFailed(id, error) => {
                let mut app = self.app.borrow_mut();
                if app.active_model().id == id {
                    log::write(&format!("échec du modèle {id} : {error}"));
                    app.model_status = ModelStatus::Failed;
                    app.model_error = Some(error);
                }
                drop(app);
                self.refresh();
            }
            Msg::DownloadProgress(id, fraction) => {
                self.app.borrow_mut().downloads.insert(id, fraction);
                self.refresh();
            }
            Msg::DownloadDone(id, result) => {
                self.app.borrow_mut().downloads.remove(id);
                if let Err(e) = result {
                    log::write(&format!("échec du téléchargement de {id} : {e}"));
                }
                self.refresh();
            }
            Msg::Delivered(result) => {
                log::write(&format!("texte livré, résultat={result:?}"));
                let (auto_insert, sounds_on, busy) = {
                    let app = self.app.borrow();
                    (app.settings.auto_insert, app.settings.sounds, app.is_busy())
                };
                let keep = busy.then_some(Phase::Recording);
                match result {
                    DeliveryResult::ClipboardOnly if auto_insert => {
                        let missing = insert::missing_tools();
                        let message = if missing.is_empty() {
                            l("Copied · Ctrl+V to paste")
                        } else {
                            lf("Copied · install %@ to insert", &[&missing.join(", ")])
                        };
                        self.flash(&message, keep);
                    }
                    DeliveryResult::NotInserted => self.flash(&l("Couldn't insert the text"), keep),
                    _ if !busy => self.hud.hide(),
                    _ => {}
                }
                if sounds_on && result != DeliveryResult::NotInserted {
                    sounds::delivered();
                }
            }
        }
    }

    fn flash(self: &Rc<Self>, message: &str, keep: Option<Phase>) {
        if self.app.borrow().settings.show_indicator {
            self.hud.flash(message, keep);
        }
    }

    fn command(self: &Rc<Self>, command: Command) -> String {
        match command {
            Command::Toggle => self.toggle(),
            Command::Start => self.start(),
            Command::Stop => self.stop(),
            Command::Press => {
                if self.app.borrow().settings.mode == TriggerMode::Hold {
                    self.start()
                } else {
                    self.toggle()
                }
            }
            Command::Release => {
                if self.app.borrow().settings.mode == TriggerMode::Hold {
                    self.stop();
                }
            }
            Command::Cancel => self.cancel(),
            Command::Settings => crate::prefs::show(self, None),
            Command::CopyLast => {
                if let Some(text) = self.app.borrow().last_text.clone() {
                    std::thread::spawn(move || insert::set_clipboard_text(&text));
                }
            }
            Command::Status => {}
            Command::Quit => self.quit(),
        }
        let app = self.app.borrow();
        format!("{:?}: {}", app.state, app.status_line()).to_lowercase()
    }

    pub fn quit(self: &Rc<Self>) {
        self.cancel();
        self.app.borrow_mut().escape.set(false);
        transcriber::gpu_guard::exit();
        let _ = std::fs::remove_file(crate::settings::paths::socket());
        if let Some(tray) = &self.tray {
            tray.shutdown().wait();
        }
        self.app.borrow().app.quit();
    }

    // ---- Dictée ----

    pub fn toggle(self: &Rc<Self>) {
        if self.app.borrow().state == DictationState::Recording { self.stop() } else { self.start() }
    }

    pub fn start(self: &Rc<Self>) {
        let mut app = self.app.borrow_mut();
        if app.is_busy() {
            return;
        }
        if !app.can_dictate() {
            let message = app.status_line();
            drop(app);
            self.flash(&message, None);
            return;
        }
        if let Err(e) = app.recorder.start() {
            let message = e.to_string();
            log::write(&format!("micro indisponible : {message}"));
            app.error = Some(message.clone());
            app.state = DictationState::Failed;
            let sounds_on = app.settings.sounds;
            drop(app);
            if sounds_on {
                sounds::error();
            }
            self.flash(&l("No microphone available."), None);
            self.refresh();
            return;
        }
        app.state = DictationState::Recording;
        app.error = None;
        let escape = app.settings.escape_cancels;
        app.escape.set(escape);
        let (indicator, sounds_on) = (app.settings.show_indicator, app.settings.sounds);
        drop(app);
        if indicator {
            self.hud.show(Phase::Recording);
        }
        if sounds_on {
            sounds::start();
        }
        self.refresh();
    }

    /// Arrête l'écoute et lance la transcription.
    pub fn stop(self: &Rc<Self>) {
        let mut app = self.app.borrow_mut();
        if app.state != DictationState::Recording {
            return;
        }
        let samples = app.recorder.stop();
        let duration = samples.len() as f64 / audio::SAMPLE_RATE as f64;
        log::write(&format!("écoute terminée : {duration:.1} s, crête {:.0} dBFS", app.recorder.session_peak_db()));
        let sounds_on = app.settings.sounds;
        if duration < MINIMUM_DURATION {
            app.state = DictationState::Idle;
            app.escape.set(false);
            drop(app);
            self.hud.hide();
            self.refresh();
            return;
        }
        app.state = DictationState::Transcribing;
        app.generation += 1;
        let cancel = Arc::new(AtomicBool::new(false));
        app.cancel = Some(cancel.clone());
        let job = Job::Transcribe {
            generation: app.generation,
            samples,
            language: app.settings.dictation_language.clone(),
            translate: app.settings.translate_to_english,
            cancel,
        };
        let _ = app.whisper.send(job);
        let indicator = app.settings.show_indicator;
        drop(app);
        if sounds_on {
            sounds::stop();
        }
        if indicator {
            self.hud.show(Phase::Transcribing);
        }
        self.refresh();
    }

    /// Abandonne l'écoute ou la transcription sans rien insérer.
    pub fn cancel(self: &Rc<Self>) {
        let mut app = self.app.borrow_mut();
        match app.state {
            DictationState::Recording => {
                app.recorder.stop();
            }
            DictationState::Transcribing => {
                if let Some(cancel) = app.cancel.take() {
                    cancel.store(true, Ordering::Relaxed);
                }
            }
            DictationState::Failed => {}
            DictationState::Idle => return,
        }
        app.state = DictationState::Idle;
        app.escape.set(false);
        log::write("dictée annulée");
        drop(app);
        self.hud.hide();
        self.refresh();
    }

    fn finish(self: &Rc<Self>, generation: u64, result: Result<String, String>) {
        let mut app = self.app.borrow_mut();
        if generation != app.generation || app.state != DictationState::Transcribing {
            return;
        }
        app.cancel = None;
        app.escape.set(false);
        match result {
            Ok(raw) => {
                let text = crate::text::clean(&raw);
                app.state = DictationState::Idle;
                log::write(&format!("transcription : {} caractères", text.chars().count()));
                if text.is_empty() {
                    drop(app);
                    self.hud.hide();
                    self.refresh();
                    return;
                }
                app.last_text = Some(text.clone());
                let (auto, method, restore) =
                    (app.settings.auto_insert, app.insertion_method(), app.settings.restore_clipboard);
                let tx = app.tx.clone();
                drop(app);
                std::thread::spawn(move || {
                    let result = insert::deliver(&text, auto, method, restore);
                    let _ = tx.send_blocking(Msg::Delivered(result));
                });
            }
            Err(e) => {
                log::write(&format!("échec : {e}"));
                app.state = DictationState::Failed;
                app.error = Some(e.clone());
                let sounds_on = app.settings.sounds;
                drop(app);
                if sounds_on {
                    sounds::error();
                }
                self.flash(&e, None);
                // L'erreur s'affiche dans le menu jusqu'à la prochaine dictée.
                let this = self.clone();
                glib::timeout_add_seconds_local_once(6, move || {
                    let mut app = this.app.borrow_mut();
                    if app.state == DictationState::Failed {
                        app.state = DictationState::Idle;
                    }
                    drop(app);
                    this.refresh();
                });
            }
        }
        self.refresh();
    }

    // ---- Modèles ----

    pub fn load_active_model(self: &Rc<Self>) {
        let mut app = self.app.borrow_mut();
        let model = app.active_model();
        let installed = app.store.is_installed(model);
        app.model_status = if installed { ModelStatus::Loading } else { ModelStatus::Downloading };
        app.model_progress = 0.0;
        app.model_error = None;
        app.loaded_gpu = Some(app.settings.use_gpu);
        app.runtime = None;
        let (store, tx, whisper, use_gpu) =
            (app.store.clone(), app.tx.clone(), app.whisper.clone(), app.settings.use_gpu);
        drop(app);
        std::thread::spawn(move || {
            let progress_tx = tx.clone();
            let result = store.ensure(model, move |f| {
                let _ = progress_tx.send_blocking(Msg::ModelProgress(model.id, f));
            });
            match result {
                Ok(path) => {
                    let _ = tx.send_blocking(Msg::ModelProgress(model.id, 1.0));
                    let _ = whisper.send(Job::Load { path, model_id: model.id, use_gpu });
                }
                Err(e) => {
                    let _ = tx.send_blocking(Msg::ModelFailed(model.id, e));
                }
            }
        });
        self.refresh();
    }

    pub fn use_model(self: &Rc<Self>, model: &'static WhisperModel) {
        {
            let app = self.app.borrow();
            if app.settings.model_id == model.id && app.model_status != ModelStatus::Failed || app.is_busy() {
                return;
            }
        }
        self.update(|s| s.model_id = model.id.into());
        self.load_active_model();
    }

    pub fn download(self: &Rc<Self>, model: &'static WhisperModel) {
        let mut app = self.app.borrow_mut();
        if app.downloads.contains_key(model.id) {
            return;
        }
        app.downloads.insert(model.id, 0.0);
        let (store, tx) = (app.store.clone(), app.tx.clone());
        drop(app);
        std::thread::spawn(move || {
            let progress_tx = tx.clone();
            let result = store.ensure(model, move |f| {
                let _ = progress_tx.send_blocking(Msg::DownloadProgress(model.id, f));
            });
            let _ = tx.send_blocking(Msg::DownloadDone(model.id, result.map(|_| ())));
        });
        self.refresh();
    }

    pub fn delete(self: &Rc<Self>, model: &'static WhisperModel) {
        let app = self.app.borrow();
        if app.settings.model_id == model.id {
            return;
        }
        if let Err(e) = app.store.remove(model) {
            log::write(&format!("suppression de {} impossible : {e}", model.id));
        }
        drop(app);
        self.refresh();
    }
}

/// Sous Hyprland, Échap annule la dictée : un raccourci temporaire est ajouté pendant l'écoute et la
/// transcription seulement (ailleurs, `wisperkit cancel` se lie à une touche dans le compositeur).
struct EscapeBinding {
    active: bool,
    worker: Option<mpsc::Sender<bool>>,
}

impl EscapeBinding {
    fn new() -> Self {
        let available = std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some() && audio::which("hyprctl");
        let worker = available.then(|| {
            let (tx, rx) = mpsc::channel::<bool>();
            std::thread::spawn(move || {
                let exe =
                    std::env::current_exe().map(|p| p.display().to_string()).unwrap_or_else(|_| "wisperkit".into());
                for bind in rx {
                    let arg = if bind { format!(",Escape,exec,{exe} cancel") } else { ",Escape".into() };
                    let keyword = if bind { "bind" } else { "unbind" };
                    let _ = std::process::Command::new("hyprctl")
                        .args(["keyword", keyword, &arg])
                        .stdout(std::process::Stdio::null())
                        .stderr(std::process::Stdio::null())
                        .status();
                }
            });
            tx
        });
        // Ne jamais retirer un raccourci Échap que l'utilisateur aurait lui-même défini.
        let worker = worker.filter(|_| !user_binds_escape());
        Self { active: false, worker }
    }

    fn set(&mut self, active: bool) {
        if active == self.active {
            return;
        }
        if let Some(worker) = &self.worker {
            self.active = active;
            let _ = worker.send(active);
        }
    }
}

fn user_binds_escape() -> bool {
    std::process::Command::new("hyprctl")
        .args(["binds", "-j"])
        .output()
        .ok()
        .and_then(|o| serde_json::from_slice::<serde_json::Value>(&o.stdout).ok())
        .and_then(|v| v.as_array().cloned())
        .map(|binds| {
            binds.iter().any(|b| {
                b.get("key").and_then(|k| k.as_str()).is_some_and(|k| k.eq_ignore_ascii_case("escape"))
                    && b.get("modmask").and_then(|m| m.as_u64()) == Some(0)
            })
        })
        .unwrap_or(false)
}

pub fn exe_name() -> String {
    std::env::current_exe()
        .ok()
        .filter(|p| !p.starts_with("/usr/") && !p.starts_with("/opt/"))
        .and_then(|p| {
            // Installé dans le PATH : le nom suffit dans les raccourcis.
            let name = p.file_name()?.to_string_lossy().to_string();
            let in_path = std::env::var_os("PATH")
                .map(|paths| std::env::split_paths(&paths).any(|d| d.join(&name) == p))
                .unwrap_or(false);
            Some(if in_path { name } else { p.display().to_string() })
        })
        .unwrap_or_else(|| "wisperkit".into())
}
