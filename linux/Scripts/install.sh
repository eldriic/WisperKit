#!/usr/bin/env bash
# Compile WisperKit et l'installe pour l'utilisateur courant (sans droits administrateur) :
#   ~/.local/bin/wisperkit, lanceur d'applications et icône.
#   ./Scripts/install.sh               compile avec le GPU (Vulkan) et l'indicateur à l'écran
#   ./Scripts/install.sh --cpu         sans Vulkan (pas besoin de glslc)
#   ./Scripts/install.sh --uninstall   retire WisperKit (les modèles et réglages sont gardés)
set -euo pipefail
cd "$(dirname "$0")/.."

BIN="$HOME/.local/bin"
APPS="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
ICONS="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps"

if [[ "${1:-}" == "--uninstall" ]]; then
  "$BIN/wisperkit" quit 2>/dev/null || true
  rm -f "$BIN/wisperkit" "$APPS/com.eldriic.WisperKit.desktop" "$ICONS/wisperkit.png" \
        "${XDG_CONFIG_HOME:-$HOME/.config}/autostart/wisperkit.desktop"
  echo "WisperKit removed. Models and settings are kept in ~/.local/share/wisperkit and ~/.config/wisperkit."
  exit 0
fi

FEATURES=()
if [[ "${1:-}" == "--cpu" ]]; then
  FEATURES=(--no-default-features --features layer-shell)
fi

cargo build --release "${FEATURES[@]}"

# Une instance en cours garde l'ancien binaire ouvert : on la ferme et on la relance après.
RUNNING=0
if [[ -x "$BIN/wisperkit" ]] && "$BIN/wisperkit" status >/dev/null 2>&1; then
  RUNNING=1
  "$BIN/wisperkit" quit || true
  sleep 0.5
fi

install -Dm755 target/release/wisperkit "$BIN/wisperkit"
install -Dm644 data/com.eldriic.WisperKit.desktop "$APPS/com.eldriic.WisperKit.desktop"
install -Dm644 assets/icon-256.png "$ICONS/wisperkit.png"
update-desktop-database "$APPS" 2>/dev/null || true
gtk-update-icon-cache -q "${ICONS%/256x256/apps}" 2>/dev/null || true

echo "Installed $BIN/wisperkit"
case ":$PATH:" in *":$BIN:"*) ;; *) echo "Note: $BIN is not in your PATH." ;; esac

MISSING=()
for tool in wl-copy wtype; do command -v "$tool" >/dev/null || MISSING+=("$tool"); done
if [[ ${#MISSING[@]} -gt 0 ]]; then
  echo "Recommended for inserting text: sudo apt install ${MISSING[*]/wl-copy/wl-clipboard}"
fi

if [[ $RUNNING == 1 ]]; then
  nohup "$BIN/wisperkit" --background >/dev/null 2>&1 &
  echo "WisperKit restarted."
fi
