#!/usr/bin/env bash
# Installe la config du dépôt 0xabde1/config sur une machine neuve.
#
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/0xabde1/config/main/install.sh)"
#   ./install.sh [options] [composants]
#
# Dans un vrai terminal, l'installation se déroule en plein écran, dans une seule
# scène continue : le logo s'allume, reste au centre pendant tout le travail (le
# journal défile en fond, derrière lui), puis conclut. À la sortie, le journal
# complet est réaffiché dans le terminal normal.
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
WANT_FULL=1     # scène plein écran
INTRO=1         # ouverture et final de la scène
SELECTED=""
EXPLICIT=0      # 1 si des composants ont été nommés sur la ligne de commande
CHOSEN=0        # 1 si le choix a été fait dans le menu
MAC_MENUBAR=1   # réglages macOS retenus
MAC_DOCK=1
MAC_EXPOSE=1
SRC=""          # dossier du dépôt, fixé par locate_repo
WARNINGS=0
TODO=""         # étapes manuelles rappelées dans le bilan
STEP_N=0
STEP_TOTAL=0
SPIN_PID=""
KEEPALIVE_PID=""  # boucle qui garde sudo ouvert pendant l'installation de Homebrew
TASK_LOG=""     # sortie de la tâche en cours, montrée seulement en cas d'échec
START_TIME=$SECONDS

# État de la scène plein écran.
STAGE=0         # 1 tant que l'écran alternatif est actif
STAGE_PID=""    # processus awk qui dessine la scène
EVENTS=""       # fichier d'événements lu par la scène
TRANSCRIPT=""   # journal rejoué à la sortie du plein écran
SAVED_STTY=""
STAGE_BG=""     # couleur de fond imposée à la scène, vide = celle du terminal
T0=0
ROWS=0
COLS=0
RESIZED=0
INTERRUPTED=0
DYING=0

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
TAB=$'\t'

animated() { [ "$ANIMATE" -eq 1 ]; }
staged()   { [ "$STAGE" -eq 1 ]; }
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

hide_cursor() { if animated; then printf '\033[?25l'; fi; }
show_cursor() { if animated && ! staged; then printf '\033[?25h'; fi; }

# Ajoute une ligne au journal rejoué à la sortie du plein écran.
record() {
  if [ -n "$TRANSCRIPT" ]; then printf '%s\n' "$1" >>"$TRANSCRIPT"; fi
}

# Envoie un événement à la scène (champs séparés par des tabulations).
event() {
  if [ "$RESIZED" -eq 1 ]; then stage_restart; fi
  printf '%s\n' "$1" >>"$EVENTS"
}

# emit LIGNE_COLORÉE TEXTE_BRUT : en mode ligne, affiche la première ; en plein
# écran, la garde pour le journal final et envoie la seconde au fond de la scène.
emit() {
  if staged; then
    record "$1"
    event "L$TAB${2//$TAB/ }"
  else
    printf '%s\n' "$1"
  fi
}

# En mode ligne, la coche apparaît en blanc vif avant de prendre sa couleur.
ok() {
  if animated && ! staged; then
    printf '  %s%s✓%s %s' "$B" "$WHT" "$R" "$*"
    sleep 0.05
    printf '\r\033[K'
  fi
  emit "  ${GRN}✓${R} $*" "✓ $*"
}
info() { emit "  ${D}·${R} $*" "· $*"; }
warn() {
  emit "  ${YLW}!${R} $*" "! $*"
  WARNINGS=$((WARNINGS + 1))
  if staged; then event "W"; fi
}
todo() { TODO="${TODO}${1}"$'\n'; }

die() {
  emit "" ""
  emit "  ${RED}${B}✗ $*${R}" "✗ $*"
  if staged && [ "$DYING" -eq 0 ]; then
    DYING=1
    if [ "$INTRO" -eq 1 ]; then stage_end fail "✗ échec" 7; else stage_end plain; fi
  fi
  exit 1
}

cleanup() {
  if [ -n "$SPIN_PID" ]; then kill "$SPIN_PID" 2>/dev/null || true; fi
  sudo_release
  leave_fullscreen
  if animated; then printf '\033[?25h'; fi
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

# Titre d'étape avec sa jauge : ━━━━──── 3/7  Titre
step() {
  local i=1 line="  " seg
  STEP_N=$((STEP_N + 1))
  while [ "$i" -le "$STEP_TOTAL" ]; do
    if [ "$i" -le "$STEP_N" ]; then
      gradient_at "$i" "$STEP_TOTAL"
      line="$line${GC}━━"
    else
      line="$line$R${D}──"
    fi
    i=$((i + 1))
  done
  line="$line$R $D$STEP_N/$STEP_TOTAL$R  $B$*$R"

  if staged; then
    record ""
    record "$line"
    event "S$TAB$STEP_N$TAB$STEP_TOTAL$TAB$*$TAB$(( (STEP_N - 1) * 100 / STEP_TOTAL ))"
    event "L${TAB}── $STEP_N/$STEP_TOTAL  $*"
    return 0
  fi

  # Mode ligne : la jauge se remplit segment par segment, puis le nom s'écrit.
  printf '\n  '
  i=1
  while [ "$i" -le "$STEP_TOTAL" ]; do
    if [ "$i" -le "$STEP_N" ]; then
      gradient_at "$i" "$STEP_TOTAL"
      seg="${GC}━━"
      printf '%s' "$seg"
      pause 0.03
    else
      printf '%s' "$R${D}──"
    fi
    i=$((i + 1))
  done
  printf '%s %s%s/%s%s  %s' "$R" "$D" "$STEP_N" "$STEP_TOTAL" "$R" "$B"
  typewrite "$*"
  printf '%s\n' "$R"
}

# Exécute une commande, ou l'affiche seulement en mode --dry-run.
run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    emit "  $D\$ $*$R" "\$ $*"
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

# Mode ligne : une image de l'indicateur d'attente (roue, glissière, libellé, chrono).
spin_frame() {
  local frame="$1" label="$2" count="$3" elapsed="$4"
  gradient_at $((count % 6 + 1)) 6
  bounce "$count"
  printf '\r\033[K  %s%s%s %s %s' "$GC" "$frame" "$R" "$TRACK" "$label"
  if [ "$elapsed" -ge 3 ]; then printf ' %s%ss%s' "$D" "$elapsed" "$R"; fi
}

# Attend la fin du processus $1 et renvoie son code. Un redimensionnement de la
# fenêtre interrompt wait : la scène est alors relancée à la nouvelle taille.
stage_wait() {
  local pid="$1" rc
  while :; do
    rc=0
    wait "$pid" 2>/dev/null || rc=$?
    if [ "$RESIZED" -eq 1 ]; then stage_restart; fi
    if kill -0 "$pid" 2>/dev/null; then continue; fi
    if [ "$rc" -gt 128 ]; then
      # wait avait été interrompu juste avant la fin : on relit le vrai code.
      rc=0
      wait "$pid" 2>/dev/null || rc=$?
      if [ "$rc" -eq 127 ]; then rc=0; fi
    fi
    return "$rc"
  done
}

# spin "libellé" commande… : lance la commande en tâche de fond derrière un
# indicateur animé, puis affiche ✓ ou ✗. Renvoie le code de la commande ; sa
# sortie reste dans $TASK_LOG. La commande tourne dans un sous-shell : elle ne
# peut donc pas modifier les variables du script.
spin() {
  local label="$1" rc=0 began=$SECONDS frame count=0
  shift
  if [ "$DRY_RUN" -eq 1 ]; then
    emit "  $D\$ $*$R" "\$ $*"
    # Rien n'est lancé, mais l'indicateur tourne un instant pour l'aperçu.
    if staged; then
      event "T$TAB$label"
      sleep 0.3
      event "E"
    elif animated; then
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
  if staged; then
    event "T$TAB$label"
    "$@" >"$TASK_LOG" 2>&1 &
    SPIN_PID=$!
    stage_wait "$SPIN_PID" || rc=$?
    SPIN_PID=""
    event "E"
  elif ! animated; then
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
    emit "  ${RED}✗${R} $label" "✗ $label"
  fi
  return "$rc"
}

# Comme spin, mais un échec arrête l'installation en montrant la fin du journal.
task() {
  local label="$1" line
  if ! spin "$@"; then
    tail -n 15 "$TASK_LOG" | while IFS= read -r line; do emit "    $D$line$R" "  $line"; done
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
  if staged; then
    # La scène affiche la question ; une seule touche suffit, sans écho.
    event "A$TAB$1"
    IFS= read -r -s -n 1 answer </dev/tty || answer=""
    event "a"
    record "  ${CYN}?${R} $1 $D[o/N]$R $answer"
  else
    printf '  %s?%s %s %s[o/N]%s ' "$CYN" "$R" "$1" "$D" "$R"
    IFS= read -r answer </dev/tty || answer=""
  fi
  case "$answer" in o|O|oui|y|Y|yes) return 0 ;; *) return 1 ;; esac
}

usage() {
  cat <<EOF
Usage : install.sh [options] [composants]

Composants (sans en nommer, un menu propose de choisir) :
  shell       Oh My Zsh, Powerlevel10k, plugins, .zshrc, .aliases.zsh, .p10k.zsh
  ghostty     terminal Ghostty et sa config
  aerospace   gestionnaire de fenêtres AeroSpace et ses raccourcis
  sketchybar  barre SketchyBar, SbarLua, polices et outils des widgets
  macos       réglages système : barre de menus et Dock masqués, Mission Control

Options :
  -n, --dry-run        affiche ce qui serait fait, sans rien modifier
  -y, --yes            installe tout et répond oui à toutes les questions
      --no-intro       plein écran, mais sans l'ouverture ni le final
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

ensure_dir() { [ -d "$1" ] || run mkdir -p "$1"; }

# Copie l'existant dans BACKUP_DIR avant de l'écraser.
backup() {
  local target="$1" dest
  [ -e "$target" ] || [ -L "$target" ] || return 0
  dest="$BACKUP_DIR/${target#"$HOME"/}"
  ensure_dir "$(dirname "$dest")"
  run cp -R "$target" "$dest"
  info "sauvegarde : $(short "$target") → $(short "$dest")"
}

install_file() {
  local src="$1" dst="$2"
  backup "$dst"
  ensure_dir "$(dirname "$dst")"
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

# ───────────────────────────── moteur de la scène ─────────────────────────────
# Le logo est celui du profil GitHub : une sphère tramée éclairée de côté, barrée
# du nom « 0xabde1 ». Il est recalculé à chaque image plutôt que stocké : la
# sphère est dessinée en points braille (2 × 4 par case) à travers une trame de
# Bayer, ce qui permet de faire tourner la lumière.
#
# La scène est un seul processus awk (bash 3.2 est trop lent) qui tourne pendant
# toute l'installation : ouverture, puis « direct » où il relit à chaque image
# les événements que bash ajoute à un fichier (ligne de journal, tâche, étape,
# question, fin), puis final. Lancé avec LC_ALL=C : il manipule des octets et
# reconstitue lui-même les caractères UTF-8. Chaque image n'envoie que les cases
# qui ont changé.

IFS= read -r -d '' CINEMA_AWK <<'AWK' || true
function at(r, c)      { return "\033[" r ";" c "H" }
function fg(n)         { return "\033[38;5;" n "m" }
function glyph()       { return G[int(rand() * NG) + 1] }
function ease(t)       { return t * t * (3 - 2 * t) }

function rep(s, n,   i, o) {
  o = ""
  for (i = 1; i <= n; i++) o = o s
  return o
}

# Vrai pour un octet de suite UTF-8 (10xxxxxx), qui n'occupe pas de colonne.
function cont(c) { return c >= "\200" && c <= "\277" }

# Largeur d'affichage d'une chaîne UTF-8.
function dispw(s,   i, n, w) {
  n = length(s); w = 0
  for (i = 1; i <= n; i++) if (!cont(substr(s, i, 1))) w++
  return w
}

# Habillage redessiné à chaque image : étoiles filantes et ondes passent dessus.
function decorate() {
  FRAME++
  if (!HUD) return
  hud(HUDCOL)
  out = out at(H - 1, W - 12) fg(HUDCOL) sprintf("0x%04x", (FRAME * 373) % 65536)
}

# Envoie l'image en attente puis patiente.
function frame(delay) {
  decorate()
  printf "%s", out
  out = ""
  fflush()
  # Pendant system(), awk ignore Ctrl-C : c'est sleep qui le reçoit et échoue.
  if (system("sleep " delay) != 0) exit 1
}

# Comme frame(), mais lit au passage les événements arrivés depuis la dernière image.
function poll(delay,   cmd, line) {
  decorate()
  printf "%s", out
  out = ""
  fflush()
  cmd = "sleep " delay "; tail -n +" (EVN + 1) " " events " 2>/dev/null"
  while ((cmd | getline line) > 0) { EVN++; handle(line) }
  close(cmd)
}

# Direction de la lumière pour un angle a autour de la sphère (0 = de face).
function light(a) {
  LX = sin(a) * 0.88
  LY = -0.47
  LZ = cos(a) * 0.88
}

# ── sphère tramée ──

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

# ── pluie de caractères ──

# Dès que la sphère arrive (RPHASE 2), la pluie n'écrit plus dans sa zone.
function rain_prot(r, c) {
  return RPHASE >= 2 && r >= BR0 - 1 && r <= BR0 + BROWS && c >= BC0 - 2 && c <= BC0 + BCOLS + 1
}

function rput(r, c, s) {
  if (r < 1 || r > H || c < 1 || c >= W || rain_prot(r, c)) return
  out = out at(r, c) s
}

function rglyph() { return RG[int(rand() * NRG) + 1] }

# Vert de plus en plus vif vers le bas de l'écran.
function rcol(r,   i) {
  i = int(r * NGR / H) + 1
  return GRD[i < 1 ? 1 : (i > NGR ? NGR : i)]
}

function rain_start(x, delay) {
  RACT[x] = 1
  RHD[x] = -delay
  RSP[x] = 0.9 + rand() * 1.1
  RLN[x] = 6 + int(rand() * (H < 60 ? H / 2 : 30))
}

# Avance chaque colonne : tête blanche, corps vert, traîne qui s'éteint. Sans
# spawn, plus aucune colonne ne repart et celles en cours tombent plus vite.
function rain(spawn,   x, r, prev, cur) {
  for (x = 1; x < W; x++) {
    if (!RACT[x]) {
      if (spawn && rand() < 0.03) rain_start(x, 0)
      continue
    }
    prev = int(RHD[x])
    RHD[x] += RSP[x] * (spawn ? 1 : 1.6)
    cur = int(RHD[x])
    for (r = prev + 1; r <= cur; r++) {
      rput(r, x, "\033[1m" fg(231) rglyph() "\033[22m")
      rput(r - 1, x, fg(rcol(r - 1)) rglyph())
      rput(r - int(RLN[x] / 2), x, fg(29) rglyph())
      rput(r - int(RLN[x] * 3 / 4), x, fg(22) rglyph())
      rput(r - RLN[x], x, " ")
    }
    if (cur - RLN[x] > H) {
      if (spawn) rain_start(x, int(rand() * 6)); else RACT[x] = 0
    }
  }
}

# La pluie s'écarte du centre pour faire place à la sphère.
function curtain(   f, step, c, r, k) {
  RPHASE = 2
  step = int(BCOLS / 14) + 1
  for (f = 1; f <= 8; f++) {
    rain(0)
    for (k = (f - 1) * step; k < f * step; k++)
      for (r = BR0 - 1; r <= BR0 + BROWS; r++) {
        if (r < 1 || r > H) continue
        c = int(RCX) - k
        if (c >= BC0 - 2 && c >= 1) out = out at(r, c) " "
        c = int(RCX) + k
        if (c <= BC0 + BCOLS + 1 && c < W) out = out at(r, c) " "
      }
    frame(0.03)
  }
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

# Écrit s (large de len cases) seulement s'il ne touche ni les bords, ni la
# sphère, ni le bandeau du titre (qui dépasse un peu de la sphère).
function spot(r, c, s, len) {
  r = int(r); c = int(c)
  if (r < 1 || r > H || c < 1 || c + len > W) return
  if (r >= BR0 && r < BR0 + BROWS && c + len > BC0 && c < BC0 + BCOLS) return
  if (r >= TR && r < TR + 4 && c + len > TC - 2 && c < TC + TW + 2) return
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
  ring(rad, fg(f < n / 3 ? PALC[4] : (f < 2 * n / 3 ? PALC[2] : 23)) "·")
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

# Efface la lune : la sphère ou le texte de fond qu'elle couvrait est redessiné.
function moon_erase(   cell) {
  if (!MOR) return
  cell = ballcell(MOR, MOC)
  if (cell >= 0 && (cell in USED)) LAST[cell] = -1
  else {
    out = out at(MOR, MOC) " "
    if (MOR in ROWSTR) out = out ROWSTR[MOR]
  }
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

# Habillage : coins de cadre et étiquette ; le compteur est ajouté par decorate().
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
  out = out at(mid, 1) BLANK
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
  if (rows < 6) rows = 6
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
    particles_step()
    frame(0.03)
  }
  out = "\033[2J"
  frame(0.06)
}

# ── ouverture ──

# Allumage, pluie de caractères, lever de lumière sur la sphère, le nom se
# déchiffre, une lune passe.
function intro(   f, t, cap, x) {
  cap = "config  *  tiling * barre * terminal * shell"

  crt()
  HUD = 1
  hud(29)

  # La pluie envahit la fenêtre, puis s'écarte et finit de tomber pendant la suite.
  RPHASE = 1
  for (x = 1; x < W; x++) if (rand() < 0.55) rain_start(x, int(rand() * H * 0.7))
  for (f = 1; f <= 34; f++) { rain(1); frame(0.03) }
  curtain()
  for (f = 1; f <= 6; f++) { rain(0); stars_twinkle(NS / 4); frame(0.03) }

  # La lumière part de derrière (fin croissant) et vient se poser en haut à gauche.
  for (f = 1; f <= 42; f++) {
    t = f / 42
    t = 1 - (1 - t) * (1 - t) * (1 - t)
    light(2.95 - 3.67 * t)
    ball_draw(f < 8 ? f / 8 : 1, 0)
    rain(0)
    if (f == 4 || f == 17 || f == 29) meteor_spawn()
    meteors_step()
    stars_twinkle(2)
    frame(0.02)
  }

  band(TR, TC)
  for (f = 1; f <= 22; f++) {
    title_draw(TR, TC, f, TCOL, -99)
    rain(0)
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

  # Le décor s'efface pour laisser la place au journal ; sphère et titre restent.
  for (f = 1; f <= 6; f++) {
    caption(CAPROW, cap, 99, FADE[f + 1])
    stars_fade(NS / 6 + 1)
    meteors_step()
    frame(0.03)
  }
}

# ── direct : la scène pendant l'installation ──

# Range une ligne du journal, caractère par caractère (octets de suite rattachés).
function line_add(s,   i, n, c, k) {
  NLINE++
  n = length(s); k = 0
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (cont(c) && k > 0) LC[NLINE, k] = LC[NLINE, k] c
    else LC[NLINE, ++k] = c
  }
  LN[NLINE] = k
}

# n colonnes de la ligne id à partir de la colonne from, complétées par des espaces.
function seg(id, from, n,   k, s) {
  s = ""
  for (k = from; k < from + n; k++) s = s ((id >= 1 && k <= LN[id]) ? LC[id, k] : " ")
  return s
}

# Lignes d'écran où passe le journal, de bas en haut, et pour chacune l'intervalle
# de colonnes interdit : la sphère (halo compris) et le bandeau du titre.
function bg_init(   r, cy, cc, lo, hi) {
  NBG = 0
  # Du bas de l'écran jusqu'en haut, en sautant les lignes de la tâche en cours
  # et de la progression (avec une ligne vide au-dessus et au-dessous).
  for (r = H - 2; r >= 3; r--) {
    if (r >= CAPROW - 1 && r <= CAPROW + 2) continue
    lo = 0; hi = 0
    cy = r - BR0
    if (cy >= 0 && cy < BROWS)
      for (cc = 0; cc < BCOLS; cc++)
        if ((cy * BCOLS + cc) in USED) { if (!lo) lo = BC0 + cc; hi = BC0 + cc }
    if (r >= TR && r < TR + 4) {
      if (!lo || TC - 2 < lo) lo = TC - 2
      if (TC + TW + 1 > hi) hi = TC + TW + 1
    }
    NBG++
    BGR[NBG] = r
    EXL[r] = lo ? lo - 2 : 0
    EXR[r] = hi ? hi + 2 : 0
  }
}

# Teinte d'une ligne selon son rang : la plus récente ressort, les autres s'enfoncent.
function bg_color(i) {
  if (BGFORCE) return BGFORCE
  if (i == 1) return NEWF > 0 ? NEWCOL[NEWF] : 72
  return i <= 3 ? 65 : (i <= 8 ? 29 : (i <= 16 ? 23 : 22))
}

# Prépare la i-ème ligne la plus récente : le texte passe à gauche et à droite de
# la sphère, comme s'il défilait derrière elle.
function bg_row(i,   r, id, s, n) {
  r = BGR[i]
  id = BGEMPTY ? 0 : NLINE - i + 1
  s = "\033[22m" fg(bg_color(i))
  if (!EXL[r]) s = s at(r, 4) seg(id, 1, W - 6)
  else {
    n = EXL[r] - 4
    if (n > 0) s = s at(r, 4) seg(id, 1, n)
    n = W - 3 - EXR[r]
    if (n > 0) s = s at(r, EXR[r] + 1) seg(id, EXR[r] - 2, n)
  }
  ROWSTR[r] = s
}

function bg_build(   i) {
  for (i = 1; i <= NBG; i++) { bg_row(i); out = out ROWSTR[BGR[i]] }
}

# ── menu de choix ──

function pad(s, n) { return s rep(" ", n - dispw(s)) }

# Dessine le menu devant la sphère. Chaque entrée arrive sous la forme
# « état|retrait|libellé|description » ; état : 1 coché, 0 décoché, a action.
function menu_draw(   i, r, c, cell, parts, st, line, k, hint) {
  MW = W - 8 < 60 ? W - 8 : 60
  MLEFT = int((W - MW) / 2) + 1
  if (!MTOP) {
    # Sous le titre s'il y a la place, sinon au milieu de l'écran, titre masqué.
    MTOP = TR + 5
    if (MTOP + MN > H - 2) MTOP = int((H - MN - 1) / 2) + 1
    if (MTOP < 3) MTOP = 3
    MHIDE = MTOP <= TR + 4
    if (MHIDE) for (k = 0; k < 4; k++) title_clear_row(TR + k)
    for (r = MTOP - 1; r <= MTOP + MN + 1; r++)
      for (c = MLEFT - 2; c <= MLEFT + MW + 1; c++) {
        cell = ballcell(r, c)
        if (cell >= 0 && !(cell in MASK)) { MASK[cell] = 1; MM[cell] = 1 }
      }
    out = out at(MTOP - 1, MLEFT - 2) rep(" ", MW + 4)
  }
  for (i = 1; i <= MN; i++) {
    split(MI[i], parts, "|")
    st = parts[1]
    r = MTOP + i - 1
    line = rep(" ", parts[2] + 0) (st == "1" ? "[x] " : (st == "0" ? "[ ] " : "")) pad(parts[3], parts[2] > 0 ? 16 : 13) " "
    out = out at(r, MLEFT - 2) rep(" ", MW + 4) at(r, MLEFT)
    if (i - 1 == MCUR) out = out "\033[1m" fg(231) "▸ " line "\033[22m" fg(84) parts[4]
    else out = out fg(st == "0" ? 65 : 48) "  " line fg(st == "0" ? 23 : 29) parts[4]
  }
  hint = "↑↓ choisir   espace cocher   entrée lancer   q quitter"
  out = out at(MTOP + MN, MLEFT - 2) rep(" ", MW + 4) at(MTOP + MN + 1, MLEFT - 2) rep(" ", MW + 4) \
    at(MTOP + MN + 1, int((W - dispw(hint)) / 2) + 1) fg(65) hint
}

# Referme le menu : la sphère reprend sa place, le titre revient s'il était masqué.
function menu_close(   r, cell) {
  if (!MTOP) return
  for (r = MTOP - 1; r <= MTOP + MN + 1; r++) out = out at(r, MLEFT - 2) rep(" ", MW + 4)
  for (cell in MM) { delete MASK[cell]; LAST[cell] = -1 }
  split("", MM)
  MTOP = 0
  if (MHIDE) title_draw(TR, TC, 999, TCOL, -99)
  MHIDE = 0
}

# Un événement envoyé par l'installeur.
function handle(line,   n, k, i) {
  n = split(line, EF, "\t")
  k = EF[1]
  if (k == "L") {
    line_add(EF[2])
    BGDIRTY = 1; NEWF = 4
    if (substr(EF[2], 1, 3) == "✓" && SHINE > TW + 8) SHINE = -6
  }
  else if (k == "T") { TASK = EF[2]; TASKT = NOW }
  else if (k == "E") TASK = ""
  else if (k == "S") {
    STEPN = EF[2]; STEPT = EF[3]; STEPNAME = EF[4]; PCT = EF[5] + 0
    SWING = 24
  }
  else if (k == "P") PCT = EF[2] + 0
  else if (k == "A") ASK = EF[2]
  else if (k == "a") ASK = ""
  else if (k == "W") GLF = 4
  else if (k == "M") {
    MCUR = EF[2] + 0
    MN = n - 2
    for (i = 1; i <= MN; i++) MI[i] = EF[i + 2]
    MENU = 1; MDIRTY = 1
  }
  else if (k == "m") { MENU = 0; MDIRTY = 1 }
  else if (k == "Q") { QUIT = EF[2]; QMSG = EF[3]; QW = EF[4] + 0 }
}

# Sous la sphère : la tâche en cours (ou la question posée), puis la progression.
function ui_draw(   txt, col, el, bw, filled, i, bar, info, clock, sh) {
  txt = ""
  if (ASK != "") { txt = "? " ASK "  [o/N]"; col = (F % 10 < 5) ? 231 : 84 }
  else if (TASK != "") {
    el = NOW - TASKT
    txt = SPIN[F % NSPIN + 1] " " TASK (el >= 3 ? "  " el "s" : "")
    col = 84
  }
  out = out at(CAPROW, 1) BLANK
  if (txt != "") out = out at(CAPROW, int((W - dispw(txt)) / 2) + 1) "\033[1m" fg(col) txt "\033[22m"

  if (SHOWN < PCT) { SHOWN += 2; if (SHOWN > PCT) SHOWN = PCT }
  bw = W > 96 ? 44 : W - 52
  filled = int(SHOWN * bw / 100)
  sh = filled > 2 ? F % filled : -1
  bar = ""
  for (i = 0; i < bw; i++)
    bar = bar (i == sh ? fg(231) "━" : (i < filled ? fg(GRD[int(i * NGR / bw) + 1]) "━" : fg(237) "─"))
  info = sprintf(" %3d %%  %s/%s %s", SHOWN, STEPN, STEPT, STEPNAME)
  el = NOW - t0
  if (el < 0) el = 0
  clock = sprintf("%02d:%02d", int(el / 60), el % 60)
  out = out at(CAPROW + 1, 1) BLANK at(CAPROW + 1, int((W - bw - dispw(info) - 8) / 2) + 1) \
    bar fg(250) info fg(240) "   " clock
}

# Boucle du direct : la sphère respire, une lune tourne, le journal défile en fond.
function live(   a, hidden) {
  SHINE = 999
  MGAIN = 1
  while (QUIT == "") {
    F++
    srand(); NOW = srand()
    # À chaque étape, la lumière fait un tour complet de la sphère.
    if (SWING > 0) { a = -0.72 - 6.2832 * ease(1 - SWING / 24); SWING-- }
    else a = -0.72 + sin(F / 70 * 6.2832) * 0.25
    light(a)
    moon_erase()
    if (MDIRTY) {
      if (MENU) menu_draw(); else menu_close()
      MDIRTY = 0
    }
    # Menu ouvert : la sphère s'efface à moitié derrière lui.
    if (MENU && MGAIN > 0.4) MGAIN -= 0.1
    if (!MENU && MGAIN < 1) MGAIN += 0.1
    ball_draw(MGAIN, 0)
    hidden = MENU && MHIDE
    if (GLF > 0) {
      if (!hidden) { if (GLF % 2 == 0) glitch(); else unglitch() }
      GLF--
    } else if (SHINE <= TW + 8) {
      if (!hidden) title_draw(TR, TC, 999, TCOL, SHINE)
      SHINE += 3
    }
    if (BGDIRTY) { bg_build(); BGDIRTY = 0 }
    else if (NEWF > 0) { bg_row(1); out = out ROWSTR[BGR[1]] }
    if (NEWF > 0) NEWF--
    if (!MENU) {
      moon_draw(3.5 + F / 90 * 6.2832)
      ui_draw()
    }
    poll(0.07)
  }
  menu_close()
  unglitch()
  moon_erase()
  ball_draw(1, 0)
}

# Le journal s'enfonce dans le noir, puis le fond et le bas de l'écran sont vidés.
function bg_fade(   k, i) {
  split("23 22 236", BF, " ")
  for (k = 1; k <= 3; k++) { BGFORCE = BF[k]; bg_build(); frame(0.04) }
  BGFORCE = 0
  # Des lignes vides sont écrites aux mêmes endroits : la sphère n'est pas touchée.
  BGEMPTY = 1
  bg_build()
  out = out at(CAPROW, 1) BLANK at(CAPROW + 1, 1) BLANK
  split("", ROWSTR)
}

# ── finals ──

# Réussite : la lumière fait un tour complet, onde de choc, feu d'artifice, message.
function finale_ok(msg, msgw,   f, t, mc, nb) {
  mc = int((W - msgw) / 2) + 1
  nb = split("22 29 35 41 48 84", RISE, " ")
  for (f = 1; f <= 46; f++) {
    t = ease(f / 46)
    light(-0.72 - 6.2832 * t)
    ball_draw(1, 0)
    title_draw(TR, TC, 999, TCOL, f * 3 - 40)
    if (f >= 6 && f <= 19) shock(f - 5, 12)
    if (f % 8 == 2) burst(W * (0.12 + rand() * 0.76), H * (0.12 + rand() * 0.4), 60)
    particles_step()
    if (f >= 12) out = out at(CAPROW, mc) "\033[1m" fg(RISE[f - 11 > nb ? nb : f - 11]) msg "\033[22m"
    frame(0.02)
  }
  title_draw(TR, TC, 999, TCOL, -99)
  for (f = 1; f <= 18; f++) {
    particles_step()
    out = out at(CAPROW, mc) "\033[1m" fg(84) msg "\033[22m"
    frame(0.035)
  }
  hud_clear()
  dissolve(msg, msgw)
}

# Échec : la sphère vire au rouge, vacille, puis s'éteint.
function finale_fail(msg, msgw,   f, mc) {
  split("88 124 160 196", PALC, " "); TCOL = 196
  split("160 124 88 52 52 16 16 16", FADE, " ")
  mc = int((W - msgw) / 2) + 1
  light(-0.72)
  hud(88)
  for (f = 1; f <= 20; f++) {
    ball_draw(f % 3 == 0 ? 0.3 + rand() * 0.4 : 1, f == 1)
    if (f % 4 == 1) glitch(); else unglitch()
    out = out at(CAPROW, mc) "\033[1m" fg(f % 2 ? 196 : 124) msg "\033[22m"
    frame(0.045)
  }
  unglitch()
  hud_clear()
  dissolve(msg, msgw)
}

BEGIN {
  srand()
  NG = split("0 1 2 3 4 5 6 7 8 9 a b c d e f x", G, " ")
  split("⠀ ⠁ ⠂ ⠃ ⠄ ⠅ ⠆ ⠇ ⠈ ⠉ ⠊ ⠋ ⠌ ⠍ ⠎ ⠏ ⠐ ⠑ ⠒ ⠓ ⠔ ⠕ ⠖ ⠗ ⠘ ⠙ ⠚ ⠛ ⠜ ⠝ ⠞ ⠟ ⠠ ⠡ ⠢ ⠣ ⠤ ⠥ ⠦ ⠧ ⠨ ⠩ ⠪ ⠫ ⠬ ⠭ ⠮ ⠯ ⠰ ⠱ ⠲ ⠳ ⠴ ⠵ ⠶ ⠷ ⠸ ⠹ ⠺ ⠻ ⠼ ⠽ ⠾ ⠿ ⡀ ⡁ ⡂ ⡃ ⡄ ⡅ ⡆ ⡇ ⡈ ⡉ ⡊ ⡋ ⡌ ⡍ ⡎ ⡏ ⡐ ⡑ ⡒ ⡓ ⡔ ⡕ ⡖ ⡗ ⡘ ⡙ ⡚ ⡛ ⡜ ⡝ ⡞ ⡟ ⡠ ⡡ ⡢ ⡣ ⡤ ⡥ ⡦ ⡧ ⡨ ⡩ ⡪ ⡫ ⡬ ⡭ ⡮ ⡯ ⡰ ⡱ ⡲ ⡳ ⡴ ⡵ ⡶ ⡷ ⡸ ⡹ ⡺ ⡻ ⡼ ⡽ ⡾ ⡿ ⢀ ⢁ ⢂ ⢃ ⢄ ⢅ ⢆ ⢇ ⢈ ⢉ ⢊ ⢋ ⢌ ⢍ ⢎ ⢏ ⢐ ⢑ ⢒ ⢓ ⢔ ⢕ ⢖ ⢗ ⢘ ⢙ ⢚ ⢛ ⢜ ⢝ ⢞ ⢟ ⢠ ⢡ ⢢ ⢣ ⢤ ⢥ ⢦ ⢧ ⢨ ⢩ ⢪ ⢫ ⢬ ⢭ ⢮ ⢯ ⢰ ⢱ ⢲ ⢳ ⢴ ⢵ ⢶ ⢷ ⢸ ⢹ ⢺ ⢻ ⢼ ⢽ ⢾ ⢿ ⣀ ⣁ ⣂ ⣃ ⣄ ⣅ ⣆ ⣇ ⣈ ⣉ ⣊ ⣋ ⣌ ⣍ ⣎ ⣏ ⣐ ⣑ ⣒ ⣓ ⣔ ⣕ ⣖ ⣗ ⣘ ⣙ ⣚ ⣛ ⣜ ⣝ ⣞ ⣟ ⣠ ⣡ ⣢ ⣣ ⣤ ⣥ ⣦ ⣧ ⣨ ⣩ ⣪ ⣫ ⣬ ⣭ ⣮ ⣯ ⣰ ⣱ ⣲ ⣳ ⣴ ⣵ ⣶ ⣷ ⣸ ⣹ ⣺ ⣻ ⣼ ⣽ ⣾ ⣿", BRL, " ")
  NSPIN = split("⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏", SPIN, " ")
  NGR = split("29 35 41 42 48 84", GRD, " ")
  NRG = split("ｱ ｲ ｳ ｴ ｵ ｶ ｷ ｸ ｹ ｺ ｻ ｼ ｽ ｾ ｿ ﾀ ﾁ ﾂ ﾃ ﾄ 0 1 2 3 4 5 6 7 8 9 a b c d e f x < > / = + * :", RG, " ")
  split("35 41 48 84", NEWCOL, " ")
  split("0 8 2 10 12 4 14 6 3 11 1 9 15 7 13 5", tmp, " ")
  for (y = 0; y < 4; y++)
    for (x = 0; x < 4; x++) BAY[x, y] = (tmp[y * 4 + x + 1] + 0.5) / 16
  BIT[0, 0] = 1; BIT[0, 1] = 2; BIT[0, 2] = 4; BIT[0, 3] = 64
  BIT[1, 0] = 8; BIT[1, 1] = 16; BIT[1, 2] = 32; BIT[1, 3] = 128
  split("35 41 48 84", PALC, " "); TCOL = 84
  split("48 41 35 29 23 22 16 16", FADE, " ")
  BLANK = rep(" ", W - 1)
  QUIT = ""; ASK = ""; TASK = ""; STEPN = 0; STEPT = 0; MENU = 0; MTOP = 0
  # Fond imposé : les effacements qui suivent remplissent l'écran de cette couleur.
  if (bg != "") printf "\033[48;5;%sm\033[2J", bg

  stage()
  if (resume) band(TR, TC); else intro()

  # Passage au direct : on repart d'un écran net, avec seulement sphère, titre et cadre.
  out = "\033[2J"
  light(-0.72)
  ball_draw(1, 1)
  title_draw(TR, TC, 999, TCOL, -99)
  HUD = 1
  hud(29)
  bg_init()
  printf "" > (events ".ready")
  close(events ".ready")
  live()

  bg_fade()
  if (QUIT == "ok") finale_ok(QMSG, QW)
  else if (QUIT == "fail") finale_fail(QMSG, QW)
  else { hud_clear(); dissolve("", 0) }
  printf "\033[0m"
}
AWK

# ───────────────────────────── plein écran ─────────────────────────────
# bash installe, awk dessine. Les deux ne se parlent que par le fichier
# d'événements : bash y ajoute des lignes, la scène les relit à chaque image.

term_size() {
  local size
  size="$(stty size 2>/dev/null </dev/tty)" || return 1
  ROWS="${size% *}"; COLS="${size#* }"
  case "$ROWS$COLS" in ''|*[!0-9]*) return 1 ;; esac
}

# Lance la scène. $1 = 1 pour reprendre sans ouverture (elle relit alors tous
# les événements déjà écrits et retrouve son état).
stage_start() {
  rm -f "$EVENTS.ready"
  LC_ALL=C awk -v scene=stage -v H="$ROWS" -v W="$COLS" -v events="$EVENTS" \
    -v resume="$1" -v t0="$T0" -v bg="$STAGE_BG" "$CINEMA_AWK" </dev/null &
  STAGE_PID=$!
}

stage_stop() {
  if [ -n "$STAGE_PID" ]; then
    kill "$STAGE_PID" 2>/dev/null || true
    wait "$STAGE_PID" 2>/dev/null || true
    STAGE_PID=""
  fi
}

# Fenêtre redimensionnée : la scène repart à la nouvelle taille.
stage_restart() {
  RESIZED=0
  [ -n "$STAGE_PID" ] || return 0
  stage_stop
  term_size || true
  printf '\033[0m\033[2J'
  stage_start 1
}

# Demande à la scène de conclure (ok | fail | plain) et attend qu'elle ait fini.
stage_end() {
  [ -n "$STAGE_PID" ] || return 0
  RESIZED=0
  printf '%s\n' "Q$TAB$1$TAB${2:-}$TAB${3:-0}" >>"$EVENTS"
  # wait est interrompu par un redimensionnement : on insiste jusqu'à la vraie fin.
  while kill -0 "$STAGE_PID" 2>/dev/null; do wait "$STAGE_PID" 2>/dev/null || true; done
  STAGE_PID=""
}

# Rend l'écran à une commande qui dialogue avec l'utilisateur (mot de passe…),
# puis relance la scène là où elle en était.
with_plain_screen() {
  local rc=0
  if staged; then
    stage_stop
    if [ -n "$SAVED_STTY" ]; then stty "$SAVED_STTY" </dev/tty 2>/dev/null || true; fi
    printf '\033[0m\033[2J\033[H\033[?25h'
  fi
  "$@" || rc=$?
  if staged; then
    stty -echo </dev/tty 2>/dev/null || true
    printf '\033[?25l\033[2J'
    stage_start 1
  fi
  return "$rc"
}

# Passe en plein écran si le terminal s'y prête ; sinon échoue sans rien afficher.
enter_fullscreen() {
  animated && [ "$WANT_FULL" -eq 1 ] && have awk || return 1
  term_size || return 1
  [ "$ROWS" -ge 24 ] && [ "$COLS" -ge 72 ] || return 1

  # La scène est pensée pour un fond noir : elle le peint elle-même, quel que
  # soit le thème du terminal. CONFIG_BG change la couleur (palette 256), et
  # CONFIG_BG= garde le fond du terminal, transparence comprise.
  STAGE_BG="${CONFIG_BG-16}"

  TRANSCRIPT="$(mktemp -t config-journal.XXXXXX)"
  EVENTS="$(mktemp -t config-events.XXXXXX)"
  T0="$(date +%s)"
  SAVED_STTY="$(stty -g </dev/tty 2>/dev/null || true)"
  stty -echo </dev/tty 2>/dev/null || true
  STAGE=1
  printf '\033[?1049h\033[?25l\033[2J'
  if [ "$INTRO" -eq 1 ]; then stage_start 0; else stage_start 1; fi

  # L'installation commence quand l'ouverture est finie.
  until [ -e "$EVENTS.ready" ] || ! kill -0 "$STAGE_PID" 2>/dev/null; do sleep 0.1; done
}

# Quitte l'écran alternatif et rejoue le journal dans le terminal normal.
leave_fullscreen() {
  local animate
  staged || return 0
  stage_stop
  STAGE=0
  if [ -n "$SAVED_STTY" ]; then stty "$SAVED_STTY" </dev/tty 2>/dev/null || true; fi
  printf '\033[0m\033[?1049l\033[?25h'
  rm -f "$EVENTS" "$EVENTS.ready"
  animate=$ANIMATE; ANIMATE=0
  banner
  ANIMATE=$animate
  if [ -n "$TRANSCRIPT" ]; then
    cat "$TRANSCRIPT"
    rm -f "$TRANSCRIPT"
    TRANSCRIPT=""
  fi
}

# ───────────────────────────── choix ─────────────────────────────
# Sans composant nommé sur la ligne de commande, on demande quoi installer :
# un menu dans la scène, ou une question par composant en mode ligne.

MENU_LABEL=("Shell" "Ghostty" "AeroSpace" "SketchyBar" "macOS" "barre de menus" "Dock" "Mission Control" "Simulation" "Lancer l'installation")
MENU_DESC=("zsh, Oh My Zsh, Powerlevel10k" "terminal, Hack Nerd Font" "fenêtres en tuiles" "barre en îlots"
  "réglages système :" "masquée (SketchyBar la remplace)" "masqué" "fenêtres groupées par app"
  "tout montrer sans rien modifier" "")
MENU_INDENT=(0 0 0 0 0 4 4 4 0 0)
MENU_ON=(1 1 1 1 1 1 1 1 0 a)
MENU_CUR=0

menu_event() {
  local line="M$TAB$MENU_CUR" i=0
  while [ "$i" -lt "${#MENU_LABEL[@]}" ]; do
    line="$line$TAB${MENU_ON[$i]}|${MENU_INDENT[$i]}|${MENU_LABEL[$i]}|${MENU_DESC[$i]}"
    i=$((i + 1))
  done
  event "$line"
}

# Reporte les cases du menu dans les réglages de l'installation.
menu_apply() {
  local i=0 name
  SELECTED=""
  for name in $ALL_COMPONENTS; do
    if [ "${MENU_ON[$i]}" = 1 ]; then SELECTED="$SELECTED $name"; fi
    i=$((i + 1))
  done
  MAC_MENUBAR="${MENU_ON[5]}"; MAC_DOCK="${MENU_ON[6]}"; MAC_EXPOSE="${MENU_ON[7]}"
  DRY_RUN="${MENU_ON[8]}"
  CHOSEN=1
}

# Menu dans la scène : flèches ou j/k pour se déplacer, espace pour cocher.
choose_on_stage() {
  local key rest last=$(( ${#MENU_LABEL[@]} - 1 ))
  MENU_ON[8]="$DRY_RUN"
  while :; do
    menu_event
    IFS= read -r -s -n 1 key </dev/tty || key="q"
    case "$key" in
      $'\033')
        rest=""
        IFS= read -r -s -n 2 -t 1 rest </dev/tty || true
        case "$rest" in
          "[A"|"OA") key="k" ;;
          "[B"|"OB") key="j" ;;
          *) key="?" ;;
        esac ;;
    esac
    case "$key" in
      k) MENU_CUR=$(( (MENU_CUR + last) % (last + 1) )) ;;
      j) MENU_CUR=$(( (MENU_CUR + 1) % (last + 1) )) ;;
      " ")
        if [ "$MENU_CUR" -eq "$last" ]; then break; fi
        MENU_ON[$MENU_CUR]=$(( 1 - ${MENU_ON[$MENU_CUR]} )) ;;
      "") break ;;
      q|Q) INTERRUPTED=1; exit 130 ;;
    esac
  done
  event "m"
  menu_apply
}

# Mode ligne : une question par composant, oui par défaut.
ask_default_yes() {
  local answer
  printf '  %s?%s %s %s[O/n]%s ' "$CYN" "$R" "$1" "$D" "$R"
  IFS= read -r answer </dev/tty || answer=""
  case "$answer" in n|N|non|no) return 1 ;; *) return 0 ;; esac
}

choose_in_lines() {
  local i=0
  while [ "$i" -lt 5 ]; do
    if ask_default_yes "Installer ${MENU_LABEL[$i]} (${MENU_DESC[$i]%% :}) ?"; then MENU_ON[$i]=1; else MENU_ON[$i]=0; fi
    i=$((i + 1))
  done
  MENU_ON[8]="$DRY_RUN"
  menu_apply
  # Les trois réglages macOS seront confirmés ensemble, au moment de les appliquer.
  CHOSEN=0
  printf '\n'
}

# Demande quoi installer, sauf si la ligne de commande l'a déjà dit.
choose() {
  [ "$EXPLICIT" -eq 0 ] && [ "$ASSUME_YES" -eq 0 ] && is_macos || return 0
  ( : </dev/tty ) 2>/dev/null || return 0
  if staged; then choose_on_stage; else choose_in_lines; fi
  if [ -z "$SELECTED" ]; then
    if staged; then stage_end plain; leave_fullscreen; fi
    printf '  Rien à installer.\n'
    exit 0
  fi
}

# Nombre d'étapes affichées par la jauge : préparation + composants + démarrage.
count_steps() {
  local name
  STEP_TOTAL=1
  for name in $ALL_COMPONENTS; do
    if wants "$name"; then STEP_TOTAL=$((STEP_TOTAL + 1)); fi
  done
  if wants aerospace || wants sketchybar; then STEP_TOTAL=$((STEP_TOTAL + 1)); fi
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
      shell|ghostty|aerospace|sketchybar|macos) SELECTED="$SELECTED $arg"; EXPLICIT=1 ;;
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
}

linux_packages() {
  if have apt-get; then
    sudo apt-get update -y && sudo apt-get install -y git curl zsh
  elif have dnf; then
    sudo dnf install -y git curl zsh
  elif have pacman; then
    sudo pacman -Sy --noconfirm git curl zsh
  else
    return 1
  fi
}

install_linux_deps() {
  have git && have curl && have zsh && { ok "git, curl et zsh présents"; return; }
  if [ "$DRY_RUN" -eq 1 ]; then info "installerait git, curl et zsh"; return; fi
  # Hors scène : sudo peut demander le mot de passe.
  with_plain_screen linux_packages || die "installe git, curl et zsh à la main"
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

# L'installeur officiel, sans aucune question : il lui faut un sudo déjà ouvert.
# Sur un Mac vierge il installe aussi les outils en ligne de commande Xcode.
brew_bootstrap() {
  NONINTERACTIVE=1 /bin/bash -c \
    "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
}

# Le même en mode interactif, plein écran rendu : solution de repli.
brew_bootstrap_interactive() {
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
}

# Demande le mot de passe une seule fois, hors scène.
sudo_login() {
  printf "\n  %sHomebrew a besoin des droits administrateur pour s'installer.%s\n" "$B" "$R"
  printf "  Tape le mot de passe de ta session macOS (rien ne s'affiche pendant la saisie).\n\n"
  sudo -v
}

# sudo oublie le mot de passe au bout de cinq minutes, et l'installeur en a
# encore besoin après le long téléchargement des outils Xcode : on le rafraîchit.
sudo_keepalive() {
  ( while kill -0 "$$" 2>/dev/null; do sudo -n true 2>/dev/null || exit 0; sleep 50; done ) &
  KEEPALIVE_PID=$!
}

sudo_release() {
  if [ -n "$KEEPALIVE_PID" ]; then
    kill "$KEEPALIVE_PID" 2>/dev/null || true
    KEEPALIVE_PID=""
  fi
}

# Les nouveaux terminaux doivent trouver brew : l'installeur ne touche pas à ~/.zprofile.
brew_profile() {
  local file="$HOME/.zprofile" prefix
  if grep -qs 'brew shellenv' "$file"; then return 0; fi
  if [ "$DRY_RUN" -eq 1 ]; then info "ajouterait Homebrew à ~/.zprofile"; return 0; fi
  prefix="$(brew --prefix)"
  printf '\neval "$(%s/bin/brew shellenv)"\n' "$prefix" >>"$file"
  ok "Homebrew ajouté à ~/.zprofile"
}

ensure_brew() {
  if have brew || load_brew; then
    ok "Homebrew"
    brew_profile
    return
  fi
  [ "$DRY_RUN" -eq 1 ] && { info "installerait Homebrew"; return; }
  confirm "Homebrew est absent. L'installer (demande ton mot de passe) ?" \
    || die "Homebrew est nécessaire pour les composants macOS"

  # Seule la saisie du mot de passe quitte la scène ; l'installation y revient.
  with_plain_screen sudo_login || die "droits administrateur refusés : impossible d'installer Homebrew"
  sudo_keepalive
  info "Homebrew et les outils Xcode se téléchargent : compter 5 à 20 minutes"
  if ! spin "Homebrew" brew_bootstrap; then
    info "nouvel essai avec l'installeur interactif"
    with_plain_screen brew_bootstrap_interactive || die "l'installation de Homebrew a échoué"
    ok "Homebrew"
  fi
  sudo_release
  load_brew || die "Homebrew installé mais introuvable"
  brew_profile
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

  # fastfetch : logo animé (protocole graphique Kitty, Ghostty >= 1.4)
  brew_formula fastfetch
  for file in config.jsonc logo.kitty make-anim.py banner.gif; do
    install_file "$SRC/fastfetch/$file" "$HOME/.config/fastfetch/$file"
  done

  zsh_path="$(command -v zsh || true)"
  if [ -n "$zsh_path" ] && [ "${SHELL:-}" != "$zsh_path" ] && have chsh; then
    if confirm "Faire de zsh le shell par défaut ?"; then
      if [ "$DRY_RUN" -eq 1 ]; then
        run chsh -s "$zsh_path"
      else
        # Hors scène : chsh demande le mot de passe.
        with_plain_screen chsh -s "$zsh_path" \
          || warn "chsh a échoué : lance « chsh -s $zsh_path » à la main"
      fi
    fi
  fi
}

install_ghostty() {
  step "Ghostty"
  brew_cask ghostty
  brew_cask font-hack-nerd-font
  install_file "$SRC/ghostty/config" "$HOME/.config/ghostty/config"

  # Fonds d'écran assortis (terminaux transparents) : copiés, à choisir à la main.
  local wp
  for wp in "$SRC"/wallpapers/*.png; do
    install_file "$wp" "$HOME/Pictures/Wallpapers/vert/$(basename "$wp")"
  done
  todo "Fond d'écran : Réglages → Fond d'écran → ~/Pictures/Wallpapers/vert (1920x1080 écran externe, 3024x1964 écran du Mac)."
}

install_aerospace() {
  step "AeroSpace"
  brew_cask nikitabobko/tap/aerospace
  install_file "$SRC/aerospace/aerospace.toml" "$HOME/.aerospace.toml"
  install_file "$SRC/aerospace/apply.sh" "$HOME/.config/aerospace-apply.sh"
  run chmod +x "$HOME/.config/aerospace-apply.sh"
  # ⌥chiffre : bureaux indépendants par écran
  install_file "$SRC/aerospace/ws.sh" "$HOME/.config/aerospace/ws.sh"
  run chmod +x "$HOME/.config/aerospace/ws.sh"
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
  if [ "$CHOSEN" -eq 0 ]; then
    # Pas de menu : les trois réglages sont proposés ensemble.
    info "barre de menus masquée (SketchyBar la remplace), Dock masqué,"
    info "fenêtres groupées par app dans Mission Control (conseillé par AeroSpace)"
    if ! confirm "Appliquer ces trois réglages système ?"; then
      info "réglages système laissés tels quels"
      return
    fi
  elif [ "$MAC_MENUBAR$MAC_DOCK$MAC_EXPOSE" = 000 ]; then
    info "aucun réglage système coché"
    return
  fi
  if [ "$MAC_MENUBAR" -eq 1 ]; then
    run defaults write NSGlobalDomain _HIHideMenuBar -bool true
    ok "barre de menus masquée"
    todo "Fermer puis rouvrir la session pour que la barre de menus se masque partout."
  fi
  if [ "$MAC_DOCK" -eq 1 ]; then
    run defaults write com.apple.dock autohide -bool true
    ok "Dock masqué"
  fi
  if [ "$MAC_EXPOSE" -eq 1 ]; then
    run defaults write com.apple.dock expose-group-apps -bool true
    ok "fenêtres groupées par app dans Mission Control"
  fi
  if [ "$MAC_DOCK$MAC_EXPOSE" != 00 ]; then run killall Dock; fi
}

summary() {
  local elapsed=$((SECONDS - START_TIME)) line

  if staged; then
    # La barre finit de se remplir, puis la scène conclut.
    event "P${TAB}100"
    sleep 1.2
    if [ "$INTRO" -eq 0 ] || [ "$WARNINGS" -gt 0 ]; then
      stage_end plain
    elif [ "$DRY_RUN" -eq 1 ]; then
      stage_end ok "✓ simulation terminée" 21
    else
      stage_end ok "✓ installation terminée" 23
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
  choose
  count_steps
  if [ "$DRY_RUN" -eq 1 ]; then
    emit "  ${YLW}mode simulation : aucune modification${R}" "mode simulation : aucune modification"
  fi
  emit "  Composants :$B ${SELECTED# }$R" "composants : ${SELECTED# }"

  step "Préparation"
  if is_macos; then
    # Homebrew d'abord : sur un Mac vierge, son installeur apporte les outils Xcode
    # sans fenêtre à cliquer. ensure_clt ne fait alors plus que constater.
    if [ "${SELECTED# }" != "shell" ]; then
      ensure_brew
    fi
    ensure_clt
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
