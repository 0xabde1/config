#!/bin/bash
# Usage : apply.sh [fichier.json]  — installe un design Bar Studio et recharge tout.
set -euo pipefail
DIR="$HOME/.config/sketchybar"
if [ "${1:-}" != "" ]; then
  cp "$DIR/studio.json" "$DIR/studio.json.prev"
  cp "$1" "$DIR/studio.json"
  # La page Bar Studio ignore certains widgets (ex. `menus`) : on les reprend
  # de l'ancien design, juste après le même voisin, dans le même îlot que lui.
  python3 - "$DIR/studio.json.prev" "$DIR/studio.json" <<'PY'
import json, sys
old, new = (json.load(open(p)) for p in sys.argv[1:3])
ids = [w["id"] for w in new["widgets"]]
prev = None
for w in old["widgets"]:
    if w["id"] not in ids:
        w = dict(w)
        at = ids.index(prev) + 1 if prev in ids else len(ids)
        w.pop("group", None)
        if prev in ids:
            n = new["widgets"][at - 1]
            w["side"] = n["side"]
            if "group" in n: w["group"] = n["group"]
        new["widgets"].insert(at, w); ids.insert(at, w["id"])
    prev = w["id"]
json.dump(new, open(sys.argv[2], "w"), indent=2, ensure_ascii=False)
PY
fi
# Espace en haut d'AeroSpace calculé depuis la hauteur de la barre
read -r EXT MAC < <(python3 -c '
import json; c=json.load(open("'"$DIR"'/studio.json"))["bar"]
b=c["yOffset"]+c["height"]; print(b+8, max(0, b+8-37))')
sed -i '' -E "s|^    outer.top *=.*|    outer.top        = [{ monitor.\"Built-in\" = $MAC }, $EXT]   # géré par sketchybar/apply.sh|" "$HOME/.aerospace.toml"
aerospace reload-config
brew services restart sketchybar >/dev/null
echo "appliqué : externe=$EXT intégré=$MAC"
