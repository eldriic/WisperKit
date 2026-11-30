//! Pastille flottante pendant l'écoute et la transcription (vagues, point, minuteur) : portage
//! de la version macOS / Windows. Sous Wayland c'est une surface « layer-shell » en surimpression,
//! qui ne prend jamais le focus clavier et laisse passer les clics. Les compositeurs sans
//! layer-shell (GNOME) n'ont pas d'indicateur : l'icône de la barre système change de couleur.

use std::cell::{Cell, RefCell};
use std::f64::consts::PI;
use std::rc::Rc;
use std::sync::Arc;
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::{Duration, Instant};

use gtk::prelude::*;
use gtk::{cairo, glib};
#[cfg(feature = "layer-shell")]
use gtk4_layer_shell::{KeyboardMode, Layer, LayerShell};

const PILL_WIDTH: f64 = 200.0;
const PILL_HEIGHT: f64 = 64.0;
const PALETTE: [(f64, f64, f64); 4] = [
    (64.0 / 255.0, 140.0 / 255.0, 1.0),
    (130.0 / 255.0, 89.0 / 255.0, 1.0),
    (1.0, 79.0 / 255.0, 209.0 / 255.0),
    (89.0 / 255.0, 209.0 / 255.0, 1.0),
];

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Phase {
    Recording,
    Transcribing,
}

struct View {
    level: Arc<AtomicU32>,
    smoothed: f64,
    started: Instant,
    phase: Phase,
    message: Option<String>,
    opacity: f64,
    target_opacity: f64,
}

pub struct Hud {
    window: Option<gtk::Window>,
    view: Rc<RefCell<View>>,
    timer: RefCell<Option<glib::SourceId>>,
    ticking: Rc<Cell<bool>>,
}

impl Hud {
    pub fn new(level: Arc<AtomicU32>) -> Rc<Self> {
        let view = Rc::new(RefCell::new(View {
            level,
            smoothed: 0.0,
            started: Instant::now(),
            phase: Phase::Recording,
            message: None,
            opacity: 0.0,
            target_opacity: 0.0,
        }));
        let window = layer_shell_supported().then(|| build_window(&view));
        Rc::new(Self { window, view, timer: RefCell::new(None), ticking: Rc::new(Cell::new(false)) })
    }

    pub fn is_supported(&self) -> bool {
        self.window.is_some()
    }

    pub fn show(&self, phase: Phase) {
        {
            let mut v = self.view.borrow_mut();
            // Le minuteur repart à chaque nouvelle écoute.
            if phase == Phase::Recording && (v.phase != Phase::Recording || v.target_opacity == 0.0) {
                v.started = Instant::now();
            }
            v.phase = phase;
            v.message = None;
        }
        self.reveal();
    }

    /// Court message (ex. texte seulement copié), puis retour à l'état en cours ou masquage.
    pub fn flash(self: &Rc<Self>, message: &str, keep_after: Option<Phase>) {
        self.view.borrow_mut().message = Some(message.to_string());
        self.reveal();
        let this = Rc::downgrade(self);
        let id = glib::timeout_add_local_once(Duration::from_millis(1800), move || {
            if let Some(this) = this.upgrade() {
                this.timer.replace(None);
                this.view.borrow_mut().message = None;
                match keep_after {
                    Some(phase) => this.show(phase),
                    None => this.hide(),
                }
            }
        });
        self.set_timer(Some(id));
    }

    pub fn hide(&self) {
        self.set_timer(None);
        self.view.borrow_mut().target_opacity = 0.0;
    }

    /// Un seul minuteur actif : un nouvel affichage annule un ancien flash.
    fn set_timer(&self, id: Option<glib::SourceId>) {
        if let Some(old) = self.timer.replace(id) {
            old.remove();
        }
    }

    fn reveal(&self) {
        let Some(window) = &self.window else { return };
        self.view.borrow_mut().target_opacity = 1.0;
        if !window.is_visible() {
            window.set_opacity(0.0);
            window.present();
        }
        if !self.ticking.get() {
            self.ticking.set(true);
            let view = self.view.clone();
            let ticking = self.ticking.clone();
            let area = window.child().unwrap();
            let win = window.clone();
            area.add_tick_callback(move |area, _| {
                let mut v = view.borrow_mut();
                let target = if v.phase == Phase::Recording {
                    f32::from_bits(v.level.load(Ordering::Relaxed)) as f64
                } else {
                    0.0
                };
                v.smoothed += (target - v.smoothed) * if target > v.smoothed { 0.3 } else { 0.08 };
                let step = if v.target_opacity > v.opacity { 0.12 } else { 0.1 };
                v.opacity = if v.target_opacity > v.opacity {
                    (v.opacity + step).min(v.target_opacity)
                } else {
                    (v.opacity - step).max(v.target_opacity)
                };
                win.set_opacity(v.opacity);
                area.queue_draw();
                if v.opacity <= 0.0 && v.target_opacity <= 0.0 {
                    win.set_visible(false);
                    ticking.set(false);
                    return glib::ControlFlow::Break;
                }
                glib::ControlFlow::Continue
            });
        }
    }
}

fn layer_shell_supported() -> bool {
    #[cfg(feature = "layer-shell")]
    return gtk4_layer_shell::is_supported();
    #[cfg(not(feature = "layer-shell"))]
    false
}

fn build_window(view: &Rc<RefCell<View>>) -> gtk::Window {
    let window = gtk::Window::builder()
        .decorated(false)
        .resizable(false)
        .default_width(PILL_WIDTH as i32)
        .default_height(PILL_HEIGHT as i32)
        .title("WisperKit")
        .css_classes(["wisperkit-hud"])
        .build();
    #[cfg(feature = "layer-shell")]
    {
        window.init_layer_shell();
        window.set_layer(Layer::Overlay);
        window.set_keyboard_mode(KeyboardMode::None);
        window.set_namespace(Some("wisperkit"));
        window.set_exclusive_zone(-1);
    }

    let css = gtk::CssProvider::new();
    css.load_from_string("window.wisperkit-hud { background: none; box-shadow: none; }");
    gtk::style_context_add_provider_for_display(
        &gtk::prelude::WidgetExt::display(&window),
        &css,
        gtk::STYLE_PROVIDER_PRIORITY_APPLICATION,
    );

    let area = gtk::DrawingArea::builder()
        .content_width(PILL_WIDTH as i32)
        .content_height(PILL_HEIGHT as i32)
        .can_target(false)
        .build();
    let v = view.clone();
    area.set_draw_func(move |_, cr, _, _| {
        let v = v.borrow();
        let t = glib::monotonic_time() as f64 / 1e6;
        draw(cr, t, &v);
    });
    window.set_child(Some(&area));
    // Transparent aux clics : région de saisie vide.
    window.connect_realize(|w| {
        if let Some(surface) = w.surface() {
            surface.set_input_region(Some(&cairo::Region::create()));
        }
    });
    window
}

fn rounded(cr: &cairo::Context, x: f64, y: f64, w: f64, h: f64, r: f64) {
    cr.new_sub_path();
    cr.arc(x + w - r, y + r, r, -PI / 2.0, 0.0);
    cr.arc(x + w - r, y + h - r, r, 0.0, PI / 2.0);
    cr.arc(x + r, y + h - r, r, PI / 2.0, PI);
    cr.arc(x + r, y + r, r, PI, 1.5 * PI);
    cr.close_path();
}

fn text_centered(cr: &cairo::Context, text: &str, size: f64, center_x: f64, alpha: f64, max_width: f64) {
    cr.select_font_face("Sans", cairo::FontSlant::Normal, cairo::FontWeight::Bold);
    let mut size = size;
    cr.set_font_size(size);
    while size > 8.0 && cr.text_extents(text).map(|e| e.width() > max_width).unwrap_or(false) {
        size -= 0.5;
        cr.set_font_size(size);
    }
    if let Ok(e) = cr.text_extents(text) {
        cr.set_source_rgba(1.0, 1.0, 1.0, alpha);
        cr.move_to(center_x - e.width() / 2.0 - e.x_bearing(), PILL_HEIGHT / 2.0 - e.height() / 2.0 - e.y_bearing());
        let _ = cr.show_text(text);
    }
}

fn format_elapsed(seconds: f64) -> String {
    let s = seconds.max(0.0) as u64;
    format!("{}:{:02}", s / 60, s % 60)
}

fn draw(cr: &cairo::Context, t: f64, v: &View) {
    let radius = PILL_HEIGHT / 2.0;
    rounded(cr, 0.5, 0.5, PILL_WIDTH - 1.0, PILL_HEIGHT - 1.0, radius - 0.5);
    cr.set_source_rgba(14.0 / 255.0, 14.0 / 255.0, 18.0 / 255.0, 235.0 / 255.0);
    let _ = cr.fill_preserve();
    cr.set_source_rgba(1.0, 1.0, 1.0, 28.0 / 255.0);
    cr.set_line_width(1.0);
    let _ = cr.stroke();

    if let Some(message) = &v.message {
        text_centered(cr, message, 12.0, PILL_WIDTH / 2.0, 0.9, PILL_WIDTH - 24.0);
        return;
    }

    let transcribing = v.phase == Phase::Transcribing;
    let _ = cr.save();
    rounded(cr, 0.5, 0.5, PILL_WIDTH - 1.0, PILL_HEIGHT - 1.0, radius - 0.5);
    cr.clip();
    let level = if transcribing { 0.1 } else { v.smoothed };
    let halo = cairo::RadialGradient::new(
        PILL_WIDTH * 0.42,
        PILL_HEIGHT / 2.0,
        0.0,
        PILL_WIDTH * 0.42,
        PILL_HEIGHT / 2.0,
        106.0,
    );
    halo.add_color_stop_rgba(0.0, 120.0 / 255.0, 110.0 / 255.0, 1.0, 0.16 + 0.36 * level);
    halo.add_color_stop_rgba(1.0, 120.0 / 255.0, 110.0 / 255.0, 1.0, 0.0);
    let _ = cr.set_source(&halo);
    let _ = cr.paint();
    draw_waves(
        cr,
        PILL_WIDTH - 56.0,
        t,
        if transcribing { 0.12 } else { v.smoothed.max(0.08) },
        if transcribing { 0.45 } else { 1.0 },
    );
    let _ = cr.restore();

    // Point rouge qui pulse + minuteur (écoute) ; point bleu + « ··· » (transcription).
    let (r, g, b) = if transcribing { (140.0, 171.0, 255.0) } else { (255.0, 69.0, 58.0) };
    let alpha = if transcribing { 0.9 } else { 0.6 + 0.4 * (t * 3.0).sin().abs() };
    cr.set_source_rgba(r / 255.0, g / 255.0, b / 255.0, alpha);
    cr.arc(PILL_WIDTH - 50.0, PILL_HEIGHT / 2.0, 3.0, 0.0, 2.0 * PI);
    let _ = cr.fill();
    let label = if transcribing {
        "·".repeat((t * 3.0) as usize % 3 + 1)
    } else {
        format_elapsed(v.started.elapsed().as_secs_f64())
    };
    text_centered(cr, &label, 12.0, PILL_WIDTH - 26.0, 0.85, 40.0);
}

/// Vagues superposées estompées aux deux bouts (même géométrie que WaveRenderer.swift).
fn draw_waves(cr: &cairo::Context, width: f64, t: f64, level: f64, speed: f64) {
    let (left, right, mid_y) = (16.0, width - 4.0, PILL_HEIGHT / 2.0);
    let amplitude = (PILL_HEIGHT / 2.0 - 9.0) * level.min(1.0);
    const STEPS: usize = 70;
    for (i, (r, g, b)) in PALETTE.iter().enumerate() {
        let fi = i as f64;
        let a = amplitude * (1.0 - fi * 0.12);
        let freq = 1.1 + fi * 0.35;
        let phase = t * (1.3 + fi * 0.4) * speed + fi * 2.0;
        let envelope = |u: f64| (PI * u).sin().powf(1.4);
        for k in 0..=STEPS {
            let u = k as f64 / STEPS as f64;
            let y = mid_y + (u * PI * 2.0 * freq + phase).sin() * a * envelope(u);
            let x = left + u * (right - left);
            if k == 0 { cr.move_to(x, y) } else { cr.line_to(x, y) }
        }
        for k in (0..=STEPS).rev() {
            let u = k as f64 / STEPS as f64;
            let y = mid_y - (u * PI * 2.0 * freq + phase + 1.0).sin() * a * envelope(u) * 0.7;
            cr.line_to(left + u * (right - left), y);
        }
        cr.close_path();
        let gradient = cairo::LinearGradient::new(left, 0.0, right, 0.0);
        gradient.add_color_stop_rgba(0.0, *r, *g, *b, 0.0);
        gradient.add_color_stop_rgba(0.5, *r, *g, *b, 170.0 / 255.0);
        gradient.add_color_stop_rgba(1.0, *r, *g, *b, 0.0);
        let _ = cr.set_source(&gradient);
        let _ = cr.fill();
    }
    // Cœur lumineux.
    let core = cairo::LinearGradient::new(left, 0.0, right, 0.0);
    core.add_color_stop_rgba(0.1, 1.0, 1.0, 1.0, 0.0);
    core.add_color_stop_rgba(0.5, 1.0, 1.0, 1.0, 120.0 / 255.0 * (level * 1.5).min(1.0));
    core.add_color_stop_rgba(0.9, 1.0, 1.0, 1.0, 0.0);
    let _ = cr.set_source(&core);
    let h = (amplitude * 0.5).max(3.0);
    cr.rectangle(left, mid_y - h / 2.0, right - left, h);
    let _ = cr.fill();
}
