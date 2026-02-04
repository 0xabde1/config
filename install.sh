#!/usr/bin/env bash
set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/TONUSER/terminal-config.git}"
REPO_DIR="${REPO_DIR:-$HOME/.terminal-config}"

log() { printf "\033[1;32m[bootstrap]\033[0m %s\n" "$*"; }

backup() {
  local f="$1"
  if [ -f "$f" ]; then
    cp "$f" "${f}.bak-$(date +%Y%m%d-%H%M%S)"
    log "Backup: $f -> ${f}.bak-*"
  fi
}

is_macos() { [ "$(uname -s)" = "Darwin" ]; }

install_deps() {
  if is_macos; then
    log "macOS détecté: j'installe rien via brew (tu peux le faire si tu veux)."
    command -v zsh >/dev/null || { echo "Zsh introuvable. Installe-le d'abord."; exit 1; }
    command -v git >/dev/null || { echo "Git introuvable. Installe Xcode Command Line Tools: xcode-select --install"; exit 1; }
    return
  fi

  if command -v apt >/dev/null 2>&1; then
    log "Installation deps via apt…"
    sudo apt update -y
    sudo apt install -y git curl zsh
  elif command -v dnf >/dev/null 2>&1; then
    log "Installation deps via dnf…"
    sudo dnf install -y git curl zsh
  elif command -v pacman >/dev/null 2>&1; then
    log "Installation deps via pacman…"
    sudo pacman -Sy --noconfirm git curl zsh
  else
    echo "Gestionnaire de paquets non supporté. Installe git/curl/zsh manuellement."
    exit 1
  fi
}

install_omz() {
  if [ ! -d "$HOME/.oh-my-zsh" ]; then
    log "Installation Oh My Zsh…"
    RUNZSH=no CHSH=no sh -c \
      "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)"
  else
    log "Oh My Zsh déjà présent."
  fi
}

install_p10k() {
  local custom="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"
  if [ ! -d "$custom/themes/powerlevel10k" ]; then
    log "Installation Powerlevel10k…"
    git clone --depth=1 https://github.com/romkatv/powerlevel10k.git \
      "$custom/themes/powerlevel10k"
  else
    log "Powerlevel10k déjà présent."
  fi
}

install_plugins() {
  local custom="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"
  mkdir -p "$custom/plugins"

  declare -A plugins=(
    [zsh-autosuggestions]="https://github.com/zsh-users/zsh-autosuggestions.git"
    [zsh-syntax-highlighting]="https://github.com/zsh-users/zsh-syntax-highlighting.git"
    [fast-syntax-highlighting]="https://github.com/zdharma-continuum/fast-syntax-highlighting.git"
  )

  for p in "${!plugins[@]}"; do
    if [ ! -d "$custom/plugins/$p" ]; then
      log "Install plugin: $p"
      git clone --depth=1 "${plugins[$p]}" "$custom/plugins/$p"
    else
      log "Plugin déjà présent: $p"
    fi
  done
}

fetch_repo() {
  if [ -d "$REPO_DIR/.git" ]; then
    log "Repo déjà cloné, update…"
    git -C "$REPO_DIR" pull --ff-only
  else
    log "Clone repo: $REPO_URL -> $REPO_DIR"
    git clone "$REPO_URL" "$REPO_DIR"
  fi
}

deploy_files() {
  backup "$HOME/.zshrc"
  backup "$HOME/.aliases.zsh"
  backup "$HOME/.p10k.zsh"

  cp "$REPO_DIR/.zshrc" "$HOME/.zshrc"
  cp "$REPO_DIR/.aliases.zsh" "$HOME/.aliases.zsh"
  cp "$REPO_DIR/.p10k.zsh" "$HOME/.p10k.zsh"

  log "Fichiers déployés dans ~/"
}

set_default_shell() {
  if [ "${SHELL:-}" != "$(command -v zsh)" ]; then
    log "Change le shell par défaut vers zsh (si autorisé)…"
    if command -v chsh >/dev/null 2>&1; then
      chsh -s "$(command -v zsh)" || true
    fi
  fi
}

main() {
  install_deps
  install_omz
  install_p10k
  install_plugins
  fetch_repo
  deploy_files
  set_default_shell
  log "✅ OK. Ouvre un nouveau terminal ou fais: exec zsh"
}

main "$@"
