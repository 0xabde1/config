#!/usr/bin/env bash
# Installe la config du dépôt 0xabde1/config sur une machine neuve.
#
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/0xabde1/config/main/install.sh)"
#   ./install.sh [options] [composants]
#
# Dans un vrai terminal, l'installation se déroule en plein écran : une scène
# d'ouverture, puis un tableau de bord (logo animé, journal, progression). À la
# sortie, le journal complet est réaffiché dans le terminal normal.
#
# Compatible avec le bash 3.2 livré par macOS : pas de tableaux associatifs, et
# toujours ${VAR} avant un caractère non-ASCII (bash 3.2 l'avale dans le nom).
set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/0xabde1/config.git}"
REPO_DIR="${REPO_DIR:-$HOME/.mac-config}"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="${BACKUP_DIR:-$HOME/.config-backup/$STAMP}"

ALL_COMPONENTS="shell ghostty aerospace sketchybar macos"
TAGLINE="tiling · barre · terminal · shell"
DRY_RUN=0
ASSUME_YES=0
ANIMATE=1       # indicateurs animés
WANT_FULL=1     # tableau de bord plein écran
INTRO=1         # scènes d'ouverture et de fin
SELECTED=""
SRC=""          # dossier du dépôt, fixé par locate_repo
WARNINGS=0
TODO=""         # étapes manuelles rappelées dans le bilan
STEP_N=0
STEP_TOTAL=0
STEP_NAME=""
PERCENT=0       # avancement réel
SHOWN=0         # avancement affiché, qui rattrape PERCENT image par image
SPIN_PID=""
TASK_LOG=""     # sortie de la tâche en cours, montrée seulement en cas d'échec
START_TIME=$SECONDS

# État du plein écran.
FULL=0          # 1 tant que l'écran alternatif est actif
ROWS=0
COLS=0
BAR_W=10        # largeur de la barre de progression
TRANSCRIPT=""   # journal rejoué à la sortie du plein écran
RESIZED=0
INTERRUPTED=0
DYING=0
MINI=()         # images de la planète de l'en-tête
MINI_N=0
MINI_I=0
TITLE_F=()      # images du reflet qui traverse le titre de l'en-tête
TITLE_N=0
SHINE_I=0
TICKS=0
TITLE_ART=""
RULE=""
HEADER_ROWS=7

# ───────────────────────────── affichage ─────────────────────────────

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != "dumb" ]; then
  B=$'\033[1m'; D=$'\033[2m'; R=$'\033[0m'
  RED=$'\033[31m'; GRN=$'\033[38;5;48m'; YLW=$'\033[33m'; CYN=$'\033[38;5;84m'
  WHT=$'\033[38;5;231m'
else
  B=""; D=""; R=""; RED=""; GRN=""; YLW=""; CYN=""; WHT=""
  ANIMATE=0
fi

# Dégradé de verts du logo (palette 256 couleurs), du plus sombre au plus vif.
GRADIENT="29 35 41 42 48 84"
SPINNER="⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏"
GC=""           # dernière couleur calculée par gradient_at

animated() { [ "$ANIMATE" -eq 1 ]; }
pause()    { if animated; then sleep "$1"; fi; }

# Place dans GC la couleur du dégradé à la position $1 sur $2 (sans sous-shell).
gradient_at() {
  if [ -z "$R" ]; then GC=""; return 0; fi
  # shellcheck disable=SC2086
  set -- "$1" "$2" $GRADIENT
  local pos="$1" span="$2" index
  shift 2
  index=$(( pos * $# / (span > 0 ? span : 1) ))
  if [ "$index" -ge "$#" ]; then index=$(( $# - 1 )); fi
  if [ "$index" -lt 0 ]; then index=0; fi
  shift "$index"
  GC=$'\033[38;5;'"$1"m
}

cursor_off()  { if animated; then printf '\033[?25l'; fi; }
cursor_on()   { if animated; then printf '\033[?25h'; fi; }
# En plein écran le curseur reste masqué, sauf pendant une question.
hide_cursor() { cursor_off; }
show_cursor() { if [ "$FULL" -eq 0 ]; then cursor_on; fi; }

# Ajoute une ligne au journal rejoué à la sortie du plein écran.
record() {
  if [ -n "$TRANSCRIPT" ]; then printf '%s\n' "$1" >>"$TRANSCRIPT"; fi
}

# Affiche une ligne et la garde dans le journal.
emit() {
  printf '%s\n' "$1"
  record "$1"
}

# La coche apparaît en blanc vif avant de prendre sa couleur.
ok() {
  if animated; then
    printf '  %s%s✓%s %s' "$B" "$WHT" "$R" "$*"
    tick
    sleep 0.05
    printf '\r\033[K'
  fi
  emit "  ${GRN}✓${R} $*"
}
info() { emit "  ${D}·${R} $*"; tick; }
warn() { emit "  ${YLW}!${R} $*"; WARNINGS=$((WARNINGS + 1)); }
todo() { TODO="${TODO}${1}"$'\n'; }

die() {
  if [ "$FULL" -eq 1 ] && [ "$INTRO" -eq 1 ] && [ "$DYING" -eq 0 ]; then
    DYING=1
    printf '\033[r\033[2J'
    scene fail "✗ échec" 7 red
  fi
  emit ""
  emit "  ${RED}${B}✗ $*${R}"
  exit 1
}

cleanup() {
  if [ -n "$SPIN_PID" ]; then kill "$SPIN_PID" 2>/dev/null || true; fi
  leave_fullscreen
  cursor_on
  if [ "$INTERRUPTED" -eq 1 ]; then printf '\n  %s✗ interrompu%s\n' "$RED$B" "$R"; fi
  if [ -n "$TASK_LOG" ]; then rm -f "$TASK_LOG"; fi
  return 0
}
trap cleanup EXIT
trap 'INTERRUPTED=1; exit 130' INT TERM
trap 'RESIZED=1' WINCH

# Écrit un texte lettre par lettre.
typewrite() {
  local text="$1" i=0
  if ! animated; then printf '%s' "$text"; return; fi
  while [ "$i" -lt "${#text}" ]; do
    printf '%s' "${text:$i:1}"
    sleep 0.012
    i=$((i + 1))
  done
}

# Trace une ligne de $1 caractères qui se dessine de gauche à droite en dégradé.
sweep() {
  local width="$1" i=0
  while [ "$i" -lt "$width" ]; do
    gradient_at "$i" "$width"
    printf '%s━' "$GC"
    if animated; then sleep 0.008; fi
    i=$((i + 1))
  done
  printf '%s\n' "$R"
}

# Bannière du mode ligne, et en-tête du journal rejoué après le plein écran.
banner() {
  local i=0 line
  hide_cursor
  printf '\n'
  while IFS= read -r line; do
    gradient_at "$((i + 1))" 6
    printf '%s%s%s%s\n' "$GC" "$B" "$line" "$R"
    pause 0.05
    i=$((i + 1))
  done <<'EOF'
                        ___ _
    ___ ___  _ __  / _(_) __ _
   / __/ _ \| '_ \| |_| |/ _` |
  | (_| (_) | | | |  _| | (_| |
   \___\___/|_| |_|_| |_|\__, |
                         |___/
EOF
  printf '  %s' "$D"
  typewrite "$TAGLINE"
  printf '%s\n\n' "$R"
  show_cursor
}

# Titre d'étape : la jauge se remplit segment par segment, puis le nom s'écrit.
step() {
  local i=1 line="  " seg
  STEP_N=$((STEP_N + 1))
  STEP_NAME="$*"
  PERCENT=$(( (STEP_N - 1) * 100 / STEP_TOTAL ))
  SHINE_I=0
  emit ""
  printf '  '
  while [ "$i" -le "$STEP_TOTAL" ]; do
    if [ "$i" -le "$STEP_N" ]; then
      gradient_at "$i" "$STEP_TOTAL"
      seg="${GC}━━"
    else
      seg="$R${D}──"
    fi
    printf '%s' "$seg"
    line="$line$seg"
    if [ "$i" -le "$STEP_N" ]; then tick; pause 0.03; fi
    i=$((i + 1))
  done
  printf '%s %s%s/%s%s  %s' "$R" "$D" "$STEP_N" "$STEP_TOTAL" "$R" "$B"
  typewrite "$*"
  printf '%s\n' "$R"
  record "$line$R $D$STEP_N/$STEP_TOTAL$R  $B$*$R"
  footer
}

# Exécute une commande, ou l'affiche seulement en mode --dry-run.
run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    emit "  $D\$ $*$R"
    tick
  else
    "$@"
  fi
}

# Place dans TRACK une glissière dont le curseur rebondit (image n° $1).
TRACK=""
bounce() {
  local n=$(( $1 % 12 )) i=0
  if [ "$n" -gt 6 ]; then n=$((12 - n)); fi
  TRACK=""
  while [ "$i" -lt 8 ]; do
    if [ "$i" -eq "$n" ] || [ "$i" -eq $((n + 1)) ]; then
      TRACK="$TRACK${GC}━"
    else
      TRACK="$TRACK$R${D}─"
    fi
    i=$((i + 1))
  done
  TRACK="$TRACK$R"
}

# Dessine une image de l'indicateur d'attente : roue, glissière, libellé, chrono.
spin_frame() {
  local frame="$1" label="$2" count="$3" elapsed="$4"
  gradient_at $((count % 6 + 1)) 6
  bounce "$count"
  printf '\r\033[K  %s%s%s %s %s' "$GC" "$frame" "$R" "$TRACK" "$label"
  if [ "$elapsed" -ge 3 ]; then printf ' %s%ss%s' "$D" "$elapsed" "$R"; fi
  tick
}

# spin "libellé" commande… : lance la commande en tâche de fond derrière un
# indicateur animé, puis affiche ✓ ou ✗. Renvoie le code de la commande ; sa
# sortie reste dans $TASK_LOG. La commande tourne dans un sous-shell : elle ne
# peut donc pas modifier les variables du script.
spin() {
  local label="$1" rc=0 began=$SECONDS frame count=0
  shift
  if [ "$DRY_RUN" -eq 1 ]; then
    emit "  $D\$ $*$R"
    if animated; then
      # Rien n'est lancé, mais l'indicateur tourne un instant pour l'aperçu.
      for frame in ⠋ ⠙ ⠹ ⠸; do
        spin_frame "$frame" "$label" "$count" 0
        count=$((count + 1))
        sleep 0.06
      done
      printf '\r\033[K'
    fi
    ok "$label"
    return 0
  fi
  [ -n "$TASK_LOG" ] || TASK_LOG="$(mktemp -t config-install.XXXXXX)"
  if ! animated; then
    "$@" >"$TASK_LOG" 2>&1 || rc=$?
  else
    "$@" >"$TASK_LOG" 2>&1 &
    SPIN_PID=$!
    hide_cursor
    while kill -0 "$SPIN_PID" 2>/dev/null; do
      for frame in $SPINNER; do
        kill -0 "$SPIN_PID" 2>/dev/null || break
        spin_frame "$frame" "$label" "$count" $((SECONDS - began))
        count=$((count + 1))
        sleep 0.08
      done
    done
    wait "$SPIN_PID" || rc=$?
    SPIN_PID=""
    printf '\r\033[K'
    show_cursor
  fi
  if [ "$rc" -eq 0 ]; then
    ok "$label"
  else
    emit "  ${RED}✗${R} $label"
  fi
  return "$rc"
}

# Comme spin, mais un échec arrête l'installation en montrant la fin du journal.
task() {
  local label="$1" line
  if ! spin "$@"; then
    tail -n 15 "$TASK_LOG" | while IFS= read -r line; do emit "    $D$line$R"; done
    die "échec : $label"
  fi
}

# Question oui/non lue sur le terminal, même quand le script arrive par curl.
confirm() {
  local answer
  [ "$ASSUME_YES" -eq 1 ] && return 0
  if ! ( : </dev/tty ) 2>/dev/null; then
    warn "pas de terminal pour demander « $1 » : étape passée (relance avec --yes pour l'accepter)"
    return 1
  fi
  printf '  %s?%s %s %s[o/N]%s ' "$CYN" "$R" "$1" "$D" "$R"
  cursor_on
  IFS= read -r answer </dev/tty || answer=""
  if [ "$FULL" -eq 1 ]; then cursor_off; fi
  record "  ${CYN}?${R} $1 $D[o/N]$R $answer"
  case "$answer" in o|O|oui|y|Y|yes) return 0 ;; *) return 1 ;; esac
}

usage() {
  cat <<EOF
Usage : install.sh [options] [composants]

Composants (tous par défaut) :
  shell       Oh My Zsh, Powerlevel10k, plugins, .zshrc, .aliases.zsh, .p10k.zsh
  ghostty     terminal Ghostty et sa config
  aerospace   gestionnaire de fenêtres AeroSpace et ses raccourcis
  sketchybar  barre SketchyBar, SbarLua, polices et outils des widgets
  macos       réglages système : barre de menus et Dock masqués, Mission Control

Options :
  -n, --dry-run        affiche ce qui serait fait, sans rien modifier
  -y, --yes            répond oui à toutes les questions
      --no-intro       plein écran, mais sans les scènes d'ouverture et de fin
      --no-fullscreen  affichage ligne à ligne, avec les indicateurs animés
      --no-anim        aucune animation (automatique hors terminal ou avec NO_COLOR)
  -h, --help           cette aide

Variables : REPO_URL, REPO_DIR (clone du dépôt), BACKUP_DIR (sauvegardes).
Sous Linux, seul le composant shell est installé.
EOF
}

# ───────────────────────────── utilitaires ─────────────────────────────

is_macos() { [ "$(uname -s)" = "Darwin" ]; }
have()     { command -v "$1" >/dev/null 2>&1; }
wants()    { case " $SELECTED " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

# Chemin affiché avec ~ à la place du dossier personnel.
short() {
  case "$1" in
    "$HOME"*) printf '~%s' "${1#"$HOME"}" ;;
    *)        printf '%s' "$1" ;;
  esac
}

# Copie l'existant dans BACKUP_DIR avant de l'écraser.
backup() {
  local target="$1" dest
  [ -e "$target" ] || [ -L "$target" ] || return 0
  dest="$BACKUP_DIR/${target#"$HOME"/}"
  run mkdir -p "$(dirname "$dest")"
  run cp -R "$target" "$dest"
  info "sauvegarde : $(short "$target") → $(short "$dest")"
}

install_file() {
  local src="$1" dst="$2"
  backup "$dst"
  run mkdir -p "$(dirname "$dst")"
  run cp "$src" "$dst"
  ok "$(short "$dst")"
}

git_clone_once() {
  local url="$1" dir="$2" name
  name="$(basename "$dir")"
  if [ -d "$dir" ]; then
    ok "$name déjà présent"
  else
    task "$name" git clone --quiet --depth=1 "$url" "$dir"
  fi
}

# ───────────────────────────── moteur des scènes ─────────────────────────────
# Le logo est celui du profil GitHub : une sphère tramée éclairée de côté, barrée
# du nom « 0xabde1 ». Il est recalculé à chaque image plutôt que stocké : la
# sphère est dessinée en points braille (2 × 4 par case) à travers une trame de
# Bayer, ce qui permet de faire tourner la lumière, de la déplacer et de la
# réduire. En awk, car bash 3.2 est trop lent ; chaque image n'envoie que les
# cases qui ont changé.

IFS= read -r -d '' CINEMA_AWK <<'AWK' || true
function at(r, c)      { return "\033[" r ";" c "H" }
function fg(n)         { return "\033[38;5;" n "m" }
function glyph()       { return G[int(rand() * NG) + 1] }
function lerp(a, b, t) { return a + (b - a) * t }
function ease(t)       { return t * t * (3 - 2 * t) }

function rep(s, n,   i, o) {
  o = ""
  for (i = 1; i <= n; i++) o = o s
  return o
}

# Envoie l'image en attente puis patiente.
function frame(delay) {
  FRAME++
  # L'habillage est redessiné à chaque image : étoiles filantes et ondes passent dessus.
  if (HUD) {
    hud(HUDCOL)
    out = out at(H - 1, W - 12) fg(HUDCOL) sprintf("0x%04x", (FRAME * 373) % 65536)
  }
  printf "%s", out
  out = ""
  fflush()
  # Pendant system(), awk ignore Ctrl-C : c'est sleep qui le reçoit et échoue.
  if (system("sleep " delay) != 0) exit 1
}

# Direction de la lumière pour un angle a autour de la sphère (0 = de face).
function light(a) {
  LX = sin(a) * 0.88
  LY = -0.47
  LZ = cos(a) * 0.88
}

# ── sphère tramée ──

function ball_reset() {
  split("", KIND); split("", NX); split("", NY); split("", NZ)
  split("", USED); split("", LAST); split("", MASK)
}

# Prépare une sphère haute de `rows` lignes, coin haut-gauche en (r0, c0).
# Pour chaque point : sa normale s'il est sur la sphère, sinon la force du halo.
function ball_init(r0, c0, rows,   n, half, x, y, k, nx, ny, d2, d, h) {
  BR0 = r0; BC0 = c0; BROWS = rows; BCOLS = rows * 2
  BN = n = rows * 4
  RCX = BC0 + BCOLS / 2; RCY = BR0 + BROWS / 2 - 0.5
  half = n / 2
  for (y = 0; y < n; y++)
    for (x = 0; x < n; x++) {
      k = y * n + x
      nx = (x + 0.5 - half) / (half * 0.82)
      ny = (y + 0.5 - half) / (half * 0.82)
      d2 = nx * nx + ny * ny
      if (d2 <= 1) {
        KIND[k] = 1; NX[k] = nx; NY[k] = ny; NZ[k] = sqrt(1 - d2)
      } else {
        d = sqrt(d2)
        h = 1 - (d - 1) / 0.22
        if (h <= 0) continue
        KIND[k] = 2; NX[k] = nx / d; NY[k] = ny / d; NZ[k] = h
      }
      USED[int(y / 4) * BCOLS + int(x / 2)] = 1
    }
}

# Case de la sphère sous la position écran (r, c), ou -1 en dehors de sa boîte.
function ballcell(r, c,   cy, cc) {
  cy = r - BR0; cc = c - BC0
  if (cy < 0 || cy >= BROWS || cc < 0 || cc >= BCOLS) return -1
  return cy * BCOLS + cc
}

# Dessine la sphère éclairée depuis (LX, LY, LZ). gain < 1 l'éteint peu à peu.
function ball_draw(gain, force,   cy, cc, cell, dx, dy, x, y, k, i, bits, sum, cnt, col, key) {
  for (cy = 0; cy < BROWS; cy++)
    for (cc = 0; cc < BCOLS; cc++) {
      cell = cy * BCOLS + cc
      if (!(cell in USED) || (cell in MASK)) continue
      bits = 0; sum = 0; cnt = 0
      for (dy = 0; dy < 4; dy++) {
        y = cy * 4 + dy
        for (dx = 0; dx < 2; dx++) {
          x = cc * 2 + dx
          k = y * BN + x
          if (!(k in KIND)) continue
          if (KIND[k] == 1) {
            i = NX[k] * LX + NY[k] * LY + NZ[k] * LZ
            if (i < 0) i = 0
            i = (0.05 + 0.87 * i) * gain
          } else
            i = NZ[k] * (0.5 - 0.5 * (NX[k] * LX + NY[k] * LY)) * 0.3 * gain
          if (i > BAY[x % 4, y % 4]) { bits += BIT[dx, dy]; sum += i; cnt++ }
        }
      }
      col = PALC[1]
      if (cnt) {
        i = sum / cnt
        col = i > 0.75 ? PALC[4] : (i > 0.5 ? PALC[3] : (i > 0.28 ? PALC[2] : PALC[1]))
      }
      key = bits * 256 + col
      if (force || key != LAST[cell]) {
        LAST[cell] = key
        out = out at(BR0 + cy, BC0 + cc) fg(col) BRL[bits + 1]
      }
    }
}

function ball_erase(   cell) {
  for (cell in LAST) out = out at(BR0 + int(cell / BCOLS), BC0 + cell % BCOLS) " "
}

# ── titre « 0xabde1 » en police 5 × 7, deux points par case en hauteur ──

function title_init(   name, n, i, r, ch, rows) {
  FONT["0"] = ".###./#...#/#..##/#.#.#/##..#/#...#/.###."
  FONT["x"] = "...../...../#...#/.#.#./..#../.#.#./#...#"
  FONT["a"] = "...../...../.###./....#/.####/#...#/.####"
  FONT["b"] = "#..../#..../####./#...#/#...#/#...#/####."
  FONT["d"] = "....#/....#/.####/#...#/#...#/#...#/.####"
  FONT["e"] = "...../...../.###./#...#/#####/#..../.###."
  FONT["1"] = "..#../.##../..#../..#../..#../..#../.###."
  name = "0xabde1"
  n = length(name)
  for (r = 1; r <= 8; r++) TX[r] = ""
  for (i = 1; i <= n; i++) {
    ch = substr(name, i, 1)
    split(FONT[ch], rows, "/")
    for (r = 1; r <= 7; r++) TX[r] = TX[r] rows[r] (i < n ? "." : "")
    TX[8] = TX[8] "....." (i < n ? "." : "")
  }
  TW = length(TX[1])
  for (i = 1; i <= TW; i++) TREV[i] = 2 + int(i / 5) + int(rand() * 12)
}

function title_cell(k, j,   t, b) {
  t = substr(TX[2 * k - 1], j, 1) == "#"
  b = substr(TX[2 * k], j, 1) == "#"
  return t ? (b ? "█" : "▀") : (b ? "▄" : "")
}

# Une ligne du titre. f : image du déchiffrage (999 = révélé) ; shine : colonne du reflet.
function title_row(k, r, c0, f, col, shine,   j, g, c) {
  for (j = 1; j <= TW; j++) {
    g = title_cell(k, j)
    if (g == "") continue
    if (f >= TREV[j]) {
      c = (j + k >= shine && j + k < shine + 4) ? 231 : col
      out = out at(r, c0 + j - 1) "\033[1m" fg(c) g "\033[22m"
    } else if (f % 2 == 0)
      out = out at(r, c0 + j - 1) fg(PALC[1]) glyph()
  }
}

function title_draw(r0, c0, f, col, shine,   k) {
  for (k = 1; k <= 4; k++) title_row(k, r0 + k - 1, c0, f, col, shine)
}

function title_clear_row(r) { out = out at(r, TC - 2) rep(" ", TW + 4) }

# Parasite : une ligne du titre saute de côté le temps d'une image.
function glitch(   k) {
  unglitch()
  k = 1 + int(rand() * 4)
  title_clear_row(TR + k - 1)
  title_row(k, TR + k - 1, TC + (rand() < 0.5 ? -2 : 2), 999, 231, -99)
  GLK = k
}

function unglitch() {
  if (!GLK) return
  title_clear_row(TR + GLK - 1)
  title_row(GLK, TR + GLK - 1, TC, 999, TCOL, -99)
  GLK = 0
}

# Vide un bandeau sombre derrière le titre et l'interdit à la sphère.
function band(r0, c0,   r, c, cell) {
  for (r = r0; r < r0 + 4; r++)
    for (c = c0 - 2; c <= c0 + TW + 1; c++) {
      cell = ballcell(r, c)
      if (cell < 0) continue
      MASK[cell] = 1
      out = out at(r, c) " "
    }
}

# ── décor ──

# Écrit s (large de len cases) seulement s'il ne touche ni les bords ni la sphère.
function spot(r, c, s, len) {
  r = int(r); c = int(c)
  if (r < 1 || r > H || c < 1 || c + len > W) return
  if (r >= BR0 && r < BR0 + BROWS && c + len > BC0 && c < BC0 + BCOLS) return
  out = out at(r, c) s
}

function stars_init(n,   k, r, c) {
  NS = 0; SF = 0
  for (k = 1; k <= n; k++) {
    r = 1 + int(rand() * H); c = 1 + int(rand() * (W - 1))
    if (r == 2 || r >= H - 1) continue
    if (r >= BR0 - 1 && r <= BR0 + BROWS + 2 && c >= BC0 - 2 && c <= BC0 + BCOLS + 1) continue
    NS++; SR[NS] = r; SC[NS] = c
  }
  NSC = split("22 23 29 35 238 240", SCOL, " ")
}

function stars_twinkle(m,   k, i) {
  for (i = 1; i <= m && NS > 0; i++) {
    k = 1 + int(rand() * NS)
    out = out at(SR[k], SC[k]) (rand() < 0.2 ? " " : fg(SCOL[1 + int(rand() * NSC)]) "·")
  }
}

# Éteint les étoiles une à une, dans l'ordre.
function stars_fade(m,   i) {
  for (i = 1; i <= m && SF < NS; i++) { SF++; out = out at(SR[SF], SC[SF]) " " }
}

# Étoiles filantes : une tête blanche suivie de trois segments qui s'éteignent.
function meteor_spawn(   m) {
  m = ++NM
  MR[m] = 1 + int(rand() * (BR0 > 4 ? BR0 - 2 : 3))
  MV[m] = rand() < 0.5 ? 3 : -3
  MC[m] = MV[m] > 0 ? 2 : W - 5
  ML[m] = 1
}

function meteors_step(   m, j) {
  for (m = 1; m <= NM; m++) {
    if (!ML[m]) continue
    spot(MHR[m, 3], MHC[m, 3], "   ", 3)
    for (j = 3; j >= 1; j--) { MHR[m, j] = MHR[m, j - 1]; MHC[m, j] = MHC[m, j - 1] }
    MHR[m, 0] = MR[m]; MHC[m, 0] = MC[m]
    MR[m] += 0.22; MC[m] += MV[m]
    if (MC[m] < 2 || MC[m] > W - 4) {
      ML[m] = 0
      for (j = 0; j <= 3; j++) spot(MHR[m, j], MHC[m, j], "   ", 3)
      continue
    }
    spot(MHR[m, 2], MHC[m, 2], fg(23) "───", 3)
    spot(MHR[m, 1], MHC[m, 1], fg(35) "───", 3)
    spot(MHR[m, 0], MHC[m, 0], fg(84) "━━━", 3)
    spot(MR[m], MC[m], fg(231) "━━━", 3)
  }
}

# Cercle de points de rayon rad (en colonnes) autour de la sphère.
function ring(rad, s,   a, st) {
  if (rad <= 0) return
  st = 1.4 / rad
  for (a = 0; a < 6.2832; a += st) spot(RCY + sin(a) * rad * 0.5, RCX + cos(a) * rad, s, 1)
}

# Onde de choc : le cercle grandit image après image en s'assombrissant.
function shock(f, n,   rad) {
  ring(SHRAD, " ")
  SHRAD = 0
  if (f > n) return
  rad = BCOLS / 2 + 2 + (W * 0.6) * f / n
  ring(rad, fg(f < n / 3 ? 84 : (f < 2 * n / 3 ? 41 : 23)) "·")
  SHRAD = rad
}

# Position de la lune pour l'angle th : MPR, MPC, et MPV = 0 si la sphère la cache.
function moon_pos(th,   x, y, nx, ny) {
  x = RCX + cos(th) * BCOLS * 0.64
  y = RCY + sin(th) * BROWS * 0.22
  MPR = int(y + 0.5); MPC = int(x + 0.5)
  nx = (x - RCX) / (BCOLS * 0.41); ny = (y - RCY) / (BROWS * 0.41)
  MPV = !(sin(th) < 0 && nx * nx + ny * ny < 1)
  if (MPR < 1 || MPR > H || MPC < 1 || MPC >= W) MPV = 0
}

function moon_erase(   cell) {
  if (!MOR) return
  cell = ballcell(MOR, MOC)
  if (cell >= 0 && (cell in USED)) LAST[cell] = -1
  else out = out at(MOR, MOC) " "
  MOR = 0
}

function moon_draw(th,   cell) {
  moon_pos(th)
  if (!MPV) return
  cell = ballcell(MPR, MPC)
  if (cell >= 0 && (cell in MASK)) return
  out = out at(MPR, MPC) "\033[1m" fg(255) "•" "\033[22m"
  MOR = MPR; MOC = MPC
}

# Gerbes de particules qui retombent (final).
function burst(bx, by, n,   k, a, s, col) {
  col = PALC[2 + int(rand() * 3)]
  for (k = 1; k <= n; k++) {
    NPART++
    a = rand() * 6.2832
    s = 0.3 + rand() * 1.1
    PX[NPART] = bx; PY[NPART] = by
    PVX[NPART] = cos(a) * s * 2.1; PVY[NPART] = sin(a) * s
    PL[NPART] = 10 + int(rand() * 12)
    PC[NPART] = rand() < 0.25 ? 231 : col
  }
}

function particles_step(   k) {
  for (k = 1; k <= NPART; k++) {
    if (PL[k] <= 0) continue
    spot(PY[k] + 0.5, PX[k] + 0.5, " ", 1)
    PX[k] += PVX[k]; PY[k] += PVY[k]
    PVY[k] += 0.035; PVX[k] *= 0.97
    PL[k]--
    if (PL[k] <= 0) continue
    spot(PY[k] + 0.5, PX[k] + 0.5, fg(PL[k] < 4 ? 240 : PC[k]) (PL[k] > 10 ? "•" : (PL[k] > 4 ? "·" : ".")), 1)
  }
}

# Habillage : coins de cadre, étiquette, compteur hexadécimal mis à jour par frame().
function hud(col) {
  HUDCOL = col
  out = out fg(col) at(2, 3) "┌─ 0xabde1/config" at(2, W - 4) "─┐" at(H - 1, 3) "└─" at(H - 1, W - 4) "─┘"
}

function hud_clear() {
  HUD = 0
  out = out at(2, 3) rep(" ", 18) at(2, W - 4) "  " at(H - 1, 3) "  " at(H - 1, W - 12) rep(" ", 10)
}

# Allumage : un trait lumineux s'étire depuis le centre puis s'éteint.
function crt(   f, w, mid, c) {
  mid = int(H / 2); c = int(W / 2)
  for (f = 1; f <= 7; f++) {
    w = int((W / 2 - 2) * ease(f / 7))
    out = out at(mid, c - w) "\033[1m" fg(f < 6 ? 84 : 231) rep("━", 2 * w + 1) "\033[22m"
    frame(0.025)
  }
  split("48 35 23", CF, " ")
  for (f = 1; f <= 3; f++) {
    out = out at(mid, 2) fg(CF[f]) rep("─", W - 3)
    frame(0.03)
  }
  out = out at(mid, 1) rep(" ", W - 1)
}

# Texte centré, écrit jusqu'au n-ième caractère (« * » y vaut un point médian).
function caption(row, text, n, col,   k, ch, s) {
  s = ""
  for (k = 1; k <= n && k <= length(text); k++) {
    ch = substr(text, k, 1)
    s = s (ch == "*" ? "·" : ch)
  }
  out = out at(row, int((W - length(text)) / 2) + 1) fg(col) s
}

# Place la sphère et le titre au centre de la fenêtre.
function stage(   rows) {
  rows = H - 9
  if (rows > int((W - 6) / 2)) rows = int((W - 6) / 2)
  if (rows > 28) rows = 28
  rows -= rows % 2
  ball_init(int((H - rows - 3) / 2) + 1, int((W - rows * 2) / 2) + 1, rows)
  title_init()
  TR = BR0 + rows / 2 - 2
  TC = int((W - TW) / 2) + 1
  CAPROW = BR0 + rows + 1
  stars_init(int(W * H / 60))
}

# Tout s'éteint : la trame se vide, les textes passent par les teintes de FADE.
function dissolve(text, textw,   f, col) {
  for (f = 1; f <= 8; f++) {
    col = FADE[f]
    ball_draw(1 - f / 8, 0)
    title_draw(TR, TC, 999, col, -99)
    if (text != "") out = out at(CAPROW, int((W - textw) / 2) + 1) fg(col) text
    stars_fade(NS / 8 + 1)
    particles_step()
    frame(0.03)
  }
  out = "\033[2J"
  frame(0.06)
}

# La sphère rétrécit et file vers le coin de l'en-tête, où le tableau de bord l'attend.
function fly(   f, t, r0s, c0s, rs) {
  r0s = BR0; c0s = BC0; rs = BROWS
  light(-0.72)
  for (f = 1; f <= 14; f++) {
    t = ease(f / 14)
    ball_erase()
    ball_reset()
    ball_init(int(lerp(r0s, 1, t) + 0.5), int(lerp(c0s, 3, t) + 0.5), int(lerp(rs, 6, t) + 0.5))
    stars_fade(NS / 12 + 1)
    # Dernière image : on ne garde que la sphère, quoi qu'il reste à l'écran.
    if (f == 14) out = "\033[2J"
    ball_draw(1, 1)
    frame(0.03)
  }
}

# ── scènes ──

# Ouverture : allumage, lever de lumière sur la sphère, le nom se déchiffre,
# une lune passe, puis la sphère rejoint l'en-tête.
function intro(   f, t, cap, k) {
  stage()
  cap = "config  *  tiling * barre * terminal * shell"

  crt()
  HUD = 1
  hud(29)
  for (f = 1; f <= 6; f++) { stars_twinkle(NS / 4); frame(0.03) }

  # La lumière part de derrière (fin croissant) et vient se poser en haut à gauche.
  for (f = 1; f <= 42; f++) {
    t = f / 42
    t = 1 - (1 - t) * (1 - t) * (1 - t)
    light(2.95 - 3.67 * t)
    ball_draw(f < 8 ? f / 8 : 1, 0)
    if (f == 4 || f == 17 || f == 29) meteor_spawn()
    meteors_step()
    stars_twinkle(2)
    frame(0.02)
  }

  band(TR, TC)
  for (f = 1; f <= 22; f++) {
    title_draw(TR, TC, f, TCOL, -99)
    meteors_step()
    stars_twinkle(2)
    frame(0.03)
  }
  for (f = 1; f <= 6; f++) {
    if (f % 2) glitch(); else unglitch()
    meteors_step()
    frame(0.035)
  }
  unglitch()

  # Le titre est en place : onde de choc et reflet.
  for (f = 1; f <= 13; f++) {
    shock(f, 12)
    title_draw(TR, TC, 999, TCOL, f * 4 - 6)
    meteors_step()
    frame(0.03)
  }
  title_draw(TR, TC, 999, TCOL, -99)
  hud(29)

  for (f = 1; f <= 16; f++) {
    caption(CAPROW, cap, f * 3, 108)
    stars_twinkle(3)
    frame(0.025)
  }

  # Une lune fait le tour pendant que la lumière oscille.
  for (f = 1; f <= 34; f++) {
    light(-0.72 + sin(f / 34 * 6.2832) * 0.2)
    moon_erase()
    ball_draw(1, 0)
    moon_draw(3.5 + f / 34 * 6.2832)
    if (f == 10) meteor_spawn()
    meteors_step()
    stars_twinkle(2)
    frame(0.025)
  }
  moon_erase()
  ball_draw(1, 0)

  # Sortie : les textes s'éteignent, la sphère s'envole.
  for (f = 1; f <= 5; f++) {
    title_draw(TR, TC, 999, FADE[f + 1], -99)
    caption(CAPROW, cap, 99, FADE[f + 1])
    hud(FADE[f + 2])
    meteors_step()
    frame(0.03)
  }
  for (k = 0; k < 4; k++) title_clear_row(TR + k)
  out = out at(CAPROW, 1) rep(" ", W - 1)
  hud_clear()
  fly()
}

# Fin : la lumière fait un tour complet de la sphère, feu d'artifice, message.
function outro(   f, t, mc, nb) {
  stage()
  mc = int((W - msgw) / 2) + 1
  nb = split("22 29 35 41 48 84", RISE, " ")
  band(TR, TC)
  HUD = 1
  hud(29)
  for (f = 1; f <= 46; f++) {
    t = ease(f / 46)
    light(-0.72 - 6.2832 * t)
    ball_draw(f < 6 ? f / 6 : 1, 0)
    title_draw(TR, TC, 999, TCOL, f * 3 - 40)
    if (f >= 6 && f <= 19) shock(f - 5, 12)
    if (f % 8 == 2) burst(W * (0.12 + rand() * 0.76), H * (0.12 + rand() * 0.4), 60)
    particles_step()
    if (f >= 12) out = out at(CAPROW, mc) "\033[1m" fg(RISE[f - 11 > nb ? nb : f - 11]) msg "\033[22m"
    stars_twinkle(2)
    frame(0.02)
  }
  title_draw(TR, TC, 999, TCOL, -99)
  for (f = 1; f <= 18; f++) {
    particles_step()
    out = out at(CAPROW, mc) "\033[1m" fg(84) msg "\033[22m"
    stars_twinkle(3)
    frame(0.035)
  }
  hud_clear()
  dissolve(msg, msgw)
}

# Échec : la sphère vire au rouge, vacille, puis s'éteint.
function fail(   f, mc) {
  stage()
  mc = int((W - msgw) / 2) + 1
  band(TR, TC)
  light(-0.72)
  for (f = 1; f <= 18; f++) {
    ball_draw(f % 3 == 0 ? 0.3 + rand() * 0.4 : 1, 0)
    if (f % 4 == 1) glitch(); else unglitch()
    out = out at(CAPROW, mc) "\033[1m" fg(f % 2 ? 196 : 124) msg "\033[22m"
    frame(0.045)
  }
  unglitch()
  dissolve(msg, msgw)
}

# Images de la petite planète de l'en-tête, une par ligne : un tour de lumière
# complet, avec une lune en orbite qui passe devant puis derrière.
function mini(   k, th) {
  ball_init(1, 3, 6)
  for (k = 0; k < frames; k++) {
    light(-0.72 - 6.2832 * k / frames)
    out = ""
    moon_pos(6.2832 * (k - 1) / frames)
    if (MPV) out = out at(MPR, MPC) " "
    ball_draw(1, 1)
    moon_pos(6.2832 * k / frames)
    if (MPV) out = out at(MPR, MPC) fg(250) "•"
    printf "%s\033[0m\n", out
  }
  out = ""
}

# Images du titre de l'en-tête traversé par un reflet ; la dernière est au repos.
function titles(   s) {
  title_init()
  for (s = -6; s <= TW + 6; s += 3) {
    out = ""
    title_draw(row, col, 999, TCOL, s)
    printf "%s\033[0m\n", out
  }
  out = ""
  title_draw(row, col, 999, TCOL, -99)
  printf "%s\033[0m\n", out
  out = ""
}

BEGIN {
  srand()
  NG = split("0 1 2 3 4 5 6 7 8 9 a b c d e f x", G, " ")
  split("⠀ ⠁ ⠂ ⠃ ⠄ ⠅ ⠆ ⠇ ⠈ ⠉ ⠊ ⠋ ⠌ ⠍ ⠎ ⠏ ⠐ ⠑ ⠒ ⠓ ⠔ ⠕ ⠖ ⠗ ⠘ ⠙ ⠚ ⠛ ⠜ ⠝ ⠞ ⠟ ⠠ ⠡ ⠢ ⠣ ⠤ ⠥ ⠦ ⠧ ⠨ ⠩ ⠪ ⠫ ⠬ ⠭ ⠮ ⠯ ⠰ ⠱ ⠲ ⠳ ⠴ ⠵ ⠶ ⠷ ⠸ ⠹ ⠺ ⠻ ⠼ ⠽ ⠾ ⠿ ⡀ ⡁ ⡂ ⡃ ⡄ ⡅ ⡆ ⡇ ⡈ ⡉ ⡊ ⡋ ⡌ ⡍ ⡎ ⡏ ⡐ ⡑ ⡒ ⡓ ⡔ ⡕ ⡖ ⡗ ⡘ ⡙ ⡚ ⡛ ⡜ ⡝ ⡞ ⡟ ⡠ ⡡ ⡢ ⡣ ⡤ ⡥ ⡦ ⡧ ⡨ ⡩ ⡪ ⡫ ⡬ ⡭ ⡮ ⡯ ⡰ ⡱ ⡲ ⡳ ⡴ ⡵ ⡶ ⡷ ⡸ ⡹ ⡺ ⡻ ⡼ ⡽ ⡾ ⡿ ⢀ ⢁ ⢂ ⢃ ⢄ ⢅ ⢆ ⢇ ⢈ ⢉ ⢊ ⢋ ⢌ ⢍ ⢎ ⢏ ⢐ ⢑ ⢒ ⢓ ⢔ ⢕ ⢖ ⢗ ⢘ ⢙ ⢚ ⢛ ⢜ ⢝ ⢞ ⢟ ⢠ ⢡ ⢢ ⢣ ⢤ ⢥ ⢦ ⢧ ⢨ ⢩ ⢪ ⢫ ⢬ ⢭ ⢮ ⢯ ⢰ ⢱ ⢲ ⢳ ⢴ ⢵ ⢶ ⢷ ⢸ ⢹ ⢺ ⢻ ⢼ ⢽ ⢾ ⢿ ⣀ ⣁ ⣂ ⣃ ⣄ ⣅ ⣆ ⣇ ⣈ ⣉ ⣊ ⣋ ⣌ ⣍ ⣎ ⣏ ⣐ ⣑ ⣒ ⣓ ⣔ ⣕ ⣖ ⣗ ⣘ ⣙ ⣚ ⣛ ⣜ ⣝ ⣞ ⣟ ⣠ ⣡ ⣢ ⣣ ⣤ ⣥ ⣦ ⣧ ⣨ ⣩ ⣪ ⣫ ⣬ ⣭ ⣮ ⣯ ⣰ ⣱ ⣲ ⣳ ⣴ ⣵ ⣶ ⣷ ⣸ ⣹ ⣺ ⣻ ⣼ ⣽ ⣾ ⣿", BRL, " ")
  split("0 8 2 10 12 4 14 6 3 11 1 9 15 7 13 5", tmp, " ")
  for (y = 0; y < 4; y++)
    for (x = 0; x < 4; x++) BAY[x, y] = (tmp[y * 4 + x + 1] + 0.5) / 16
  BIT[0, 0] = 1; BIT[0, 1] = 2; BIT[0, 2] = 4; BIT[0, 3] = 64
  BIT[1, 0] = 8; BIT[1, 1] = 16; BIT[1, 2] = 32; BIT[1, 3] = 128

  if (pal == "red") {
    split("88 124 160 196", PALC, " "); TCOL = 196
    split("160 124 88 52 52 16 16 16", FADE, " ")
  } else {
    split("35 41 48 84", PALC, " "); TCOL = 84
    split("48 41 35 29 23 22 16 16", FADE, " ")
  }

  if (scene == "intro") intro()
  else if (scene == "outro") outro()
  else if (scene == "fail") fail()
  else if (scene == "mini") mini()
  else if (scene == "titles") titles()
  if (scene == "intro" || scene == "outro" || scene == "fail") printf "\033[0m"
}
AWK

# scene NOM [message largeur [palette]] : joue une scène plein écran.
scene() {
  awk -v scene="$1" -v H="$ROWS" -v W="$COLS" -v msg="${2:-}" -v msgw="${3:-0}" \
    -v pal="${4:-green}" "$CINEMA_AWK" </dev/null || true
}

# ───────────────────────────── plein écran ─────────────────────────────
# L'écran alternatif est découpé en trois : un en-tête fixe (logo), une zone de
# défilement où s'écrit le journal, un pied fixe (progression). Le terminal ne
# fait défiler que la zone du milieu, donc le reste du script écrit normalement.
# Tout ce qui se dessine hors de cette zone sauve puis restaure le curseur.

term_size() {
  local size
  size="$(stty size 2>/dev/null </dev/tty)" || return 1
  ROWS="${size% *}"; COLS="${size#* }"
  case "$ROWS$COLS" in ''|*[!0-9]*) return 1 ;; esac
}

header() {
  printf '\033[1;1H%s%s' "${MINI[$MINI_I]}" "$TITLE_ART"
  printf '\033[6;19H%sconfig  ·  %s%s' "$D" "$TAGLINE" "$R"
}

# Dessine le pied de page tel quel : barre (jusqu'à SHOWN %), étape, horloge.
footer_draw() {
  local filled i=0 bar="" elapsed=$((SECONDS - START_TIME))
  filled=$((SHOWN * BAR_W / 100))
  while [ "$i" -lt "$BAR_W" ]; do
    if [ "$i" -lt "$filled" ]; then
      gradient_at "$i" "$BAR_W"
      bar="$bar${GC}━"
    else
      bar="$bar$R${D}─"
    fi
    i=$((i + 1))
  done
  printf '\033[%s;1H\033[2K  %s%s %s%3s %%%s  %s%s/%s%s %s' \
    "$((ROWS - 1))" "$bar" "$R" "$B" "$SHOWN" "$R" \
    "$D" "$STEP_N" "$STEP_TOTAL" "$R" "${STEP_NAME:0:26}"
  printf '\033[%s;%sH%s%02d:%02d%s' "$((ROWS - 1))" "$((COLS - 6))" "$D" \
    "$((elapsed / 60))" "$((elapsed % 60))" "$R"
  printf '\033[%s;1H\033[2K  %sCtrl-C pour annuler%s' "$ROWS" "$D" "$R"
}

footer() {
  [ "$FULL" -eq 1 ] || return 0
  printf '\0337'
  footer_draw
  printf '\0338'
}

# Trace les deux filets ; avec « sweep », ils se dessinent de gauche à droite.
rules() {
  local i=0
  RULE=""
  while [ "$i" -lt "$COLS" ]; do
    gradient_at "$i" "$COLS"
    RULE="$RULE${GC}─"
    if [ "${1:-}" = sweep ]; then
      printf '\033[%s;%sH%s─\033[%s;%sH%s─' "$HEADER_ROWS" "$((i + 1))" "$GC" \
        "$((ROWS - 2))" "$((COLS - i))" "$GC"
      if [ $((i % 6)) -eq 0 ]; then sleep 0.004; fi
    fi
    i=$((i + 1))
  done
  RULE="$RULE$R"
  printf '\033[%s;1H%s\033[%s;1H%s' "$HEADER_ROWS" "$RULE" "$((ROWS - 2))" "$RULE"
}

# Calcule la mise en page pour la taille courante et redessine tout.
# « build » : première mise en place, animée, sans effacer ce que l'intro a laissé.
layout() {
  local i=0
  RESIZED=0
  term_size || return 0
  # La barre laisse 52 colonnes au reste : pourcentage, étape (coupée à 26), horloge.
  BAR_W=$((COLS - 52))
  if [ "$BAR_W" -lt 10 ]; then BAR_W=10; fi
  printf '\033[r'
  if [ "${1:-}" = build ]; then
    printf '%s' "${MINI[$MINI_I]}"
    rules sweep
    while [ "$i" -lt "$TITLE_N" ]; do
      printf '%s' "${TITLE_F[$i]}"
      sleep 0.018
      i=$((i + 1))
    done
  else
    printf '\033[2J'
    rules
  fi
  header
  footer_draw
  # Zone de défilement entre l'en-tête et le pied, curseur ramené dedans.
  printf '\033[%s;%sr\033[%s;1H' "$((HEADER_ROWS + 1))" "$((ROWS - 3))" "$((HEADER_ROWS + 1))"
  if [ -s "$TRANSCRIPT" ]; then tail -n "$((ROWS - HEADER_ROWS - 4))" "$TRANSCRIPT"; fi
}

# Une image de la vie du tableau de bord : la planète tourne, un reflet passe
# sur le titre, des étoiles scintillent, une impulsion court sur chaque filet,
# la barre de progression rattrape sa cible et un éclat la parcourt.
tick() {
  [ "$FULL" -eq 1 ] || return 0
  local elapsed=$((SECONDS - START_TIME)) out="" col prev filled pos

  if [ "$RESIZED" -eq 1 ]; then layout; fi
  TICKS=$((TICKS + 1))

  if [ $((TICKS % 2)) -eq 0 ]; then
    MINI_I=$(( (MINI_I + 1) % MINI_N ))
    out="${MINI[$MINI_I]}"
  fi

  if [ "$SHINE_I" -lt "$TITLE_N" ]; then
    out="$out${TITLE_F[$SHINE_I]}"
    SHINE_I=$((SHINE_I + 1))
  elif [ $((TICKS % 110)) -eq 0 ]; then
    SHINE_I=0
  fi

  if [ "$COLS" -ge 84 ] && [ $((TICKS % 3)) -eq 0 ]; then
    col=$((66 + RANDOM % (COLS - 68)))
    case $((RANDOM % 5)) in
      0) out="$out"$'\033['"$((1 + RANDOM % 5));${col}H " ;;
      *) gradient_at $((RANDOM % 4)) 6
         out="$out"$'\033['"$((1 + RANDOM % 5));${col}H${GC}·" ;;
    esac
  fi

  # Impulsions : vers la droite sur le filet du haut, vers la gauche sur celui du bas.
  col=$((TICKS % COLS + 1)); prev=$(( (TICKS - 1) % COLS + 1 ))
  gradient_at $((prev - 1)) "$COLS"
  out="$out"$'\033['"${HEADER_ROWS};${prev}H${GC}─"$'\033['"${HEADER_ROWS};${col}H${WHT}━"
  gradient_at $((COLS - prev)) "$COLS"
  out="$out"$'\033['"$((ROWS - 2));$((COLS - prev + 1))H${GC}─"
  out="$out"$'\033['"$((ROWS - 2));$((COLS - col + 1))H${WHT}━"

  printf '\0337%s' "$out"

  if [ "$SHOWN" -ne "$PERCENT" ]; then
    if [ "$SHOWN" -lt "$PERCENT" ]; then
      SHOWN=$((SHOWN + 2)); if [ "$SHOWN" -gt "$PERCENT" ]; then SHOWN=$PERCENT; fi
    else
      SHOWN=$PERCENT
    fi
    footer_draw
  fi

  # Éclat blanc qui parcourt la partie remplie de la barre.
  filled=$((SHOWN * BAR_W / 100))
  if [ "$filled" -gt 2 ]; then
    pos=$((TICKS % filled)); prev=$(( (TICKS - 1) % filled ))
    gradient_at "$prev" "$BAR_W"
    printf '\033[%s;%sH%s━\033[%s;%sH%s━' "$((ROWS - 1))" "$((prev + 3))" "$GC" \
      "$((ROWS - 1))" "$((pos + 3))" "$WHT"
  fi

  printf '\033[%s;%sH%s%s%02d:%02d%s\0338' "$((ROWS - 1))" "$((COLS - 6))" "$R" "$D" \
    "$((elapsed / 60))" "$((elapsed % 60))" "$R"
}

# La barre finit de se remplir puis clignote deux fois.
finish_bar() {
  local i n
  PERCENT=100; STEP_NAME="terminé"
  footer
  while [ "$SHOWN" -lt 100 ]; do tick; sleep 0.02; done
  for n in 1 2; do
    i=0
    printf '\0337\033[%s;3H%s' "$((ROWS - 1))" "$WHT"
    while [ "$i" -lt "$BAR_W" ]; do printf '━'; i=$((i + 1)); done
    printf '%s\0338' "$R"
    sleep 0.09
    footer
    sleep 0.09
  done
  n=0
  while [ "$n" -lt 8 ]; do tick; sleep 0.04; n=$((n + 1)); done
}

# Passe en plein écran si le terminal s'y prête ; sinon échoue sans rien afficher.
enter_fullscreen() {
  local line
  animated && [ "$WANT_FULL" -eq 1 ] && have awk || return 1
  term_size || return 1
  [ "$ROWS" -ge 24 ] && [ "$COLS" -ge 72 ] || return 1

  TRANSCRIPT="$(mktemp -t config-journal.XXXXXX)"
  FULL=1
  printf '\033[?1049h\033[?25l\033[2J'
  if [ "$INTRO" -eq 1 ]; then scene intro; fi

  MINI=(); MINI_N=0
  while IFS= read -r line; do
    MINI[$MINI_N]="$line"
    MINI_N=$((MINI_N + 1))
  done < <(awk -v scene=mini -v frames=32 -v H=99 -v W=999 "$CINEMA_AWK" </dev/null)
  if [ "$MINI_N" -eq 0 ]; then MINI[0]=""; MINI_N=1; fi

  TITLE_F=(); TITLE_N=0
  while IFS= read -r line; do
    TITLE_F[$TITLE_N]="$line"
    TITLE_N=$((TITLE_N + 1))
  done < <(awk -v scene=titles -v row=2 -v col=19 "$CINEMA_AWK" </dev/null)
  if [ "$TITLE_N" -eq 0 ]; then TITLE_F[0]=""; TITLE_N=1; fi
  TITLE_ART="${TITLE_F[$((TITLE_N - 1))]}"
  SHINE_I=$TITLE_N

  layout build
}

# Quitte l'écran alternatif et rejoue le journal dans le terminal normal.
leave_fullscreen() {
  local animate
  [ "$FULL" -eq 1 ] || return 0
  FULL=0
  printf '\033[r\033[0m\033[?1049l\033[?25h'
  animate=$ANIMATE; ANIMATE=0
  banner
  ANIMATE=$animate
  if [ -n "$TRANSCRIPT" ]; then
    cat "$TRANSCRIPT"
    rm -f "$TRANSCRIPT"
    TRANSCRIPT=""
  fi
}

# ───────────────────────────── préparation ─────────────────────────────

parse_args() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      -n|--dry-run)    DRY_RUN=1 ;;
      -y|--yes)        ASSUME_YES=1 ;;
      --no-anim)       ANIMATE=0 ;;
      --no-fullscreen) WANT_FULL=0 ;;
      --no-intro)      INTRO=0 ;;
      -h|--help)       usage; exit 0 ;;
      shell|ghostty|aerospace|sketchybar|macos) SELECTED="$SELECTED $arg" ;;
      *) usage >&2; die "argument inconnu : $arg" ;;
    esac
  done
  [ -n "$SELECTED" ] || SELECTED="$ALL_COMPONENTS"
  if ! is_macos; then
    if [ "$SELECTED" != "$ALL_COMPONENTS" ] && [ "${SELECTED# }" != "shell" ]; then
      die "hors macOS, seul le composant shell existe"
    fi
    SELECTED="shell"
  fi

  # Nombre d'étapes affichées par la jauge : préparation + composants + démarrage.
  STEP_TOTAL=1
  for arg in $ALL_COMPONENTS; do
    if wants "$arg"; then STEP_TOTAL=$((STEP_TOTAL + 1)); fi
  done
  if wants aerospace || wants sketchybar; then STEP_TOTAL=$((STEP_TOTAL + 1)); fi
}

install_linux_deps() {
  have git && have curl && have zsh && { ok "git, curl et zsh présents"; return; }
  # Pas d'indicateur animé ici : sudo peut demander le mot de passe.
  cursor_on
  if have apt-get; then
    run sudo apt-get update -y
    run sudo apt-get install -y git curl zsh
  elif have dnf; then
    run sudo dnf install -y git curl zsh
  elif have pacman; then
    run sudo pacman -Sy --noconfirm git curl zsh
  else
    die "gestionnaire de paquets inconnu : installe git, curl et zsh à la main"
  fi
  if [ "$FULL" -eq 1 ]; then cursor_off; fi
  ok "git, curl et zsh installés"
}

clt_ready()    { xcode-select -p >/dev/null 2>&1; }
wait_for_clt() { until clt_ready; do sleep 5; done; }

ensure_clt() {
  if clt_ready; then
    ok "outils en ligne de commande Xcode"
    return
  fi
  [ "$DRY_RUN" -eq 1 ] && { info "installerait les outils en ligne de commande Xcode"; return; }
  xcode-select --install >/dev/null 2>&1 || true
  info "une fenêtre macOS s'ouvre : clique sur Installer"
  task "outils en ligne de commande Xcode" wait_for_clt
}

load_brew() {
  local candidate
  for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$candidate" ]; then
      eval "$("$candidate" shellenv)"
      return 0
    fi
  done
  return 1
}

ensure_brew() {
  if have brew || load_brew; then
    ok "Homebrew"
    return
  fi
  [ "$DRY_RUN" -eq 1 ] && { info "installerait Homebrew"; return; }
  confirm "Homebrew est absent. L'installer (demande ton mot de passe) ?" \
    || die "Homebrew est nécessaire pour les composants macOS"
  # Lancé tel quel, sans indicateur animé : l'installeur demande le mot de passe.
  cursor_on
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  if [ "$FULL" -eq 1 ]; then cursor_off; fi
  load_brew || die "Homebrew installé mais introuvable"
  ok "Homebrew"
}

brew_formula() {
  local short_name="${1##*/}"
  if [ "$DRY_RUN" -eq 0 ] && brew list --formula "$short_name" >/dev/null 2>&1; then
    ok "$short_name déjà installé"
  else
    task "$short_name" brew install --quiet "$1"
  fi
}

brew_cask() {
  local short_name="${1##*/}"
  if [ "$DRY_RUN" -eq 0 ] && brew list --cask "$short_name" >/dev/null 2>&1; then
    ok "$short_name déjà installé"
  else
    task "$short_name" brew install --quiet --cask "$1"
  fi
}

# Utilise le dépôt qui contient ce script, sinon le clone (lancement par curl).
locate_repo() {
  local here=""
  if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
  fi
  if [ -n "$here" ] && [ -f "$here/aerospace/aerospace.toml" ]; then
    SRC="$here"
    ok "dépôt local : $(short "$SRC")"
    return
  fi
  SRC="$REPO_DIR"
  if [ -d "$REPO_DIR/.git" ]; then
    task "mise à jour du dépôt $(short "$SRC")" git -C "$REPO_DIR" pull --quiet --ff-only
  else
    # Le clone est fait même en --dry-run : sans lui, rien à simuler.
    DRY_RUN=0 task "clone du dépôt dans $(short "$SRC")" git clone --quiet "$REPO_URL" "$REPO_DIR"
  fi
}

# ───────────────────────────── composants ─────────────────────────────

omz_install() {
  ZSH="$1" RUNZSH=no CHSH=no KEEP_ZSHRC=yes sh -c \
    "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)"
}

install_shell() {
  step "Shell"
  local omz="${ZSH:-$HOME/.oh-my-zsh}" custom file zsh_path
  custom="${ZSH_CUSTOM:-$omz/custom}"

  if [ -d "$omz" ]; then
    ok "Oh My Zsh déjà présent"
  else
    task "Oh My Zsh" omz_install "$omz"
  fi

  git_clone_once https://github.com/romkatv/powerlevel10k.git "$custom/themes/powerlevel10k"
  git_clone_once https://github.com/zsh-users/zsh-autosuggestions.git "$custom/plugins/zsh-autosuggestions"
  git_clone_once https://github.com/zsh-users/zsh-syntax-highlighting.git "$custom/plugins/zsh-syntax-highlighting"
  git_clone_once https://github.com/zdharma-continuum/fast-syntax-highlighting.git "$custom/plugins/fast-syntax-highlighting"

  for file in .zshrc .aliases.zsh .p10k.zsh; do
    install_file "$SRC/$file" "$HOME/$file"
  done

  zsh_path="$(command -v zsh || true)"
  if [ -n "$zsh_path" ] && [ "${SHELL:-}" != "$zsh_path" ] && have chsh; then
    if confirm "Faire de zsh le shell par défaut ?"; then
      run chsh -s "$zsh_path" || warn "chsh a échoué : lance « chsh -s $zsh_path » à la main"
    fi
  fi
}

install_ghostty() {
  step "Ghostty"
  brew_cask ghostty
  brew_cask font-hack-nerd-font
  install_file "$SRC/ghostty/config" "$HOME/.config/ghostty/config"
}

install_aerospace() {
  step "AeroSpace"
  brew_cask nikitabobko/tap/aerospace
  install_file "$SRC/aerospace/aerospace.toml" "$HOME/.aerospace.toml"
  install_file "$SRC/aerospace/apply.sh" "$HOME/.config/aerospace-apply.sh"
  run chmod +x "$HOME/.config/aerospace-apply.sh"
}

install_sketchybar() {
  step "SketchyBar"
  local dir="$HOME/.config/sketchybar" lua_bin log="$HOME/.config-backup/sbarlua-$STAMP.log"

  task "dépôt Homebrew FelixKratz" brew tap --quiet FelixKratz/formulae
  brew_formula FelixKratz/formulae/sketchybar
  brew_formula lua
  # SbarLua est compilé contre une version précise de Lua : un saut de version casse la barre.
  run brew pin lua
  info "lua épinglé (brew unpin lua, puis rebuild-sbarlua.sh, pour le mettre à jour)"
  brew_formula media-control
  brew_formula blueutil
  brew_formula switchaudio-osx
  brew_cask font-jetbrains-mono-nerd-font
  brew_cask font-sketchybar-app-font

  backup "$dir"
  run rm -rf "$dir"
  run mkdir -p "$HOME/.config"
  run cp -R "$SRC/sketchybar" "$dir"
  ok "~/.config/sketchybar"

  # Le dépôt vise /opt/homebrew (Apple Silicon) : on recale sur le Homebrew de cette machine.
  lua_bin="$(brew --prefix 2>/dev/null || echo /opt/homebrew)/bin/lua"
  if [ "$lua_bin" != "/opt/homebrew/bin/lua" ]; then
    run sed -i '' "1s|.*|#!$lua_bin|" "$dir/sketchybarrc"
    info "sketchybarrc pointé sur $lua_bin"
  fi
  run chmod +x "$dir/sketchybarrc" "$dir/apply.sh" "$dir/rebuild-sbarlua.sh"

  if ! spin "compilation de SbarLua et lancement de la barre" "$dir/rebuild-sbarlua.sh"; then
    mkdir -p "$(dirname "$log")" && cp "$TASK_LOG" "$log"
    warn "SbarLua : échec, journal dans $(short "$log")"
    todo "Relancer ~/.config/sketchybar/rebuild-sbarlua.sh une fois l'erreur corrigée."
  fi
}

aerospace_ready() { aerospace list-workspaces --focused >/dev/null 2>&1; }

# Attend jusqu'à une minute qu'AeroSpace réponde (le temps d'accorder l'autorisation).
wait_for_aerospace() {
  local tries=0
  until aerospace_ready; do
    tries=$((tries + 1))
    [ "$tries" -ge 30 ] && return 1
    sleep 2
  done
}

# Démarre AeroSpace puis cale sa marge haute sur la hauteur de la barre.
start_desktop() {
  step "Démarrage"

  if [ "$DRY_RUN" -eq 1 ]; then
    if wants aerospace; then run open -a AeroSpace; fi
    if wants sketchybar; then run "$HOME/.config/sketchybar/apply.sh"; fi
    return
  fi

  if ! have aerospace; then
    info "AeroSpace absent : la barre tourne sans lui"
    return
  fi

  open -a AeroSpace 2>/dev/null || true
  if ! aerospace_ready; then
    info "si macOS le demande, autorise AeroSpace dans Réglages › Confidentialité › Accessibilité"
  fi
  if ! spin "démarrage d'AeroSpace" wait_for_aerospace; then
    warn "AeroSpace ne répond pas encore (autorisation Accessibilité en attente ?)"
    todo "Autoriser AeroSpace (Accessibilité), puis lancer : ~/.config/sketchybar/apply.sh"
    return
  fi

  if [ -x "$HOME/.config/sketchybar/apply.sh" ]; then
    if ! spin "calage de la marge d'AeroSpace sur la barre" "$HOME/.config/sketchybar/apply.sh"; then
      warn "apply.sh a échoué"
      todo "Lancer ~/.config/sketchybar/apply.sh pour caler AeroSpace sur la barre."
    fi
  else
    spin "rechargement de la config AeroSpace" aerospace reload-config || true
  fi
}

install_macos() {
  step "Réglages macOS"
  info "barre de menus masquée (SketchyBar la remplace), Dock masqué,"
  info "fenêtres groupées par app dans Mission Control (conseillé par AeroSpace)"
  if ! confirm "Appliquer ces trois réglages système ?"; then
    info "réglages système laissés tels quels"
    return
  fi
  run defaults write NSGlobalDomain _HIHideMenuBar -bool true
  run defaults write com.apple.dock autohide -bool true
  run defaults write com.apple.dock expose-group-apps -bool true
  run killall Dock
  ok "réglages appliqués"
  todo "Fermer puis rouvrir la session pour que la barre de menus se masque partout."
}

summary() {
  local elapsed=$((SECONDS - START_TIME)) line

  if [ "$FULL" -eq 1 ]; then
    finish_bar
    if [ "$INTRO" -eq 1 ] && [ "$WARNINGS" -eq 0 ]; then
      printf '\033[r\033[2J'
      if [ "$DRY_RUN" -eq 1 ]; then
        scene outro "✓ simulation terminée" 21
      else
        scene outro "✓ installation terminée" 23
      fi
    fi
    leave_fullscreen
  fi

  printf '\n  '
  hide_cursor
  sweep 40
  show_cursor
  if [ "$DRY_RUN" -eq 1 ]; then
    printf "  %sSimulation terminée : rien n'a été modifié.%s\n" "$B" "$R"
    return
  fi
  if [ "$WARNINGS" -eq 0 ]; then
    printf '  %s✓ ' "$GRN$B"
    typewrite "Installation terminée"
    printf '%s %sen %ss%s\n' "$R" "$D" "$elapsed" "$R"
  else
    printf '  %s! Installation terminée avec %s avertissement(s), voir plus haut.%s\n' "$YLW$B" "$WARNINGS" "$R"
  fi
  [ -d "$BACKUP_DIR" ] && printf '  Anciens fichiers : %s\n' "$(short "$BACKUP_DIR")"
  if [ -n "$TODO" ]; then
    printf '\n  %sÀ faire à la main :%s\n' "$B" "$R"
    printf '%s' "$TODO" | while IFS= read -r line; do
      printf '  • %s\n' "$line"
      pause 0.08
    done
  fi
  if wants shell; then
    printf '\n  Ouvre un nouveau terminal, ou lance : %sexec zsh%s\n' "$B" "$R"
  fi
}

# ───────────────────────────── main ─────────────────────────────

main() {
  parse_args "$@"
  enter_fullscreen || banner
  if [ "$DRY_RUN" -eq 1 ]; then
    emit "  ${YLW}mode simulation : aucune modification${R}"
  fi
  emit "  Composants :$B ${SELECTED# }$R"

  step "Préparation"
  if is_macos; then
    ensure_clt
    if [ "${SELECTED# }" != "shell" ]; then
      ensure_brew
    fi
  else
    install_linux_deps
  fi
  have git || die "git introuvable"
  locate_repo

  if wants shell;      then install_shell; fi
  if wants ghostty;    then install_ghostty; fi
  if wants aerospace;  then install_aerospace; fi
  if wants sketchybar; then install_sketchybar; fi
  if wants aerospace || wants sketchybar; then start_desktop; fi
  if wants macos;      then install_macos; fi

  summary
}

main "$@"
