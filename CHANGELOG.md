# Changelog

All notable changes to WisperKit are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- **Send after dictating** (macOS and Windows): on the **Apps** page, an app can get <kbd>Return</kbd> or <kbd>⌘Return</kbd> (<kbd>Ctrl+Enter</kbd> on Windows) pressed after the text is inserted, to send a message in Slack or run a command in a terminal. The key is only pressed once the app has actually received the text, and never when re-inserting a recent dictation.

- **Cohere Transcribe model** (macOS and Windows): Cohere Transcribe 2.0 Nano, a 450M-parameter model that is very accurate in 14 languages (including English, French, German, Spanish, Italian, Portuguese, Japanese and Chinese), about 530 MB on macOS and 690 MB on Windows. It can't translate. On Windows it needs a language: with **Auto-detect**, your Windows display language is used. The Windows build runs a community export for sherpa-onnx, since Cohere publishes none.
- **Canary model** (macOS and Windows): NVIDIA Canary transcribes and **translates to English**, the first fast alternative to Whisper for translation. macOS runs Canary 1B v2 (25 European languages, about 600 MB, still beta in FluidAudio); Windows runs Canary 180M Flash (English, Spanish, German and French, about 210 MB). Canary does not detect the language: pick one in **Dictation language**, otherwise your system language is used (English if Canary doesn't know it).
- **Compact turbo model** (macOS): `large-v3-turbo compact`, a compressed build of `large-v3-turbo` at 632 MB instead of 1.6 GB, with nearly the same accuracy. Pick it in **Settings → Model** if disk space matters. Windows already uses a compressed turbo (550 MB).

### Changed
- **Default shortcut** (macOS and Windows): dictation now starts with <kbd>⌥Space</kbd> (<kbd>Alt+Space</kbd> on Windows) instead of <kbd>⌃⌥D</kbd> / <kbd>Ctrl+Alt+D</kbd> on a fresh install. If you already use WisperKit, your current shortcut is kept; change it in **Settings → Keyboard**.
- **More dictation languages** (macOS and Windows): **Dictation language** and the per-app language now offer 30 languages instead of English and French only: the 25 European languages of Parakeet and Canary, plus Arabic, Chinese, Japanese, Korean and Vietnamese. Choosing yours avoids detection mistakes and tells Canary which language you speak.
- **Reliable paste** (macOS and Windows): your previous clipboard is now restored once the app has actually read the dictation, instead of after a fixed one-second delay. A slow or busy app no longer pastes your old clipboard instead of what you said.
- **Vocabulary** (macOS and Windows): words are now also recognized when slightly misheard or split in two (`eldric` → `eldriic`, `charge b` → `ChargeBee`), which matters most with Parakeet, the default model, since it can't be told your words in advance. Matching is deliberately cautious: words of five letters or more, one mistake allowed (two from nine letters), and plurals or longer words are left alone.
- **Vocabulary** (macOS and Windows): the page is now a list instead of a text box. Each row reads “When I hear” → “Write”: leave the right side empty to keep a word's spelling, fill it to fix a word, or click the eraser to remove the word from the text. Your existing vocabulary shows up as is.

## [0.4.0] - 2026-12-09

### Added
- **Parakeet model** (macOS and Windows): NVIDIA's Parakeet TDT 0.6B, an alternative to Whisper that is faster and often more accurate, in 25 European languages including English and French. It is now the **default model** for new installs; if you already downloaded `large-v3-turbo`, it stays your model. macOS runs Parakeet Ultra (a post-trained v3, about 630 MB) on the Neural Engine through [FluidAudio](https://github.com/FluidInference/FluidAudio); Windows runs Parakeet v3 (int8, about 670 MB) on the CPU through [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx). Parakeet can't translate: **Translate to English** is greyed out while it is the active model.
- **Vocabulary** (macOS and Windows): a new **Vocabulary** page in the settings for the names, acronyms and jargon WisperKit should get right, one per line. A word (`KQL`) is always written with your spelling and capitalization, and Whisper models also listen for it; a replacement (`edr -> EDR`) fixes what the model keeps mishearing, and an empty right side deletes a word.
- **Voice commands** (macOS and Windows): say “new line”, “new paragraph”, “comma”, “question mark”, “exclamation mark”, or “period” and “colon” at the end of a sentence (in French: « nouvelle ligne », « virgule », « point d'interrogation », « point »…). “Delete that” (« supprime ça ») discards what you said before it, or, said on its own, erases the dictation you just inserted (within two minutes). Can be turned off in **Settings → General**.
- **Recent dictations** (macOS and Windows): the menu lists your last five dictations; click one to insert it again at the cursor. They are kept in memory only and forgotten when WisperKit quits.
- **Per-app settings** (macOS and Windows): a new **Apps** page sets the language, the insert method (paste or type) and translation for specific apps, applied when a dictation starts in them — for example French in Slack, English and typing in a terminal.
- **Live preview** (macOS and Windows): the text appears under the indicator while you speak, refreshed about every second. Turn it off in **Settings → General** to save processor time.
- **Microphone choice** (macOS and Windows): pick the microphone in **Settings → General**, for example the built-in one so Bluetooth headphones stay in high quality. If it is unplugged, WisperKit falls back to the system default.

### Changed
- **Silence trimming** (macOS and Windows): the silence before and after your speech is cut before transcription, which makes it faster and avoids made-up sentences; a recording with no voice at all is dropped without transcribing.

## [0.3.0] - 2026-11-27

Updating from 0.2.1 or earlier is manual (download the new version, or `brew upgrade --cask wisperkit`); from 0.3.0 on, WisperKit updates itself.

### Added
- **Updates** (macOS and Windows): WisperKit checks GitHub once a day for a new version and offers it in its menu (**Update available**); on Windows a notification also appears once per version. One click downloads, verifies and installs it, then WisperKit reopens with your settings and models. Turn the check off or run it by hand in **Settings → General → Updates** (macOS) or **Settings → About** (Windows).
- macOS updates use [Sparkle](https://sparkle-project.org) with EdDSA-signed archives; Windows installers must match a SHA-256 listed in an ECDSA-signed manifest. The signing keys never leave the release machine.

### Changed
- **Privacy**: besides the model download, the update check is now the only network request (no data sent, can be turned off).
- **Homebrew**: the cask is marked `auto_updates`, since WisperKit updates itself.
- **Windows**: the diagnostic log uses local time with the date, instead of UTC time only.

### Fixed
- **Windows**: models could not be downloaded (the download never completed).

## [0.2.1] - 2026-11-27

### Fixed
- **Windows**: the app quit right after launch and no icon appeared in the notification area (the tray icon library could not convert the rendered icon).
- **Windows**: the wave indicator barely moved with a normal voice. Windows delivers the raw microphone signal with no gain control, often 15–25 dB quieter than macOS; the level now adapts to the microphone's noise floor and your voice. The peak and noise levels of each dictation are written to the diagnostic log.

### Changed
- **Windows installer**: dark look matching the app (black background, violet halo, the recording wave), welcome page with what WisperKit does and where to find it.
- **Windows installer**: install for yourself (default, no admin rights) or for all users (admin, Program Files); a running WisperKit is closed before updating, a previous copy in the other scope is removed, the start-at-sign-in entry is checked after install, a missing executable (antivirus) is reported, and the uninstaller offers to delete the downloaded models and settings. Optional desktop shortcut. Setup log in `%TEMP%`.

## [0.2.0] - 2026-11-07

### Added
- **Windows version** (Windows 10/11, x64 and ARM64): notification-area app in C# / WPF with the same features as macOS — global shortcut (Ctrl+Alt+D, toggle or hold, Esc to cancel), whisper.cpp transcription on CPU or GPU (Vulkan), auto-insert by paste or clipboard-free typing (kept out of the Win+V history), wave indicator, English/French settings and first-launch guide.
- Per-user installer (no admin rights) and winget manifests.
- **Translate to English** (macOS and Windows): speak any language and get English text, using Whisper's translation task, or forced English output with `large-v3-turbo`.

### Changed
- The dictation language now defaults to **auto-detect** on both platforms, so the text comes out in the language you speak.

## [0.1.0] - 2026-11-06

First public release.

### Added
- Menu bar app with a global dictation shortcut (<kbd>⌃⌥D</kbd> by default), toggle or push-to-talk, <kbd>Esc</kbd> to cancel.
- On-device transcription with Whisper through WhisperKit (Core ML / Neural Engine); `large-v3-turbo` by default, `large-v3`, `small` and `base` available.
- Auto-insert at the cursor in any app (native, Chromium and Electron), with clipboard restore; pasted text is flagged as transient for clipboard managers.
- "Never use the clipboard" mode that types the text key by key.
- English interface by default, French available, switchable instantly from the settings.
- Floating recording indicator: voice-reactive waves, timer, transcribing state.
- Settings window: general, model downloads, keyboard, permissions, and a first-launch welcome guide.
- Diagnostic log at `~/Library/Logs/WisperKit/wisperkit.log`.

### Installation
- Signed DMG on GitHub Releases and a Homebrew cask (`brew tap eldriic/tap && brew trust eldriic/tap && brew install --cask wisperkit`).

[0.4.0]: https://github.com/eldriic/WisperKit/releases/tag/v0.4.0
[0.3.0]: https://github.com/eldriic/WisperKit/releases/tag/v0.3.0
[0.2.1]: https://github.com/eldriic/WisperKit/releases/tag/v0.2.1
[0.2.0]: https://github.com/eldriic/WisperKit/releases/tag/v0.2.0
[0.1.0]: https://github.com/eldriic/WisperKit/releases/tag/v0.1.0
