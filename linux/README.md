# WisperKit for Linux

Private, on-device dictation: press a shortcut, speak, and your words appear wherever your cursor is.
Same features as the macOS and Windows versions — [OpenAI Whisper](https://github.com/openai/whisper)
runs **locally** through [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (graphics card via Vulkan,
or the processor), and no audio ever leaves your computer.

- System tray icon (StatusNotifierItem: Waybar, KDE, GNOME with the *AppIndicator* extension…)
- Floating wave indicator while listening and transcribing (Wayland compositors with *layer-shell*: Hyprland, Sway, KDE, river, niri…)
- Toggle or push-to-talk (hold), Esc cancels (Hyprland)
- Paste with clipboard restore, or clipboard-free typing
- Models `large-v3-turbo` (default), `large-v3`, `small`, `base`; Translate to English
- English and French interface

## Install

Requirements: a 64-bit Linux desktop (tested on Ubuntu 26.04 with Hyprland), PipeWire or PulseAudio,
~1 GB of free disk space for the default model.

**Ubuntu 26.04+ / Debian 13+** — download `wisperkit_<version>_amd64.deb` from the
[latest release](https://github.com/eldriic/WisperKit/releases/latest), then:

```bash
sudo apt install ./wisperkit_*_amd64.deb
sudo apt install wtype wl-clipboard      # to insert text on Wayland (see below)
```

**Other distributions** — download `wisperkit-<version>-linux-x86_64.tar.gz`, extract it and run `./install.sh`
(installs into `~/.local/bin`, no sudo). Runtime libraries: GTK 4, libadwaita, gtk4-layer-shell, Vulkan loader.

**From source:**

```bash
sudo apt install build-essential cmake clang pkg-config libgtk-4-dev libadwaita-1-dev \
                 libgtk4-layer-shell-dev libvulkan-dev glslc
./Scripts/install.sh          # or ./Scripts/install.sh --cpu to build without Vulkan
```

On first launch WisperKit downloads the transcription model (about 550 MB, one time only) and opens its
settings on the **Shortcut** page.

## Shortcut

Wayland doesn't let applications listen to the keyboard, so the shortcut is declared in your desktop and runs
a WisperKit command. The **Shortcut** page of the settings shows the right lines for your desktop.

**Hyprland** (`hyprland.conf`) — works in both Toggle and Hold modes:

```ini
bind  = CTRL ALT, D, exec, wisperkit press
bindr = CTRL ALT, D, exec, wisperkit release
```

**Sway:**

```
bindsym --no-repeat Ctrl+Alt+d exec wisperkit press
bindsym --release   Ctrl+Alt+d exec wisperkit release
```

**GNOME** — Settings › Keyboard › Keyboard Shortcuts › Custom Shortcuts, command `wisperkit toggle`.
**KDE** — System Settings › Keyboard › Shortcuts › Add New › Command or Script, command `wisperkit toggle`.
Hold mode needs the key-release event, which only Hyprland and Sway offer.

| Command | |
|---|---|
| `wisperkit` | start WisperKit (or open its settings if it is running) |
| `wisperkit toggle` | start or stop dictation |
| `wisperkit press` / `release` | shortcut pressed / released (toggles, or push-to-talk in Hold mode) |
| `wisperkit cancel` | discard the current dictation |
| `wisperkit copy-last` | copy the last dictation |
| `wisperkit status` | print the current state |
| `wisperkit quit` | quit |

On Hyprland, **Esc** cancels a dictation: WisperKit binds it only while listening or transcribing (never if you
already bind Esc yourself). Elsewhere, bind `wisperkit cancel` to a key.

## Inserting text

WisperKit puts the text in the clipboard, simulates **Ctrl+V** (**Ctrl+Shift+V** in terminals on Hyprland and X11),
then restores your clipboard. With **Never use the clipboard** it types the text key by key instead.
It uses whichever tool is installed:

| Session | Keyboard | Clipboard |
|---|---|---|
| Wayland — Hyprland, Sway, river, niri… | `wtype` | `wl-clipboard` |
| Wayland — GNOME, KDE | `ydotool` (needs the `ydotoold` service) | `wl-clipboard` |
| X11 | `xdotool` | `xclip` or `xsel` |

Without a keyboard tool, the text is left in the clipboard and the indicator says so.

## Files

| | |
|---|---|
| Settings | `~/.config/wisperkit/settings.json` |
| Models | `~/.local/share/wisperkit/models` |
| Diagnostic log (never contains your text) | `~/.local/share/wisperkit/wisperkit.log` |

Set `WISPERKIT_DEBUG=1` to also print the log to the terminal.

## Troubleshooting

- **No tray icon on GNOME** — install the *AppIndicator and KStatusNotifierItem Support* extension. WisperKit keeps
  working without it (shortcut, indicator, `wisperkit settings`).
- **No indicator on GNOME** — GNOME doesn't support layer-shell overlays; the tray icon turns red while listening.
- **Nothing is typed** — check the *Keyboard* row in **Settings › Dictation**; install `wtype` (wlroots compositors)
  or `ydotool` (GNOME/KDE, with `sudo systemctl enable --now ydotool` or your distribution's equivalent).
- **WisperKit crashed while using the graphics card** — it switches to the processor automatically on the next launch;
  you can turn the graphics card back on in **Settings › Model**.

## Development

```bash
cargo test                       # unit tests
WK_MODEL=~/.local/share/wisperkit/models/ggml-base.bin WK_AUDIO=speech.f32 \
  cargo test --release -- --ignored   # real transcription (raw f32, 16 kHz mono: ffmpeg -i in.wav -f f32le -ac 1 -ar 16000 speech.f32)
cargo deb                        # .deb package (cargo install cargo-deb)
```

The code mirrors the Windows port: `app.rs` (state machine, like `AppController.cs`), `transcriber.rs`
(whisper.cpp on its own thread), `audio.rs` (`pw-record` / `parec` / `arecord`), `insert.rs`, `hud.rs`,
`tray.rs`, `prefs.rs`. Translations come from the shared `fr.json` plus `assets/fr.linux.json`.
