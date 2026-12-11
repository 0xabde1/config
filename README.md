# config

Mon poste macOS, installable en une commande : tiling, barre, terminal, shell.

![L'installeur en plein écran : pluie de caractères, le logo s'allume, le journal défile derrière lui, puis le final](assets/install.gif)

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

Le script installe Homebrew et les outils Xcode s'ils manquent, puis les apps, les polices et les configs. Rien n'est écrasé sans filet : chaque fichier remplacé est d'abord copié dans `~/.config-backup/<date>/`.

Pour voir ce qu'il ferait sans toucher à rien :

```sh
git clone https://github.com/0xabde1/config.git && cd config
./install.sh --dry-run
```

### Composants

Lancé sans rien préciser, le script ouvre un menu après l'ouverture : on coche ce qu'on veut installer (flèches, espace, entrée), on choisit un par un les réglages macOS, et on peut basculer en simulation. Pour s'en passer, nommer les composants (`./install.sh shell ghostty`) ou tout prendre avec `--yes`.

| composant | ce qu'il installe |
|:--|:--|
| `shell` | Oh My Zsh, Powerlevel10k, plugins, `.zshrc`, `.aliases.zsh`, `.p10k.zsh` |
| `ghostty` | Ghostty, Hack Nerd Font, la config |
| `aerospace` | AeroSpace, `~/.aerospace.toml`, `~/.config/aerospace-apply.sh` |
| `sketchybar` | SketchyBar, Lua (épinglé), SbarLua, polices et outils des widgets |
| `macos` | barre de menus masquée, Dock masqué, fenêtres groupées par app dans Mission Control (chacun au choix dans le menu) |

### Options

| option | effet |
|:--|:--|
| `-n`, `--dry-run` | affiche ce qui serait fait, sans rien modifier |
| `-y`, `--yes` | installe tout sans menu et répond oui à toutes les questions |
| `--no-intro` | plein écran, mais sans l'ouverture ni le final |
| `--no-fullscreen` | affichage ligne à ligne, avec les indicateurs animés |
| `--no-anim` | aucune animation |
| `-h`, `--help` | l'aide |

Variables d'environnement : `REPO_URL` et `REPO_DIR` (clone du dépôt, `~/.mac-config` par défaut), `BACKUP_DIR` (sauvegardes).

### À savoir

- **Mac vierge** : rien à préparer. Le script tourne dans le Terminal d'origine, demande le mot de passe une seule fois, puis installe Homebrew et les outils en ligne de commande Xcode sans quitter la scène. Compter 5 à 20 minutes pour cette étape. Il ajoute aussi Homebrew à `~/.zprofile`.
- Au premier lancement, macOS demande d'autoriser AeroSpace dans Réglages › Confidentialité › Accessibilité. Le script attend une minute, puis indique la commande à relancer.
- La scène peint son propre fond noir, quel que soit le thème du terminal. `CONFIG_BG=` (vide) garde le fond du terminal, transparence comprise ; `CONFIG_BG=233` choisit une autre couleur de la palette 256.
- Le plein écran demande une fenêtre d'au moins 72 × 24 ; en dessous, sans terminal ou avec `NO_COLOR`, le script repasse seul en mode ligne.
- `Ctrl-C` rend le terminal dans son état normal et réaffiche le journal.
- Sous Linux, seul `shell` est installé.

## L'installeur

Tout tient dans `install.sh`, sans dépendance ni police particulière : du bash compatible avec la version 3.2 livrée par macOS, awk pour la scène, et seulement des caractères Unicode courants (braille, blocs, filets). Il s'affiche donc tel quel dans le Terminal d'un Mac neuf.

- **Une seule scène, du début à la fin.** Une pluie de caractères s'écarte, le logo s'allume, reste au centre pendant toute l'installation, puis conclut. Le journal défile en fond, en vert sombre : il part du bas de l'écran, remonte et passe derrière la sphère, la ligne la plus récente étant la plus lumineuse. La tâche en cours et la progression s'affichent sous le logo. À la sortie, le journal complet est réaffiché dans le terminal normal : rien ne se perd.
- **Le logo est calculé, pas stocké.** La sphère tramée de l'avatar est redessinée à chaque image en points braille, à travers une trame de Bayer. C'est ce qui permet de faire tourner la lumière (un tour complet à chaque étape) et de mettre une lune en orbite.
- **bash installe, awk dessine.** La scène est un processus awk qui tourne en parallèle ; bash lui envoie des événements (ligne de journal, tâche, étape, question) par un simple fichier, relu à chaque image.
- **Une conclusion par issue.** Feu d'artifice si tout s'est bien passé, sphère rouge qui vacille si une étape échoue. Dans ce cas, les dernières lignes de la commande fautive sont affichées.
- **Les questions se posent dans la scène**, et une touche suffit. Seules les commandes qui demandent un mot de passe (installeur Homebrew, `chsh`) reprennent l'écran le temps de s'exécuter.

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

## Fond d'écran

`wallpapers/` : carte topographique vert sombre, volontairement calme pour rester lisible derrière des terminaux transparents. Une version par écran (1920×1080 à lignes épaissies pour un écran externe, 3024×1964 pour l'écran du Mac, 3840×2160 pour MacLock). `./install.sh ghostty` les copie dans `~/Pictures/Wallpapers/vert` ; le choix se fait à la main dans Réglages → Fond d'écran. `make.py` les régénère (numpy + Pillow).

## MacLock

`maclock/` : config de [MacLock](https://github.com/0xabde1/maclock), bannière animée sur la carte topographique. À copier dans `~/.config/maclock`.

## Shell

```sh
./install.sh shell
```

Installe Oh My Zsh, Powerlevel10k et les plugins (`zsh-autosuggestions`, `zsh-syntax-highlighting`, `fast-syntax-highlighting`), puis copie `.zshrc`, `.aliases.zsh` et `.p10k.zsh` dans `~` en sauvegardant les fichiers existants.

Installe aussi `fastfetch` avec le logo animé : `fastfetch/logo.kitty` contient les 48 images de `banner.gif` au format du protocole graphique Kitty, que Ghostty (≥ 1.4) anime lui-même en boucle. Pour changer de GIF ou de taille : `python3 make-anim.py banner.gif logo.kitty 15 0 512` (Pillow requis), puis ajuster `width`/`height` dans `config.jsonc`. Le vert du logo (`#5CFF8A`) est repris par le prompt et par la palette de Ghostty.

## Crédits

`sketchybar/helpers/` et `icons.lua` partent des [dotfiles de FelixKratz](https://github.com/FelixKratz/dotfiles).
