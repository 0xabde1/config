# config

Ma config de poste macOS : tiling, barre, terminal, shell.

| dossier | outil | rôle |
|:--|:--|:--|
| `aerospace/` | [AeroSpace](https://github.com/nikitabobko/AeroSpace) | gestionnaire de fenêtres en tuiles, 10 espaces, tout sur `⌥` |
| `sketchybar/` | [SketchyBar](https://github.com/FelixKratz/SketchyBar) + [SbarLua](https://github.com/FelixKratz/SbarLua) | barre en îlots, décrite par un seul fichier `studio.json` |
| `ghostty/` | [Ghostty](https://ghostty.org) | terminal : Hack Nerd Font, Catppuccin Mocha, fond translucide, terminal rapide sur `⌘` + `` ` `` |
| racine | zsh + [Oh My Zsh](https://ohmyz.sh) + [Powerlevel10k](https://github.com/romkatv/powerlevel10k) | shell, alias, prompt |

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

```sh
cp aerospace/aerospace.toml ~/.aerospace.toml
aerospace reload-config
```

`aerospace/apply.sh fichier.toml` installe une config en testant d'abord sa validité, et restaure l'ancienne si elle est refusée.

## SketchyBar

La barre n'est pas codée item par item : `studio.json` décrit le design (thème, hauteur, îlots, liste des widgets) et `studio/engine.lua` le monte au démarrage.

Widgets du design actuel (« Obsidienne ») : menu Apple, espaces, app active, menus de l'app, mode AeroSpace, média, météo, CPU, RAM, disque, réseau, Wi-Fi, Bluetooth, volume, batterie, clavier, date, heure.

```sh
brew install sketchybar lua
cp -R sketchybar ~/.config/sketchybar
~/.config/sketchybar/rebuild-sbarlua.sh   # compile SbarLua et relance la barre
```

- `apply.sh [design.json]` : installe un design, recalcule la marge haute d'AeroSpace selon la hauteur de la barre, relance le tout.
- `rebuild-sbarlua.sh` : à relancer si la barre reste vide après une mise à jour de `lua` par Homebrew (le module C de SbarLua dépend de la version de Lua).
- Les petits programmes C de `helpers/` se compilent tout seuls au lancement.
- La météo vient de [wttr.in](https://wttr.in), localisée par IP.

## Ghostty

```sh
mkdir -p ~/.config/ghostty && cp ghostty/config ~/.config/ghostty/config
```

Splits sur `⌘D` / `⌘⇧D`, navigation entre splits sur `⌘` + `H` `J` `K` `L`.

## Shell

```sh
bash -c "$(curl -fsSL https://raw.githubusercontent.com/0xabde1/config/main/install.sh)"
```

Installe Oh My Zsh, Powerlevel10k et les plugins, puis copie `.zshrc`, `.aliases.zsh` et `.p10k.zsh` dans `~` en sauvegardant les fichiers existants.

## Crédits

`sketchybar/helpers/` et `icons.lua` partent des [dotfiles de FelixKratz](https://github.com/FelixKratz/dotfiles).
