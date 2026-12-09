<div align="center">

<img src="docs/brand/icon-256.png" width="128" alt="WisperKit icon">

# WisperKit

**Private, on-device dictation for macOS and Windows — press a shortcut, speak, and your words appear wherever your cursor is.**

[![Release](https://img.shields.io/github/v/release/eldriic/WisperKit?style=flat-square)](https://github.com/eldriic/WisperKit/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/eldriic/WisperKit/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/eldriic/WisperKit/actions/workflows/ci.yml)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-black?style=flat-square&logo=apple)
![Windows 10/11](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?style=flat-square&logo=windows)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue?style=flat-square)](LICENSE)

<img src="docs/images/hud-voix.png" width="420" alt="WisperKit recording indicator">

**[wisperkit.eldriic.com](https://wisperkit.eldriic.com)**

[Install](#install) · [Windows](#windows) · [Usage](#usage) · [Updates](#updates) · [Privacy](#privacy) · [Troubleshooting](#troubleshooting) · [Uninstall](#uninstall) · [Code signing](#code-signing-policy) · [Build from source](#build-from-source) · [En français](#en-français)

</div>

---

WisperKit lives in your menu bar (or the notification area on Windows). Hit <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd> (<kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>D</kbd> on Windows), talk, hit it again: [OpenAI Whisper](https://github.com/openai/whisper) transcribes your voice **locally** — on the Neural Engine via [WhisperKit by Argmax](https://github.com/argmaxinc/WhisperKit) on a Mac, via [whisper.cpp](https://github.com/ggerganov/whisper.cpp) on Windows — and the text is typed straight into the app you were using: a chat with an AI assistant, an email, your editor, a terminal.

No account, no subscription, no audio ever leaves your computer.

## Features

- **Dictate anywhere** — a global shortcut works in every app; the text is pasted at the cursor, and your clipboard is restored once the app has read it.
- **Fast and accurate** — `Parakeet` runs on the Neural Engine and transcribes a few seconds of speech in about 1–3 s, with the model kept warm in memory.
- **Toggle or push-to-talk** — press once to start and once to stop, or hold the shortcut while you speak. <kbd>Esc</kbd> cancels.
- **Live indicator** — a small floating pill with waves that follow your voice, a timer while listening and a distinct state while transcribing.
- **Multiple models** — switch between NVIDIA's `Parakeet` (default: fastest, 25 European languages, no translation) and Whisper's `large-v3-turbo`, `large-v3`, `small` and `base` (any language, translation to English) from the settings, downloads included.
- **Speak any language, get English text** — turn on **Translate to English** and WisperKit writes your words in English, whatever language you speak (French, Spanish, German… all the [languages Whisper understands](https://github.com/openai/whisper#available-models-and-languages)). Leave it off and the text stays in the language you spoke, detected automatically.
- **Voice commands** — say “new line”, “comma”, “question mark”… or “delete that” to erase what you just dictated. French works too (« nouvelle ligne », « virgule », « supprime ça »).
- **See it as you speak** — a live preview of the text under the indicator.
- **Per-app settings** — French in Slack, English and typing in your terminal: set language, insert method, translation, and whether to press Return afterwards, per app.
- **Recent dictations** — the last five, in memory only, one click to insert again.
- **Your vocabulary** — teach WisperKit the names, acronyms and jargon it should spell your way (`KQL`), even when slightly misheard, and fix what it keeps mishearing (`edr -> EDR`).
- **Clipboard-free mode** — optionally types the text key by key so your clipboard is never touched (pasted text is also flagged so clipboard managers skip it).
- **English and French interface** — switch instantly in the settings.
- **Updates itself** — a daily check, one click to install, signed and verified.
- **Native and light** — SwiftUI on macOS, WPF on Windows; no Python, no Electron.

<p align="center">
  <img src="docs/images/menu.png" width="280" alt="Menu bar">
  &nbsp;
  <img src="docs/images/settings-general.png" width="520" alt="Settings">
</p>

## Install

Requirements: **macOS 15 Sequoia or later** on **Apple Silicon** (M1 or newer), ~1 GB of free disk space for the default model.

### Homebrew (recommended)

```bash
brew tap eldriic/tap
brew trust eldriic/tap        # Homebrew asks you to trust third-party taps once
brew install --cask wisperkit
```

Updates: WisperKit checks for new versions once a day and installs them from its menu (**Update available**). `brew upgrade --cask wisperkit` works too.

### Manual download

1. Download [`WisperKit.dmg`](https://github.com/eldriic/WisperKit/releases/latest/download/WisperKit.dmg) from the latest release.
2. Open it and drag **WisperKit** into **Applications**.
3. Launch WisperKit. Because the app is not notarized by Apple (see [why](#why-is-the-app-not-notarized)), macOS blocks the first launch:
   open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to WisperKit, then confirm.

   Or, from a terminal:

   ```bash
   xattr -dr com.apple.quarantine /Applications/WisperKit.app
   ```

### First launch

A welcome window walks you through setup:

1. **Microphone** — allow it when macOS asks.
2. **Accessibility** — needed to type the text into other apps. Click **Open Settings** and enable WisperKit. Without it, WisperKit still works but only copies the text to your clipboard.
3. **Model** — `Parakeet` (~630 MB) downloads once from Hugging Face; progress is shown in the menu.
4. Put your cursor anywhere, press <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd>, speak, press it again. Done.

<p align="center"><img src="docs/images/settings-permissions.png" width="560" alt="Welcome and permissions"></p>

## Windows

WisperKit for Windows is a native tray app with the same features: global shortcut (<kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>D</kbd> by default), auto-insert or clipboard-free typing, the wave indicator, English/French interface and the same models via [whisper.cpp](https://github.com/ggerganov/whisper.cpp) — on the CPU or the GPU through Vulkan (NVIDIA, AMD, Intel).

Requirements: **Windows 10 (1809) or 11**, x64 or ARM64, ~1 GB of free disk space for the default model.

1. Download [`WisperKit-Setup-x64.exe`](https://github.com/eldriic/WisperKit/releases/latest/download/WisperKit-Setup-x64.exe) (or [`WisperKit-Setup-arm64.exe`](https://github.com/eldriic/WisperKit/releases/latest/download/WisperKit-Setup-arm64.exe) on a Snapdragon PC).
2. The installer isn't signed yet: Edge and Chrome may hold it as *not commonly downloaded*. Open the downloads list (<kbd>Ctrl</kbd> <kbd>J</kbd>) and choose **Keep**.
3. Run it. If **SmartScreen** warns you, click **More info → Run anyway**. It installs for you only by default (no administrator rights); choose **Install for all users** in the first dialog to put it in Program Files instead.
4. A welcome window opens: the model (`Parakeet`, ~670 MB) downloads once, then press <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>D</kbd> anywhere.

<p align="center"><img src="docs/images/windows-settings-general.png" width="560" alt="WisperKit for Windows: welcome guide and settings"></p>

WisperKit lives in the notification area (click the icon for the menu). No Accessibility permission is needed on Windows; if the microphone is blocked, the welcome window links to **Settings → Privacy → Microphone**. Text can't be inserted into apps running as administrator. If transcription crashes or produces nonsense, turn off **Use the graphics card (Vulkan)** in **Settings → Model**. Diagnostic log: `%LOCALAPPDATA%\WisperKit\Logs\wisperkit.log`.

`winget install eldriic.WisperKit` will be available once the package is accepted in the winget repository.

## Usage

| Action | Default |
| --- | --- |
| Start / stop dictation | <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd> on macOS, <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>D</kbd> on Windows (change it in **Settings → Keyboard**) |
| Cancel while listening | <kbd>Esc</kbd> |
| Push-to-talk | **Settings → Keyboard → Mode → Hold** |
| Copy the last dictation | WisperKit menu → **Last dictation** |

Settings cover the interface language (English or French), the microphone, your vocabulary, per-app settings, voice commands, the live preview, auto-insert, clipboard-free typing, clipboard restore, dictation language (auto-detect by default, or forced English/French), translation to English, sounds, the on-screen indicator, launch at login and updates.

### Models

| Model | macOS | Windows | Best for |
| --- | --: | --: | --- |
| `Parakeet` *(default)* | 630 MB | 670 MB | Fastest; 25 European languages, no translation |
| `large-v3-turbo` | 1.6 GB | 550 MB | Other languages, translation to English |
| `large-v3` | 3 GB | 1.1 GB | Maximum accuracy, slower |
| `small` | 480 MB | 470 MB | Older or low-memory computers |
| `base` | 140 MB | 140 MB | Quick tests |

macOS runs Core ML models on the Neural Engine, stored in `~/Library/Application Support/WisperKit/Models`. Windows runs quantized whisper.cpp models on the CPU or the GPU (Vulkan), stored in `%LOCALAPPDATA%\WisperKit\Models`.

`Parakeet` is NVIDIA's [Parakeet TDT 0.6B](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) (CC BY 4.0), not Whisper: it detects the language itself among 25 European ones (English, French, German, Spanish, Italian…) and can't translate, so **Translate to English** is greyed out while it is active. macOS uses [Parakeet Ultra](https://huggingface.co/FluidInference/parakeet-ultra-coreml), a post-trained version, on the Neural Engine; Windows uses the [v3 int8 export](https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8) on the CPU.

## Updates

WisperKit checks GitHub once a day for a new version and offers it in its menu (**Update available**; on Windows, a notification too). One click downloads it, verifies its signature, installs it and reopens WisperKit with your settings and models. Turn the check off or run it by hand in **Settings → General → Updates** (macOS) or **Settings → About** (Windows). With Homebrew, `brew upgrade --cask wisperkit` works too.

Automatic updates start with 0.3.0: from an earlier version, install the new one once by hand.

## Privacy

- Audio is recorded in memory, transcribed on your computer and discarded. Nothing is uploaded, logged or kept.
- Network access is limited to the one-time model download from [Hugging Face](https://huggingface.co/argmaxinc/whisperkit-coreml) and a daily update check against this repository's GitHub releases. The check sends nothing but the request itself; turn it off in **Settings → General → Updates** (macOS) or **Settings → About** (Windows).
- Updates are verified before they are installed: the macOS update is signed with an EdDSA key ([Sparkle](https://sparkle-project.org)), the Windows installer must match a SHA-256 signed with an ECDSA key. Neither key is stored on GitHub.
- No analytics, no telemetry, no account.

## Troubleshooting

<details>
<summary><b>The text is copied but not pasted into the app</b></summary>

WisperKit needs the **Accessibility** permission to type into other apps, and macOS sometimes keeps a stale entry after an update. Reset it:

```bash
tccutil reset Accessibility com.eldriic.wisperkit
tccutil reset PostEvent com.eldriic.wisperkit
```

Then relaunch WisperKit and enable it again from **Settings → Permissions**.
A diagnostic log is written to `~/Library/Logs/WisperKit/wisperkit.log` (`envoiTouches=` / `axTrusted=` show the permission state at each dictation).

</details>

<details>
<summary><b>Nothing happens when I press the shortcut</b></summary>

Check the menu bar icon: the model may still be downloading or loading. Another app may also use <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd> — pick another shortcut in **Settings → Keyboard**.

</details>

<details>
<summary><b>Some words are wrong</b></summary>

Force the language in **Settings → General → Dictation language** instead of auto-detect, and prefer `large-v3-turbo` or `large-v3`. A good microphone close to your mouth helps a lot.

</details>

<details>
<summary><b>The translation to English isn't perfect</b></summary>

`large-v3` gives the best translations. `Parakeet`, the default, can't translate: pick a Whisper model. `large-v3-turbo` wasn't trained on Whisper's translation task, so WisperKit makes it write directly in English instead — it works well for everyday sentences but can be less faithful on long or technical dictations.

</details>

<details>
<summary><b id="why-is-the-app-not-notarized">Why is the app not notarized?</b></summary>

Notarization requires a paid Apple Developer account. WisperKit releases are signed with a stable self-signed certificate instead: Gatekeeper asks for confirmation once, and macOS keeps your permissions across updates. The Homebrew cask removes the quarantine flag for you.

</details>

<details>
<summary><b>Windows: the download doesn't appear</b></summary>

The installer isn't signed yet, so Edge and Chrome may keep it aside as *not commonly downloaded* instead of saving it. Open the downloads list with <kbd>Ctrl</kbd> <kbd>J</kbd> and choose **Keep** (in Edge, the **…** menu next to the file). If Microsoft Defender removed it, restore it from **Windows Security → Protection history**.

</details>

## Uninstall

**macOS** — `brew uninstall --zap --cask wisperkit` removes the app, its models, settings and log. Without Homebrew, quit WisperKit, move it to the Trash and delete `~/Library/Application Support/WisperKit`.

**Windows** — **Settings → Apps → Installed apps → WisperKit → Uninstall**. The uninstaller offers to delete the downloaded models and your settings.

## Code signing policy

Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org).

Windows installers are built from this repository by GitHub Actions ([`windows.yml`](.github/workflows/windows.yml)) and signed only after a manual approval of each release. Signing starts with the first release after the project is accepted by SignPath Foundation; installers released before that are unsigned. macOS releases are signed separately (see [why the app is not notarized](#why-is-the-app-not-notarized)).

- Committers and reviewers: [eldriic](https://github.com/eldriic)
- Approvers: [eldriic](https://github.com/eldriic)

Privacy: WisperKit only contacts Hugging Face to download the models you choose and GitHub once a day to check for updates (which you can turn off). Audio and text never leave your computer. See [Privacy](#privacy).

## Build from source

**macOS** — requires Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/eldriic/WisperKit.git && cd WisperKit
swift test                     # core tests
./Scripts/build.sh --install   # builds WisperKit.app and installs it into /Applications
```

`build.sh` signs with a local code-signing certificate named **WisperKit Dev** if one exists in your keychain (otherwise ad-hoc). A stable signature lets macOS keep the Accessibility permission between builds; with ad-hoc signing you'll have to grant it again after each build.

**Windows** — requires the [.NET 10 SDK](https://dotnet.microsoft.com/download). The app can be built (not run) from macOS too.

```bash
cd windows
dotnet test tests/WisperKit.Core.Tests
dotnet publish src/WisperKit.App -c Release -r win-x64 --self-contained -o publish/x64
```

The installer is built with [Inno Setup](https://jrsoftware.org/isinfo.php) (`installer/WisperKit.iss`) by the Windows CI, which also renders every screen to PNG (`WisperKit.exe --snapshots <dir>`). French translations are shared with the macOS app: `python3 windows/Scripts/sync-strings.py`.

<details>
<summary>Project layout</summary>

```
Sources/WisperKitCore/   Audio capture, Whisper transcription, dictation state machine, text insertion
App/WisperKit/           SwiftUI menu bar app, settings window, recording indicator, Sparkle updater
Tests/                   Swift Testing suites (WK_INTEGRATION=1 runs a real transcription)
Scripts/                 build.sh (build/install), release.sh (DMG, appcast, cask), sign-windows-update.sh
Casks/                   Homebrew cask (template and generated)
windows/                 Windows app: WisperKit.Core (portable, tested on macOS too), WisperKit.App (WPF), installer, winget
site/                    wisperkit.eldriic.com (static HTML/CSS/JS, deployed by Vercel)
docs/                    Icon and screenshots used by this README
```

Debug builds also accept `--snapshots <dir>` (renders every screen to PNG) and `--selftest <seconds> [--paste <bundle id>]` (microphone → model → clipboard, end to end).

</details>

## Contributing

Issues and pull requests are welcome — bug reports, new translations (add a `<lang>.lproj/Localizable.strings`), new features. Please run `swift test` (and `dotnet test` in `windows/` for Windows changes) before opening a PR; behaviour changes should land on both platforms.

## About this project

WisperKit was **vibe-coded**: designed and built through conversation with an AI coding assistant, then tested on a real Mac and a Windows PC. The code is reviewed and covered by tests, but treat it as a personal tool shared in the open rather than a polished commercial product.

## Credits

- [Whisper](https://github.com/openai/whisper) by OpenAI — speech recognition models (MIT)
- [WhisperKit](https://github.com/argmaxinc/WhisperKit) by Argmax — Core ML inference on Apple Silicon (MIT)
- [Parakeet TDT](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) by NVIDIA (CC BY 4.0) and [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) by Moondream — speech recognition models; [FluidAudio](https://github.com/FluidInference/FluidAudio) (Apache 2.0) on macOS, [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) (Apache 2.0) on Windows
- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) by Sindre Sorhus — global shortcut recorder (MIT)
- [Sparkle](https://sparkle-project.org) — macOS updates (MIT)
- Windows: [whisper.cpp](https://github.com/ggerganov/whisper.cpp) (MIT), [Whisper.net](https://github.com/sandrohanea/whisper.net) (MIT), [NAudio](https://github.com/naudio/NAudio) (MIT), [H.NotifyIcon](https://github.com/HavenDV/H.NotifyIcon) (MIT)

## License

[MIT](LICENSE) © 2026 eldriic

---

## En français

**WisperKit** est une app de dictée pour macOS et Windows, 100 % locale : un raccourci (<kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd>), tu parles, et le texte s'écrit tout seul là où se trouve ton curseur. La transcription utilise Whisper sur ta machine (Neural Engine du Mac, CPU ou carte graphique sur PC) : aucun son ne quitte l'ordinateur.

Site : [wisperkit.eldriic.com](https://wisperkit.eldriic.com).

**Installation** : `brew tap eldriic/tap && brew trust eldriic/tap && brew install --cask wisperkit`, ou télécharge le DMG de la [dernière version](https://github.com/eldriic/WisperKit/releases/latest), glisse l'app dans Applications, puis au premier lancement va dans **Réglages Système → Confidentialité et sécurité → Ouvrir quand même**. Une fenêtre d'accueil te guide ensuite : micro, Accessibilité (pour écrire au curseur), téléchargement du modèle (Parakeet, ~630 Mo, une seule fois). L'interface est en anglais par défaut : passe-la en français dans **Settings → General → Interface language**.

**Mises à jour** : WisperKit vérifie une fois par jour s'il existe une nouvelle version (requête vers GitHub, rien d'autre n'est envoyé ; désactivable dans **Réglages → Général → Mises à jour** sur Mac, **Réglages → À propos** sur Windows) et propose de l'installer depuis son menu. La mise à jour est signée et vérifiée avant installation.

**Traduction** : active **Traduire en anglais** et parle dans ta langue, le texte s'écrit directement en anglais. Option désactivée, le texte reste dans la langue parlée (détectée automatiquement).

**Commandes vocales** : « nouvelle ligne », « nouveau paragraphe », « virgule », « point d'interrogation », « point » en fin de phrase ; « supprime ça » efface ce qui précède, ou, dit seul, la dictée que tu viens d'insérer. **Réglages → Apps** règle langue, insertion, traduction et envoi avec ↩ par app. Le menu garde tes 5 dernières dictées (en mémoire seulement) pour les réinsérer, et l'indicateur affiche le texte pendant que tu parles.

**Vocabulaire** : dans **Réglages → Vocabulaire**, un mot par ligne (`KQL`) pour qu'il soit toujours écrit ainsi, même légèrement mal entendu, ou un remplacement (`edr -> EDR`) pour corriger ce que le modèle entend mal. Le micro se choisit dans **Réglages → Général**.

**Windows** : télécharge [`WisperKit-Setup-x64.exe`](https://github.com/eldriic/WisperKit/releases/latest/download/WisperKit-Setup-x64.exe) (ou [`-arm64`](https://github.com/eldriic/WisperKit/releases/latest/download/WisperKit-Setup-arm64.exe) sur un PC Snapdragon), lance-le (sans droits administrateur, ou pour tous les utilisateurs au choix), puis si SmartScreen s'affiche : **Informations complémentaires → Exécuter quand même**. L'installeur n'étant pas encore signé, Edge ou Chrome peuvent retenir le téléchargement : ouvre la liste des téléchargements (<kbd>Ctrl</kbd> <kbd>J</kbd>) et choisis **Conserver**. Raccourci par défaut : <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>D</kbd>.

Projet *vibe-codé* (construit en dialoguant avec un assistant de code IA), partagé tel quel sous licence MIT.
