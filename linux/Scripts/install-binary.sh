#!/usr/bin/env bash
# Installe WisperKit depuis l'archive téléchargée, pour l'utilisateur courant (sans sudo).
#   ./install.sh               installe ou met à jour
#   ./install.sh --uninstall   retire WisperKit (les modèles et réglages sont gardés)
set -euo pipefail
cd "$(dirname "$0")"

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

RUNNING=0
if [[ -x "$BIN/wisperkit" ]] && "$BIN/wisperkit" status >/dev/null 2>&1; then
  RUNNING=1
  "$BIN/wisperkit" quit || true
  sleep 0.5
fi

install -Dm755 wisperkit "$BIN/wisperkit"
install -Dm644 com.eldriic.WisperKit.desktop "$APPS/com.eldriic.WisperKit.desktop"
install -Dm644 icon-256.png "$ICONS/wisperkit.png"
update-desktop-database "$APPS" 2>/dev/null || true

echo "Installed $BIN/wisperkit"
case ":$PATH:" in *":$BIN:"*) ;; *) echo "Note: $BIN is not in your PATH." ;; esac
if [[ $RUNNING == 1 ]]; then
  nohup "$BIN/wisperkit" --background >/dev/null 2>&1 &
  echo "WisperKit restarted."
else
  echo "Start it from your app launcher, or run: wisperkit"
fi
