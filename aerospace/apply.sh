#!/bin/bash
# Usage : aerospace-apply.sh fichier.toml — installe une config aero·studio (avec retour arrière si invalide)
set -uo pipefail
SRC="$1"; DST="$HOME/.aerospace.toml"; BAK="$DST.bak-$(date +%Y%m%d-%H%M%S)"
cp "$DST" "$BAK"
cp "$SRC" "$DST"
if ! aerospace reload-config --dry-run; then
  cp "$BAK" "$DST"; echo "config invalide : ancienne config restaurée ($BAK)"; exit 1
fi
aerospace reload-config
"$HOME/.config/sketchybar/apply.sh" >/dev/null   # recale outer.top sur la barre
echo "appliqué (sauvegarde : $BAK)"
