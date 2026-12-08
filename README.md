# config

Mon poste macOS, installable en une commande : tiling, barre, terminal, shell.

![L'installeur en plein écran : scène d'ouverture, tableau de bord, scène de fin](assets/install.gif)

```sh
bash -c "$(curl -fsSL https://raw.githubusercontent.com/0xabde1/config/main/install.sh)"
```

| dossier | outil | rôle |
|:--|:--|:--|
| `aerospace/` | [AeroSpace](https://github.com/nikitabobko/AeroSpace) | gestionnaire de fenêtres en tuiles, 10 espaces, tout sur `⌥` |
| `sketchybar/` | [SketchyBar](https://github.com/FelixKratz/SketchyBar) + [SbarLua](https://github.com/FelixKratz/SbarLua) | barre en îlots, décrite par un seul fichier `studio.json` |
| `ghostty/` | [Ghostty](https://ghostty.org) | terminal : Hack Nerd Font, Catppuccin Mocha, fond translucide, terminal rapide sur `⌘` + `` ` `` |
| racine | zsh + [Oh My Zsh](https://ohmyz.sh) + [Powerlevel10k](https://github.com/romkatv/powerlevel10k) | shell, alias, prompt |

## Installation

Le script installe Homebrew s'il manque, puis les apps, les polices et les configs. Rien n'est écrasé sans filet : chaque fichier remplacé est d'abord copié dans `~/.config-backup/<date>/`.

Pour voir ce qu'il ferait sans toucher à rien :

```sh
git clone https://github.com/0xabde1/config.git && cd config
./install.sh --dry-run
```

### Composants

Tous sont installés par défaut ; on peut n'en nommer que certains, par exemple `./install.sh shell ghostty`.

| composant | ce qu'il installe |
|:--|:--|
| `shell` | Oh My Zsh, Powerlevel10k, plugins, `.zshrc`, `.aliases.zsh`, `.p10k.zsh` |
| `ghostty` | Ghostty, Hack Nerd Font, la config |
| `aerospace` | AeroSpace, `~/.aerospace.toml`, `~/.config/aerospace-apply.sh` |
| `sketchybar` | SketchyBar, Lua (épinglé), SbarLua, polices et outils des widgets |
| `macos` | barre de menus et Dock masqués, fenêtres groupées par app dans Mission Control (demande confirmation) |

### Options

| option | effet |
|:--|:--|
| `-n`, `--dry-run` | affiche ce qui serait fait, sans rien modifier |
| `-y`, `--yes` | répond oui à toutes les questions |
| `--no-intro` | plein écran, mais sans les scènes d'ouverture et de fin |
| `--no-fullscreen` | affichage ligne à ligne, avec les indicateurs animés |
| `--no-anim` | aucune animation |
| `-h`, `--help` | l'aide |

Variables d'environnement : `REPO_URL` et `REPO_DIR` (clone du dépôt, `~/.mac-config` par défaut), `BACKUP_DIR` (sauvegardes).

### À savoir

- Au premier lancement, macOS demande d'autoriser AeroSpace dans Réglages › Confidentialité › Accessibilité. Le script attend une minute, puis indique la commande à relancer.
- Le plein écran demande une fenêtre d'au moins 72 × 24 ; en dessous, sans terminal ou avec `NO_COLOR`, le script repasse seul en mode ligne.
- `Ctrl-C` rend le terminal dans son état normal et réaffiche le journal.
- Sous Linux, seul `shell` est installé.

## L'installeur

Tout tient dans `install.sh`, sans dépendance : du bash compatible avec la version 3.2 livrée par macOS, et awk pour les scènes.

- **Plein écran du début à la fin.** L'écran alternatif est découpé en un en-tête fixe, un journal qui défile et un pied avec la progression. À la sortie, le journal complet est réaffiché dans le terminal normal : rien ne se perd.
- **Le logo est calculé, pas stocké.** La sphère tramée de l'avatar est redessinée à chaque image en points braille, à travers une trame de Bayer. C'est ce qui permet de faire tourner la lumière, de mettre une lune en orbite, de réduire la sphère et de l'envoyer dans l'en-tête.
- **Une scène par issue.** Ouverture, fin avec feu d'artifice, et sphère rouge qui vacille si une étape échoue. Dans ce cas, les dernières lignes de la commande fautive sont affichées.

## AeroSpace

Clavier AZERTY Mac : les commentaires du fichier donnent la vraie touche à presser.

| raccourci | action |
|:--|:--|
| `⌥` + `1`…`0` | aller à l'espace 1…10 |
| `⌥⇧` + `1`…`0` | y envoyer la fenêtre et la suivre |
| `⌥` + `H` `J` `K` `L` ou flèches | changer de fenêtre |
| `⌥` + `Entrée` | nouvelle fenêtre Ghostty |
| `⌥` + `D` | Spotlight |
| `⌥` + `F` | plein écran |
| `⌥` + `E` | tuiles ↔ accordéon |
| `⌥` + `R` | mode redimensionnement |
| `⌥` + `Tab` | espace précédent |

Flottantes par défaut : Réglages, Finder, Moniteur d'activité, Calculette, Messages, WhatsApp. Musique et Spotify vont sur l'espace 9.

```sh
cp aerospace/aerospace.toml ~/.aerospace.toml
aerospace reload-config
```

`aerospace/apply.sh fichier.toml` installe une config en testant d'abord sa validité, et restaure l'ancienne si elle est refusée.

## SketchyBar

La barre n'est pas codée item par item : `studio.json` décrit le design (thème, hauteur, îlots, liste des widgets) et `studio/engine.lua` le monte au démarrage.

Widgets du design actuel (« Obsidienne ») : menu Apple, espaces, app active, menus de l'app, mode AeroSpace, média, météo, CPU, RAM, disque, réseau, Wi-Fi, Bluetooth, volume, batterie, clavier, date, heure.

```sh
brew install FelixKratz/formulae/sketchybar lua
cp -R sketchybar ~/.config/sketchybar
~/.config/sketchybar/rebuild-sbarlua.sh   # compile SbarLua et relance la barre
```

- `apply.sh [design.json]` : installe un design, recalcule la marge haute d'AeroSpace selon la hauteur de la barre, relance le tout.
- `rebuild-sbarlua.sh` : à relancer si la barre reste vide après une mise à jour de `lua` par Homebrew (le module C de SbarLua dépend de la version de Lua). L'installeur épingle `lua` pour l'éviter.
- Les petits programmes C de `helpers/` se compilent tout seuls au lancement.
- La météo vient de [wttr.in](https://wttr.in), localisée par IP.

## Ghostty

```sh
mkdir -p ~/.config/ghostty && cp ghostty/config ~/.config/ghostty/config
```

Splits sur `⌘D` / `⌘⇧D`, navigation entre splits sur `⌘` + `H` `J` `K` `L`.

## Shell

```sh
./install.sh shell
```

Installe Oh My Zsh, Powerlevel10k et les plugins (`zsh-autosuggestions`, `zsh-syntax-highlighting`, `fast-syntax-highlighting`), puis copie `.zshrc`, `.aliases.zsh` et `.p10k.zsh` dans `~` en sauvegardant les fichiers existants.

## Crédits

`sketchybar/helpers/` et `icons.lua` partent des [dotfiles de FelixKratz](https://github.com/FelixKratz/dotfiles).
