//! Icône de la barre système (StatusNotifierItem : Waybar, KDE, GNOME avec l'extension AppIndicator…)
//! et son menu, même structure que le menu macOS.

use ksni::blocking::{Handle, TrayMethods};
use ksni::menu::{MenuItem, StandardItem};

use crate::ipc::Command;

#[derive(Clone, Copy, PartialEq, Eq, Default)]
pub enum Badge {
    #[default]
    None,
    Recording,
    Transcribing,
    Busy,
    Warning,
}

/// Ce que le menu affiche, calculé sur le fil de l'interface (textes déjà traduits).
#[derive(Clone, Default)]
pub struct Snapshot {
    pub status: String,
    pub badge: Badge,
    pub toggle_label: String,
    pub toggle_enabled: bool,
    pub last_label: String,
    pub last_text: Option<String>,
    pub settings_label: String,
    pub quit_label: String,
}

pub struct Tray {
    pub snapshot: Snapshot,
    icons: Vec<(Badge, Vec<ksni::Icon>)>,
    send: Box<dyn Fn(Command) + Send>,
}

impl ksni::Tray for Tray {
    const MENU_ON_ACTIVATE: bool = true;

    fn id(&self) -> String {
        "wisperkit".into()
    }

    fn title(&self) -> String {
        "WisperKit".into()
    }

    fn category(&self) -> ksni::Category {
        ksni::Category::ApplicationStatus
    }

    fn icon_pixmap(&self) -> Vec<ksni::Icon> {
        self.icons.iter().find(|(b, _)| *b == self.snapshot.badge).map(|(_, i)| i.clone()).unwrap_or_default()
    }

    fn tool_tip(&self) -> ksni::ToolTip {
        ksni::ToolTip { title: "WisperKit".into(), description: self.snapshot.status.clone(), ..Default::default() }
    }

    fn menu(&self) -> Vec<MenuItem<Self>> {
        let s = &self.snapshot;
        let mut items: Vec<MenuItem<Self>> = vec![
            StandardItem { label: escape(&s.status), enabled: false, ..Default::default() }.into(),
            MenuItem::Separator,
            StandardItem {
                label: escape(&s.toggle_label),
                enabled: s.toggle_enabled,
                icon_name: "audio-input-microphone-symbolic".into(),
                activate: Box::new(|t: &mut Self| (t.send)(Command::Toggle)),
                ..Default::default()
            }
            .into(),
        ];
        if let Some(last) = &s.last_text {
            let preview: String = last.chars().take(48).collect();
            let preview = if last.chars().count() > 48 { format!("{preview}…") } else { preview };
            items.push(
                StandardItem {
                    label: escape(&format!("{} · {}", s.last_label, preview)),
                    icon_name: "edit-copy-symbolic".into(),
                    activate: Box::new(|t: &mut Self| (t.send)(Command::CopyLast)),
                    ..Default::default()
                }
                .into(),
            );
        }
        items.push(MenuItem::Separator);
        items.push(
            StandardItem {
                label: escape(&s.settings_label),
                icon_name: "preferences-system-symbolic".into(),
                activate: Box::new(|t: &mut Self| (t.send)(Command::Settings)),
                ..Default::default()
            }
            .into(),
        );
        items.push(
            StandardItem {
                label: escape(&s.quit_label),
                icon_name: "application-exit-symbolic".into(),
                activate: Box::new(|t: &mut Self| (t.send)(Command::Quit)),
                ..Default::default()
            }
            .into(),
        );
        items
    }
}

/// Les « _ » marquent les raccourcis clavier des menus D-Bus.
fn escape(label: &str) -> String {
    label.replace('_', "__")
}

/// Logo + pastille de couleur (rouge : écoute, bleu : transcription, gris : chargement, orange : erreur).
fn render_icons(logo: &gtk::gdk_pixbuf::Pixbuf) -> Vec<(Badge, Vec<ksni::Icon>)> {
    let badges = [
        (Badge::None, None),
        (Badge::Recording, Some((255u8, 69u8, 58u8))),
        (Badge::Transcribing, Some((64, 140, 255))),
        (Badge::Busy, Some((160, 160, 160))),
        (Badge::Warning, Some((255, 159, 10))),
    ];
    badges
        .into_iter()
        .map(|(badge, color)| {
            let icons = [22, 32, 48, 64]
                .into_iter()
                .filter_map(|size| {
                    let scaled = logo.scale_simple(size, size, gtk::gdk_pixbuf::InterpType::Bilinear)?;
                    Some(to_argb(&scaled, size, color))
                })
                .collect();
            (badge, icons)
        })
        .collect()
}

fn to_argb(pixbuf: &gtk::gdk_pixbuf::Pixbuf, size: i32, dot: Option<(u8, u8, u8)>) -> ksni::Icon {
    let pixels = pixbuf.read_pixel_bytes();
    let stride = pixbuf.rowstride() as usize;
    let channels = pixbuf.n_channels() as usize;
    let has_alpha = pixbuf.has_alpha();
    let s = size as f64;
    let (cx, cy, r) = (s * 0.76, s * 0.76, s * 0.2);
    let mut data = Vec::with_capacity((size * size * 4) as usize);
    for y in 0..size as usize {
        for x in 0..size as usize {
            let i = y * stride + x * channels;
            let (mut red, mut green, mut blue) = (pixels[i], pixels[i + 1], pixels[i + 2]);
            let mut alpha = if has_alpha { pixels[i + 3] } else { 255 };
            if let Some((dr, dg, db)) = dot {
                let d = ((x as f64 + 0.5 - cx).powi(2) + (y as f64 + 0.5 - cy).powi(2)).sqrt();
                if d <= r {
                    (red, green, blue, alpha) = (dr, dg, db, 255);
                } else if d <= r + s * 0.06 {
                    // Liseré sombre qui détache la pastille du logo.
                    (red, green, blue, alpha) = (20, 20, 24, 255);
                }
            }
            data.extend_from_slice(&[alpha, red, green, blue]);
        }
    }
    ksni::Icon { width: size, height: size, data }
}

pub fn spawn(send: impl Fn(Command) + Send + 'static) -> Option<Handle<Tray>> {
    let bytes = gtk::glib::Bytes::from_static(include_bytes!("../assets/icon-256.png"));
    let stream = gtk::gio::MemoryInputStream::from_bytes(&bytes);
    let logo = gtk::gdk_pixbuf::Pixbuf::from_stream(&stream, gtk::gio::Cancellable::NONE).ok()?;
    let tray = Tray { snapshot: Snapshot::default(), icons: render_icons(&logo), send: Box::new(send) };
    match tray.spawn() {
        Ok(handle) => Some(handle),
        Err(e) => {
            crate::log::write(&format!("barre système indisponible : {e}"));
            None
        }
    }
}
