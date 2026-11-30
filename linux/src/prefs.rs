//! Fenêtre des réglages (libadwaita) : Général, Dictée, Raccourci, Modèle, À propos.

use std::cell::Cell;
use std::rc::Rc;

use adw::prelude::*;
use gtk::glib;

use crate::app::{ModelStatus, Shell, exe_name};
use crate::i18n::{LANGUAGES, l, lf};
use crate::insert;
use crate::models::MODELS;
use crate::settings::{Settings, TriggerMode, paths};

const DICTATION_LANGUAGES: &[(&str, &str)] = &[("auto", "Auto-detect"), ("en", "English"), ("fr", "French")];

/// Ouvre (ou ramène devant) la fenêtre des réglages, éventuellement sur une page donnée.
pub fn show(shell: &Rc<Shell>, page: Option<&str>) {
    if let Some(window) = shell.prefs.borrow().as_ref() {
        if let Some(page) = page {
            window.set_visible_page_name(page);
        }
        window.present();
        return;
    }
    let window = build(shell);
    if let Some(page) = page {
        window.set_visible_page_name(page);
    }
    window.present();
    shell.prefs.replace(Some(window));
    shell.refresh();
}

/// Reconstruit la fenêtre ouverte (changement de langue de l'interface).
pub fn rebuild(shell: &Rc<Shell>) {
    let Some(window) = shell.prefs.borrow_mut().take() else { return };
    let page = window.visible_page_name();
    shell.clear_listeners();
    window.destroy();
    let shell = shell.clone();
    glib::idle_add_local_once(move || show(&shell, page.as_deref()));
}

fn build(shell: &Rc<Shell>) -> adw::PreferencesWindow {
    #[allow(deprecated)]
    let window = adw::PreferencesWindow::builder()
        .title(l("Settings"))
        .default_width(640)
        .default_height(700)
        .search_enabled(false)
        .application(&shell.app.borrow().app)
        .build();
    // Réglages modifiés par le code : les signaux des widgets ne doivent pas les réécrire.
    let syncing = Rc::new(Cell::new(false));
    window.add(&general_page(shell, &syncing));
    window.add(&dictation_page(shell, &syncing));
    window.add(&shortcut_page(shell, &syncing));
    window.add(&model_page(shell, &syncing));
    window.add(&about_page());

    let weak = Rc::downgrade(shell);
    window.connect_close_request(move |w| {
        if let Some(shell) = weak.upgrade() {
            shell.clear_listeners();
            if shell.prefs.borrow().as_ref() == Some(w) {
                shell.prefs.replace(None);
            }
        }
        glib::Propagation::Proceed
    });
    window
}

// ---- Aides ----

fn switch_row(
    shell: &Rc<Shell>,
    syncing: &Rc<Cell<bool>>,
    title: &str,
    subtitle: &str,
    get: fn(&Settings) -> bool,
    set: fn(&mut Settings, bool),
) -> adw::SwitchRow {
    let row = adw::SwitchRow::builder().title(l(title)).build();
    if !subtitle.is_empty() {
        row.set_subtitle(&l(subtitle));
    }
    row.set_active(get(&shell.app.borrow().settings));
    let weak = Rc::downgrade(shell);
    let flag = syncing.clone();
    row.connect_active_notify(move |row| {
        if flag.get() {
            return;
        }
        if let Some(shell) = weak.upgrade() {
            let value = row.is_active();
            shell.update(move |s| set(s, value));
        }
    });
    let r = row.clone();
    let flag = syncing.clone();
    shell.on_change(move |shell| {
        let value = get(&shell.app.borrow().settings);
        if r.is_active() != value {
            flag.set(true);
            r.set_active(value);
            flag.set(false);
        }
    });
    row
}

fn combo_row(
    shell: &Rc<Shell>,
    syncing: &Rc<Cell<bool>>,
    title: &str,
    subtitle: &str,
    options: Vec<(String, String)>,
    get: fn(&Settings) -> String,
    set: fn(&mut Settings, String),
) -> adw::ComboRow {
    let labels: Vec<&str> = options.iter().map(|(_, label)| label.as_str()).collect();
    let row = adw::ComboRow::builder().title(l(title)).model(&gtk::StringList::new(&labels)).build();
    if !subtitle.is_empty() {
        row.set_subtitle(&l(subtitle));
    }
    let ids: Rc<Vec<String>> = Rc::new(options.into_iter().map(|(id, _)| id).collect());
    let position = |ids: &[String], value: &str| ids.iter().position(|id| id == value).unwrap_or(0) as u32;
    row.set_selected(position(&ids, &get(&shell.app.borrow().settings)));
    let weak = Rc::downgrade(shell);
    let flag = syncing.clone();
    let ids2 = ids.clone();
    row.connect_selected_notify(move |row| {
        if flag.get() {
            return;
        }
        let Some(id) = ids2.get(row.selected() as usize).cloned() else { return };
        if let Some(shell) = weak.upgrade() {
            shell.update(move |s| set(s, id));
        }
    });
    let r = row.clone();
    let flag = syncing.clone();
    shell.on_change(move |shell| {
        let wanted = position(&ids, &get(&shell.app.borrow().settings));
        if r.selected() != wanted {
            flag.set(true);
            r.set_selected(wanted);
            flag.set(false);
        }
    });
    row
}

fn group(title: &str, description: &str) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder().title(l(title)).build();
    if !description.is_empty() {
        group.set_description(Some(&l(description)));
    }
    group
}

fn page(name: &str, title: &str, icon: &str) -> adw::PreferencesPage {
    adw::PreferencesPage::builder().name(name).title(l(title)).icon_name(icon).build()
}

fn copy_button(text: String) -> gtk::Button {
    let button = gtk::Button::builder()
        .icon_name("edit-copy-symbolic")
        .valign(gtk::Align::Center)
        .tooltip_text(l("Copy"))
        .css_classes(["flat"])
        .build();
    button.connect_clicked(move |b| b.clipboard().set_text(&text));
    button
}

fn open_uri(uri: &str) {
    let _ = gtk::gio::AppInfo::launch_default_for_uri(uri, gtk::gio::AppLaunchContext::NONE);
}

fn open_path(path: &std::path::Path) {
    let _ = std::fs::create_dir_all(path);
    open_uri(&gtk::gio::File::for_path(path).uri());
}

fn desktop() -> String {
    std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default().to_lowercase()
}

fn is_hyprland() -> bool {
    std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some()
}

// ---- Général ----

fn general_page(shell: &Rc<Shell>, syncing: &Rc<Cell<bool>>) -> adw::PreferencesPage {
    let page = page("general", "General", "preferences-system-symbolic");

    let status = adw::PreferencesGroup::new();
    let status_row = adw::ActionRow::builder().title("WisperKit").build();
    let logo = gtk::Image::from_paintable(Some(
        &gtk::gdk::Texture::from_bytes(&glib::Bytes::from_static(include_bytes!("../assets/icon-256.png"))).unwrap(),
    ));
    logo.set_pixel_size(40);
    status_row.add_prefix(&logo);
    status.add(&status_row);
    let r = status_row.clone();
    shell.on_change(move |shell| r.set_subtitle(&shell.app.borrow().status_line()));

    let missing = insert::missing_tools();
    if !missing.is_empty() {
        let command = format!("sudo apt install {}", missing.join(" "));
        let row = adw::ActionRow::builder()
            .title(lf("Install %@ to write the text at your cursor", &[&missing.join(", ")]))
            .subtitle(&command)
            .subtitle_selectable(true)
            .build();
        row.add_prefix(&gtk::Image::from_icon_name("dialog-warning-symbolic"));
        row.add_suffix(&copy_button(command));
        status.add(&row);
    }
    if shell.app.borrow().gpu_crashed {
        let row = adw::ActionRow::builder()
            .title(l("WisperKit crashed while using the graphics card: it now uses the processor."))
            .build();
        row.add_prefix(&gtk::Image::from_icon_name("dialog-warning-symbolic"));
        status.add(&row);
    }
    page.add(&status);

    let interface = group("General", "");
    interface.add(&combo_row(
        shell,
        syncing,
        "Interface language",
        "Language of WisperKit's menus and settings.",
        LANGUAGES.iter().map(|(id, name)| (id.to_string(), name.to_string())).collect(),
        |s| s.interface_language.clone(),
        |s, v| s.interface_language = v,
    ));
    interface.add(&switch_row(
        shell,
        syncing,
        "Sounds",
        "A chime when listening starts and ends.",
        |s| s.sounds,
        |s, v| s.sounds = v,
    ));
    let indicator = switch_row(
        shell,
        syncing,
        "On-screen indicator",
        "Small waves in the middle of the screen while listening and transcribing.",
        |s| s.show_indicator,
        |s, v| s.show_indicator = v,
    );
    if !shell.hud.is_supported() {
        indicator.set_subtitle(&l(
            "Your desktop doesn't support overlays (layer-shell): the tray icon changes color instead.",
        ));
    }
    interface.add(&indicator);
    page.add(&interface);

    let startup = group("Startup", "");
    let row = adw::SwitchRow::builder()
        .title(l("Start with your session"))
        .subtitle(l("WisperKit opens when you sign in."))
        .active(autostart::is_enabled())
        .build();
    row.connect_active_notify(|row| {
        if let Err(e) = autostart::set(row.is_active()) {
            crate::log::write(&format!("démarrage auto : {e}"));
        }
    });
    startup.add(&row);
    page.add(&startup);
    page
}

// ---- Dictée ----

fn dictation_page(shell: &Rc<Shell>, syncing: &Rc<Cell<bool>>) -> adw::PreferencesPage {
    let page = page("dictation", "Dictation", "audio-input-microphone-symbolic");

    let language = group("Dictation language", "");
    language.add(&combo_row(
        shell,
        syncing,
        "Dictation language",
        "Auto-detect works for most people; forcing a language avoids detection mistakes.",
        DICTATION_LANGUAGES.iter().map(|(id, name)| (id.to_string(), l(name))).collect(),
        |s| s.dictation_language.clone(),
        |s, v| s.dictation_language = v,
    ));
    language.add(&switch_row(
        shell,
        syncing,
        "Translate to English",
        "Speak any language, get English text. Works best with large-v3.",
        |s| s.translate_to_english,
        |s, v| s.translate_to_english = v,
    ));
    page.add(&language);

    let insertion = group("Insertion", "");
    insertion.add(&switch_row(
        shell,
        syncing,
        "Insert automatically",
        "Writes the text into the frontmost app as soon as it is transcribed.",
        |s| s.auto_insert,
        |s, v| s.auto_insert = v,
    ));
    insertion.add(&switch_row(
        shell,
        syncing,
        "Never use the clipboard",
        "Types the text key by key instead of pasting it. A bit slower; your clipboard is never touched.",
        |s| s.never_use_clipboard,
        |s, v| s.never_use_clipboard = v,
    ));
    let restore = switch_row(
        shell,
        syncing,
        "Restore clipboard",
        "Puts back what you had copied before dictating.",
        |s| s.restore_clipboard,
        |s, v| s.restore_clipboard = v,
    );
    let r = restore.clone();
    shell.on_change(move |shell| r.set_sensitive(!shell.app.borrow().settings.never_use_clipboard));
    insertion.add(&restore);

    let tools = insert::keyboards();
    let row = adw::ActionRow::builder()
        .title(l("Keyboard"))
        .subtitle(match tools.first() {
            Some(k) => lf("In use: %@", &[&k.name()]),
            None => l("No typing tool found: the text stays in the clipboard."),
        })
        .build();
    insertion.add(&row);
    page.add(&insertion);
    page
}

// ---- Raccourci ----

fn shortcut_page(shell: &Rc<Shell>, syncing: &Rc<Cell<bool>>) -> adw::PreferencesPage {
    let page = page("shortcut", "Shortcut", "input-keyboard-symbolic");
    let exe = exe_name();

    let mode = group("Mode", "");
    let mode_row = combo_row(
        shell,
        syncing,
        "Mode",
        "",
        vec![("Toggle".into(), l("Toggle")), ("Hold".into(), l("Hold"))],
        |s| format!("{:?}", s.mode),
        |s, v| s.mode = if v == "Hold" { TriggerMode::Hold } else { TriggerMode::Toggle },
    );
    let r = mode_row.clone();
    shell.on_change(move |shell| {
        r.set_subtitle(&l(match shell.app.borrow().settings.mode {
            TriggerMode::Toggle => "Press once to start, press again to stop.",
            TriggerMode::Hold => "Speak while holding the shortcut, release to transcribe.",
        }))
    });
    mode.add(&mode_row);
    let escape = switch_row(
        shell,
        syncing,
        "Cancel with Esc",
        "Pressing Esc while listening discards the recording.",
        |s| s.escape_cancels,
        |s, v| s.escape_cancels = v,
    );
    if !is_hyprland() {
        escape.set_subtitle(&lf("Bind “%@” to a key in your desktop's settings.", &[&format!("{exe} cancel")]));
        escape.set_sensitive(false);
    }
    mode.add(&escape);
    page.add(&mode);

    let d = desktop();
    let shortcut = group(
        "Shortcut",
        "Wayland doesn't let apps listen to the keyboard: the shortcut is set in your desktop, and runs WisperKit's command.",
    );
    let (where_, lines): (String, Vec<String>) = if is_hyprland() {
        (
            l("Add these lines to your Hyprland configuration (hyprland.conf):"),
            vec![format!("bind = CTRL ALT, D, exec, {exe} press"), format!("bindr = CTRL ALT, D, exec, {exe} release")],
        )
    } else if d.contains("sway") || std::env::var_os("SWAYSOCK").is_some() {
        (
            l("Add these lines to your Sway configuration:"),
            vec![
                format!("bindsym --no-repeat Ctrl+Alt+d exec {exe} press"),
                format!("bindsym --release Ctrl+Alt+d exec {exe} release"),
            ],
        )
    } else if d.contains("gnome") {
        (
            l("Settings › Keyboard › Keyboard Shortcuts › Custom Shortcuts › +, with this command:"),
            vec![format!("{exe} toggle")],
        )
    } else if d.contains("kde") {
        (
            l("System Settings › Keyboard › Shortcuts › Add New › Command or Script, with this command:"),
            vec![format!("{exe} toggle")],
        )
    } else {
        (l("Bind a key to this command in your desktop's settings:"), vec![format!("{exe} toggle")])
    };
    let intro = adw::ActionRow::builder().title(where_).build();
    intro.add_css_class("property");
    shortcut.add(&intro);
    for line in &lines {
        let row = adw::ActionRow::builder().title(glib::markup_escape_text(line)).title_selectable(true).build();
        row.add_css_class("monospace");
        row.add_suffix(&copy_button(line.clone()));
        shortcut.add(&row);
    }
    if is_hyprland() {
        let apply = adw::ActionRow::builder()
            .title(l("Try it now"))
            .subtitle(l("Adds Ctrl+Alt+D until you log out, without touching your files."))
            .build();
        let button = gtk::Button::builder().label(l("Apply")).valign(gtk::Align::Center).build();
        let exe2 = exe.clone();
        button.connect_clicked(move |b| {
            for (keyword, arg) in [
                ("bind", format!("CTRL ALT, D, exec, {exe2} press")),
                ("bindr", format!("CTRL ALT, D, exec, {exe2} release")),
            ] {
                let _ = std::process::Command::new("hyprctl").args(["keyword", keyword, &arg]).output();
            }
            b.set_label(&l("Applied"));
            b.set_sensitive(false);
        });
        apply.add_suffix(&button);
        shortcut.add(&apply);
    } else if !d.contains("sway") {
        let note = adw::ActionRow::builder()
            .title(l(
                "Hold mode needs a key release event: only Hyprland and Sway offer it. Use Toggle mode elsewhere.",
            ))
            .build();
        note.add_css_class("dim-label");
        shortcut.add(&note);
    }
    page.add(&shortcut);

    let commands = group("Commands", "");
    for (name, _, help) in
        crate::ipc::Command::ALL.iter().filter(|(n, _, _)| ["toggle", "cancel", "copy-last", "settings"].contains(n))
    {
        let line = format!("{exe} {name}");
        let row =
            adw::ActionRow::builder().title(glib::markup_escape_text(&line)).subtitle(l(&capitalize(help))).build();
        row.add_css_class("monospace");
        row.add_suffix(&copy_button(line));
        commands.add(&row);
    }
    page.add(&commands);
    page
}

fn capitalize(s: &str) -> String {
    let mut c = s.chars();
    c.next().map(|f| f.to_uppercase().collect::<String>() + c.as_str()).unwrap_or_default()
}

// ---- Modèle ----

fn model_page(shell: &Rc<Shell>, syncing: &Rc<Cell<bool>>) -> adw::PreferencesPage {
    let page = page("model", "Model", "folder-download-symbolic");

    let list = group("Model", "Installed and available models");
    for model in MODELS {
        let row = adw::ActionRow::builder()
            .title(model.title)
            .subtitle(format!("{} · {}", l(model.detail), l(model.size)))
            .build();
        let suffix = gtk::Box::new(gtk::Orientation::Horizontal, 6);
        suffix.set_valign(gtk::Align::Center);
        row.add_suffix(&suffix);
        list.add(&row);
        let weak = Rc::downgrade(shell);
        let fill = move |shell: &Shell| {
            while let Some(child) = suffix.first_child() {
                suffix.remove(&child);
            }
            let app = shell.app.borrow();
            let active = app.settings.model_id == model.id;
            let installed = app.store.is_installed(model);
            let label = |text: String| gtk::Label::builder().label(text).css_classes(["dim-label"]).build();
            if active {
                let text = match app.model_status {
                    ModelStatus::Downloading => lf("Downloading %d%%", &[&((app.model_progress * 100.0) as i32)]),
                    ModelStatus::Loading => l("Loading model…"),
                    ModelStatus::Failed => l("Failed"),
                    _ => l("active"),
                };
                suffix.append(&label(text));
                if app.model_status == ModelStatus::Failed {
                    let retry = gtk::Button::with_label(&l("Retry"));
                    let w = weak.clone();
                    retry.connect_clicked(move |_| {
                        if let Some(shell) = w.upgrade() {
                            shell.load_active_model();
                        }
                    });
                    suffix.append(&retry);
                }
            } else if let Some(f) = app.downloads.get(model.id) {
                suffix.append(&label(lf("Downloading %d%%", &[&((f * 100.0) as i32)])));
            } else if installed {
                let use_button = gtk::Button::with_label(&l("Use"));
                use_button.set_sensitive(!app.is_busy());
                let w = weak.clone();
                use_button.connect_clicked(move |_| {
                    if let Some(shell) = w.upgrade() {
                        shell.use_model(model);
                    }
                });
                let delete = gtk::Button::builder()
                    .icon_name("user-trash-symbolic")
                    .tooltip_text(l("Delete model"))
                    .css_classes(["flat"])
                    .build();
                let w = weak.clone();
                delete.connect_clicked(move |_| {
                    if let Some(shell) = w.upgrade() {
                        shell.delete(model);
                    }
                });
                suffix.append(&use_button);
                suffix.append(&delete);
            } else {
                let download = gtk::Button::with_label(&l("Download"));
                let w = weak.clone();
                download.connect_clicked(move |_| {
                    if let Some(shell) = w.upgrade() {
                        shell.download(model);
                    }
                });
                suffix.append(&download);
            }
        };
        shell.on_change(fill);
    }
    page.add(&list);

    let performance = group("Performance", "");
    let gpu = switch_row(
        shell,
        syncing,
        "Use the graphics card (Vulkan)",
        "Faster on most PCs. Turn it off if WisperKit crashes or transcribes nonsense.",
        |s| s.use_gpu,
        |s, v| s.use_gpu = v,
    );
    if !cfg!(feature = "vulkan") {
        gpu.set_sensitive(false);
        gpu.set_subtitle(&l("This build of WisperKit uses the processor only."));
    }
    performance.add(&gpu);
    let runtime = adw::ActionRow::builder().title(l("Processor")).build();
    let r = runtime.clone();
    shell.on_change(move |shell| {
        let app = shell.app.borrow();
        match &app.runtime {
            Some(name) => {
                r.set_visible(true);
                r.set_title(&lf("In use: %@", &[&if name == "CPU" { l("Processor") } else { name.clone() }]));
            }
            None => r.set_visible(false),
        }
    });
    performance.add(&runtime);
    page.add(&performance);

    let storage = group("Storage", "");
    let folder = adw::ActionRow::builder().title(l("Models folder")).build();
    let open = gtk::Button::builder().label(l("Open")).valign(gtk::Align::Center).build();
    let dir = shell.app.borrow().store.directory.clone();
    open.connect_clicked(move |_| open_path(&dir));
    folder.add_suffix(&open);
    storage.add(&folder);
    let r = folder.clone();
    shell.on_change(move |shell| {
        let app = shell.app.borrow();
        let gb = app.store.disk_usage() as f64 / 1e9;
        r.set_subtitle(&format!("{} · {}", app.store.directory.display(), format_size(gb)));
    });
    page.add(&storage);
    page
}

fn format_size(gb: f64) -> String {
    let value = if gb >= 1.0 { format!("{gb:.1}") } else { format!("{:.0}", gb * 1000.0) };
    let value = if crate::i18n::language() == "fr" { value.replace('.', ",") } else { value };
    if gb >= 1.0 {
        lf("%@ GB", &[&value])
    } else {
        format!("{value} {}", if crate::i18n::language() == "fr" { "Mo" } else { "MB" })
    }
}

// ---- À propos ----

fn about_page() -> adw::PreferencesPage {
    let page = page("about", "About", "help-about-symbolic");
    let about = group("About", "");
    about.add(
        &adw::ActionRow::builder().title("WisperKit").subtitle(lf("Version %@", &[&env!("CARGO_PKG_VERSION")])).build(),
    );
    let site = adw::ActionRow::builder().title("wisperkit.eldriic.com").activatable(true).build();
    site.add_suffix(&gtk::Image::from_icon_name("adw-external-link-symbolic"));
    site.connect_activated(|_| open_uri("https://wisperkit.eldriic.com"));
    about.add(&site);
    let github = adw::ActionRow::builder().title("GitHub").subtitle("eldriic/WisperKit").activatable(true).build();
    github.add_suffix(&gtk::Image::from_icon_name("adw-external-link-symbolic"));
    github.connect_activated(|_| open_uri("https://github.com/eldriic/WisperKit"));
    about.add(&github);
    page.add(&about);

    let privacy =
        group("Privacy", "Audio is transcribed on your computer and never leaves it. The only download is the model.");
    page.add(&privacy);

    let diagnostics = group("Diagnostic log", "");
    let log_row =
        adw::ActionRow::builder().title(l("Diagnostic log")).subtitle(crate::log::path().display().to_string()).build();
    let open = gtk::Button::builder().label(l("Open")).valign(gtk::Align::Center).build();
    open.connect_clicked(|_| {
        let path = crate::log::path();
        if path.exists() {
            open_uri(&gtk::gio::File::for_path(&path).uri());
        } else {
            open_path(&paths::data());
        }
    });
    log_row.add_suffix(&open);
    diagnostics.add(&log_row);
    page.add(&diagnostics);

    let credits = group(
        "",
        "WisperKit is vibe-coded: built through conversation with an AI coding assistant. MIT license — Whisper by OpenAI, whisper.cpp, whisper-rs, GTK, libadwaita.",
    );
    page.add(&credits);
    page
}

/// Lancement à l'ouverture de session (XDG autostart).
pub mod autostart {
    use std::path::PathBuf;

    fn path() -> PathBuf {
        dirs::config_dir().unwrap_or_default().join("autostart").join("wisperkit.desktop")
    }

    pub fn is_enabled() -> bool {
        path().is_file()
    }

    pub fn set(enabled: bool) -> std::io::Result<()> {
        let path = path();
        if !enabled {
            return match std::fs::remove_file(&path) {
                Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e),
                _ => Ok(()),
            };
        }
        let exe = std::env::current_exe()?;
        std::fs::create_dir_all(path.parent().unwrap())?;
        std::fs::write(
            &path,
            format!(
                "[Desktop Entry]\nType=Application\nName=WisperKit\nComment=On-device dictation\nExec=\"{}\" --background\nIcon=wisperkit\nTerminal=false\nX-GNOME-Autostart-enabled=true\n",
                exe.display()
            ),
        )
    }
}
