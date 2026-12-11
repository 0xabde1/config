# fastfetch tout en haut (avant l'instant prompt) : logo + prompt apparaissent d'un seul bloc
[[ -o interactive && -t 1 ]] && command -v fastfetch >/dev/null && fastfetch

# --- Powerlevel10k instant prompt (doit rester en haut) ---
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi

# --- Oh My Zsh ---
export ZSH="${ZSH:-$HOME/.oh-my-zsh}"
ZSH_THEME="powerlevel10k/powerlevel10k"

# Plugins (nécessitent d'être installés si pas "core" OMZ)
plugins=(git web-search zsh-autosuggestions zsh-syntax-highlighting fast-syntax-highlighting)

source "$ZSH/oh-my-zsh.sh"

# --- Aliases / Custom ---
[[ -f "$HOME/.aliases.zsh" ]] && source "$HOME/.aliases.zsh"

# --- Powerlevel10k config ---
[[ -f "$HOME/.p10k.zsh" ]] && source "$HOME/.p10k.zsh"

# --- SSH agent (portable) ---
# Sur macOS, -K est déprécié selon versions; on tente -K puis fallback sans -K.
if command -v ssh-add >/dev/null 2>&1; then
  ssh-add --apple-use-keychain ~/.ssh/id_ed25519 2>/dev/null || \
  ssh-add -K ~/.ssh/id_ed25519 2>/dev/null || \
  ssh-add ~/.ssh/id_ed25519 2>/dev/null || true
fi
