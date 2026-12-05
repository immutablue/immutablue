# gowl: Stickers and Emoji

Two siblings in the `Super+space` menu, both typed into whatever window had
focus:

- **Emoji** — `:fire`, `:thumbs up`, `:shrug`. Every Unicode 17.0 emoji (with
  CLDR keywords) is compiled into libgowl; your own kaomoji and symbols go in
  one YAML file. An emoji is text, so it goes into terminals too.
- **Stickers** — `;objection`. Images from a library of libresticker-compatible
  packs under `~/.local/share/gowl/stickers/`, pasted into the window (or, in a
  terminal, only copied). Nothing is bundled: you import packs.

| How gowl runs | `emoji` / `stickers` modules |
|---|---|
| standalone `gowl` | **opt-in**: `modules: {emoji: {enabled: true}, stickers: {enabled: true}}` — and **`gabbrev` too**, because both insert through it |
| `emacs --gowl` | loaded by default (`cmacs-gowl-emoji-enabled`, `cmacs-gowl-stickers-enabled`); configured from Elisp |

```yaml
# ~/.config/gowl/config.yaml (standalone)
modules:
  emoji:    { enabled: true, skin_tone: none }
  stickers: { enabled: true }
  gabbrev:  { enabled: true }
  menu:     { enabled: true }
```

With a module off, `:` or `;` in the menu shows one line (*Emoji are off* /
*Stickers are off*) naming the key to set, and the menu entry is hidden. Check:
`gowl-msg emoji-status`, `gowl-msg sticker-status` (both answer `OK {...}`).

Related: [`gowl.md`](gowl.md) (the menu, `gowl-msg`),
[`gowl-gabbrev.md`](gowl-gabbrev.md) (the insert/paste pipeline).

## Programs

| Program | What it does | Needs a compositor |
|---|---|---|
| `gowl-emoji` | `search`, `list [GROUP]`, `list --groups`, `recent [N]`, `favorites`, `info`, `fav X on\|off`, `used`, `insert`, `copy`, `doctor`; `--json`, `--tone TONE` | only `insert`, `copy` |
| `gowl-sticker` | `import ZIP…`, `export --format pack\|export\|matrix [-o OUT] TARGET`, `list`, `search`, `new-collection`, `new-pack`, `add`, `tag`, `favorite`, `mv`, `mv-pack`, `rename`, `rm`, `thumb`, `doctor`, `paste`, `copy`; `--json`, `--dir DIR` | only `paste`, `copy` |
| `gowl-sticker-manager` | a GTK4/libadwaita window over the library, for a session without cmacs | no |

`gowl-sticker` and `gowl-sticker-manager` need libarchive at build time; images
built before immutablue added `libarchive-devel` to `build_deps` (December 2026)
do not have them — `command -v gowl-sticker` tells. On freebsd-be they are not
built. `gowl-emoji` is always there.

## Emoji

- **Menu**: `:` and words (every word must match a name or keyword;
  `:thumbs_up:` works). `:` alone lists recents. *Super+space → Emoji* has
  Recent, Favourites, one entry per Unicode group and *Your own*. Results draw
  as a grid of glyphs (arrows/Ctrl+h/j/k/l in two dimensions, Return inserts,
  Alt+1..9 the Nth).
- **Return**: typed through gabbrev (`gabbrev-insert`) — a text-input-v3
  commit, or a paste with the right chord (Ctrl+Shift+V in terminals) and the
  clipboard restored. If focus moved meanwhile, or gabbrev refused (not loaded,
  a password window), it is **copied** instead with a toast.
- **Recents** are shared by the menu, `gowl-emoji` and cmacs through
  `~/.local/state/gowl/emoji-stats.tsv`.
- **Colour glyphs** need a colour emoji font (`google-noto-color-emoji-fonts`
  on Fedora); `fc-match emoji` names the one in use.

Your own entries and extra keywords, `~/.config/gowl/emoji.yaml` (re-read when
its mtime changes; `gowl-msg emoji-reload` forces it):

```yaml
entries:
  - text: '¯\_(ツ)_/¯'        # single quotes: "\_" in double quotes is an escape
    name: shrug
    keywords: [kaomoji, dunno]
    group: Kaomoji            # default group: Custom (menu: Your own)
keywords:
  "👍": [ack, lgtm]
```

Avoid `{{…}}` in an entry's text: gabbrev's renderer would read it as a
variable.

| `modules.emoji` key | Default | Meaning |
|---|---|---|
| `skin_tone` | `none` | `light`, `medium-light`, `medium`, `medium-dark`, `dark` (or `0`–`5`) |
| `paste_mode` | `auto` | `auto` inserts; `copy` only ever copies |
| `copy_only_apps` | none | app_id globs that only get the clipboard |
| `toast_on_copy` | `true` | toast when it copied instead |
| `emacs_insert` | `true` | under cmacs, Emacs frames get it from cmacs |
| `custom_file` | `~/.config/gowl/emoji.yaml` | your entries |

`modules.menu.emoji-size` (56) sizes the glyph cells.

```bash
gowl-emoji search fire
gowl-emoji insert "$(gowl-emoji list | fzf | cut -f1)"   # TEXT<TAB>NAME<TAB>GROUP<TAB>KEYWORDS
gowl-emoji fav thumbs_up on
gowl-msg emoji-rule-test org.libreoffice.writer          # why it would copy, not insert
```

## Stickers

Get packs (libresticker's release page has `*-matrix.zip` files) and import
them. Each zip becomes one new collection; an import is all-or-nothing and
refuses absolute paths, `..`, links, non-images and oversize archives:

```bash
gowl-sticker import ~/Downloads/wonton-lawyer-matrix.zip
gowl-sticker list                                       # collections
gowl-sticker new-pack --author "Me" "Reaction faces"   # into the `mine' collection
gowl-sticker add --pack reaction-faces --tags smug,lol ~/Pictures/smug.png
gowl-sticker add --pack reaction-faces --name Wave --from-clipboard   # needs wl-clipboard
gowl-sticker tag mine/reaction-faces/smug.png --mood smug
gowl-sticker export --format pack mine/reaction-faces -o faces.zip
gowl-sticker doctor                                     # packs that did not load, and why
```

A sticker's id is `COLLECTION/PACK/FILE`. The library is
`$GOWL_STICKER_DIR`, else `~/.local/share/gowl/stickers/`; each pack is a
folder with libresticker's `pack.json` (left pure) and gowl's own
`pack.gowl.yaml` (moods, favourites, an image cache). Editing it by hand is
fine — readers notice changed folder mtimes within a second. `rm` goes to the
desktop trash.

- **Menu**: `;` and words (name, tag, mood, pack, collection); `;` alone lists
  favourites and recents. Results draw as a thumbnail grid
  (`modules.menu.sticker-size`, 96). A pack of its own in `menu.yaml`:
  `provider: "stickers:COLLECTION/PACK"` (also `stickers:COLLECTION`,
  `stickers:recent`, `stickers:favorites`).
- **Return**: the sticker goes on the clipboard in three forms (its own type,
  a PNG twin, a `text/uri-list`), the paste chord is pressed, and the old
  clipboard is put back — gabbrev's `gabbrev-insert-image`. Terminals and
  anything in `copy_only_apps` get a **copy** and a toast. Password windows are
  refused.

| `modules.stickers` key | Default | Meaning |
|---|---|---|
| `paste_mode` | `auto` | `auto` (paste except copy-only apps), `allow` (paste only into `paste_apps`), `copy` |
| `copy_only_apps` | the terminal list | **replaces** the list; `default` restores it |
| `copy_only_apps_extra` | none | **added** to it |
| `paste_apps` | none | the only apps that paste in `allow` mode |
| `paste_chord` / `paste_chords` | `ctrl+v` / none | chord; `"GLOB=CHORD"` per app, first match wins |
| `restore_clipboard`, `toast_on_copy`, `emacs_insert` | `true` | |
| `directory` | the XDG folder | another library |

Globs match the app_id case-insensitively (an XWayland window's app_id is its
X11 class). `gowl-msg sticker-rule-test APP_ID` says what Return would do and
which rule decided; `sticker-config` prints the rules in force.

## Driving them

| Text command (`gowl-msg …`) | Reply |
|---|---|
| `emoji-insert TEXT\|NAME`, `emoji-copy …` | `OK insert TEXT` / `OK copy TEXT` / `OK emacs TEXT` |
| `emoji-search [Q]`, `emoji-recent [N]` | `OK [...]` JSON |
| `emoji-favorite X on\|off`, `emoji-reload`, `emoji-status`, `emoji-config`, `emoji-rule-test APP` | |
| `sticker-paste ID`, `sticker-copy ID` | `OK paste ID` / `OK copy ID` / `OK emacs ID` |
| `sticker-search [Q]`, `sticker-favorite ID on\|off`, `sticker-reload`, `sticker-status`, `sticker-config`, `sticker-rule-test APP` | |
| `menu-filter :` / `menu-filter ;` | open the menu at the emoji / sticker search |
| `menu-state` | `OK closed`, or `OK open grid\|list COLS CURSOR WHAT` |

Events (`gowl-msg -s`): `EVENT emoji inserted|copied|insert-emacs|failed TEXT`,
`EVENT stickers pasted ID`, `copied ID REASON`, `insert-emacs ID`,
`failed ID REASON`. An emoji key of your own (`keybinds:` is a mapping keyed
by the chord — gowl's `emoji.org` shows a list, which the parser ignores):

```yaml
keybinds:
  "Super+Ctrl+period": { action: ipc_command, arg: "menu-filter :" }
```

## Under cmacs

Both modules are loaded; set keys from Elisp (`cmacs-gowl-emoji-*`,
`cmacs-gowl-stickers-*`), which cmacs pushes into the module — YAML keys under
`modules.emoji`/`modules.stickers` are overridden. Super+semicolon opens the
sticker search (`cmacs-gowl-stickers-key`), Super+Ctrl+period the emoji search
(`cmacs-gowl-emoji-key`). `M-x cmacs-stickers` is the manager as a buffer,
`cmacs-stickers-add-screenshot` makes a sticker from a screen region,
`cmacs-imgedit-save-as-sticker` saves the image being edited, and
`M-x cmacs-emoji-insert` is a completing-read picker sharing the same recents.
Full pages: `/usr/share/emacs/*/doc_org/cmacs/deps/gowl/emoji.org` and
`stickers.org`.

## Troubleshooting

| Symptom | Check |
|---|---|
| `:`/`;` shows *Emoji/Stickers are off* | standalone: enable the module (and `gabbrev`) |
| Return does nothing, emoji ends up on the clipboard | gabbrev not loaded, or a password window (deny list) — the toast says which |
| It copies instead of pasting | `gowl-msg sticker-rule-test APP_ID` / `emoji-rule-test APP_ID` names the rule |
| Boxes (tofu) instead of emoji | no colour emoji font; `fc-match emoji` |
| Kaomoji lost a backslash | double-quoted YAML — use single quotes |
| An entry or pack is missing | `gowl-emoji doctor`, `gowl-sticker doctor` |
| An app pastes nothing | it takes one image type only; `wl-paste -l` after `gowl-sticker copy ID` shows what was offered |
| WebP/GIF thumbnails blank | gdk-pixbuf has no WebP loader: needs `webp-pixbuf-loader` in the image |
| `gowl-sticker: command not found` | image built before libarchive was a build dependency, or freebsd-be — update the image |
| Recents differ between programs | they share one file only with the same `XDG_STATE_HOME` |
