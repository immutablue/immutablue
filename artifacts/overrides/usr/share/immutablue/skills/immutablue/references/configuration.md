# Configuring Immutablue

Read this before changing any system setting on a machine running Immutablue.

The question to answer first is **which layer owns this setting**. There are four,
and putting a change in the wrong one is how it gets silently reverted on the next
update.

| Layer | Path | Survives update? |
|-------|------|------------------|
| Image defaults | `/usr/immutablue/settings.yaml` | replaced by the update |
| System override | `/etc/immutablue/settings.yaml` | yes |
| User override | `~/.config/immutablue/settings.yaml` | yes |
| The image itself | the git repo — see [`building.md`](building.md) | yes, everywhere |

## Immutablue's own settings

`immutablue-settings` resolves a key across the cascade, highest priority first:
`~/.config/immutablue/settings.yaml` → `/etc/immutablue/settings.yaml` →
`/usr/immutablue/settings.yaml`.

```bash
immutablue-settings .immutablue.run_bootc_update      # read one key
cat /usr/immutablue/settings.yaml                     # see every key and its default
```

To change one, copy just that key into `/etc/immutablue/settings.yaml` (system-wide)
or `~/.config/immutablue/settings.yaml` (one user). **Never edit
`/usr/immutablue/settings.yaml`** — it is read-only and replaced on update.

```bash
sudo mkdir -p /etc/immutablue
sudo tee -a /etc/immutablue/settings.yaml <<'YAML'
immutablue:
  run_flatpak_user_update: false
YAML
```

The file is read with `yq`, so it must be a valid YAML mapping. The cascade merges
by key lookup, not by deep merge of documents: a key is taken from the first file
that defines it.

### What is actually settable

Read the shipped file rather than guessing — it is commented per key. The broad
groups today:

- `immutablue.run_*` — which components `immutablue-update` touches (bootc,
  distrobox, flatpak system/user, brew), and whether install runs on update
- `immutablue.snapshot_before_update`, `snapshot_keep` — `/var` snapshot policy
- `immutablue.gen.*` — output paths for the Lima and qcow2 generators
- `immutablue.header.*` — connectivity detection and preferred terminal
- `immutablue.profile.*` — starship, brew completions, fzf-git, `ulimit -n`
- `services.syncthing.*`, `kuberblue.*` — per-service and variant settings
- `immutablue.run_first_boot_*` — whether the first-boot wizard and scripts run

`immutablue.profile.*` drives `/etc/profile.d/25-immutablue.sh` and
`immutablue.header.*` drives the shared bash header; both are described in
[`automation.md`](automation.md).

## GNOME settings (dconf)

Immutablue ships desktop defaults as a dconf keyfile compiled into the `local`
database at build time. Fedora's profile reads `user-db:user` **before**
`system-db:local`, so these are defaults, not policy: anything changed in the GUI
wins and keeps winning, and resetting a key falls back to the Immutablue default
rather than GNOME's.

```bash
gsettings set org.gnome.desktop.interface color-scheme default   # your choice wins
gsettings reset org.gnome.desktop.interface color-scheme         # back to the image default
```

To add your own system-wide defaults:

```bash
sudo tee /etc/dconf/db/local.d/50-mine <<'EOF2'
[org/gnome/desktop/interface]
clock-show-seconds=true
EOF2
sudo dconf update
```

Two traps worth knowing:

- **`dconf update` reads every file in `local.d/`, whatever it is named.** A
  `.disabled` or `.bak` suffix does not exclude it. To keep a keyfile inert, store
  it somewhere else entirely.
- **Arrays do not layer.** dconf resolves a key by taking the first database that
  defines it; it does not merge. So a system default for an array key — GNOME's
  `custom-keybindings` is the one that bites — is invisible to any user who has
  ever set that key themselves. Appending to the user's existing array is the only
  way to add one entry.

Nothing is placed in `/etc/dconf/db/local.d/locks/`, so no setting is enforced.

## Services

`systemctl` works normally, and changes under `/etc/systemd/` persist. But a unit
enabled by hand is enabled on **this machine only**. To make it true everywhere,
add it to the `services_enable_sys` / `services_enable_user` / `services_disable_*`
/ `services_mask_*` lists in `packages.yaml` — see [`building.md`](building.md).

## Configuration that belongs to a component, not to Immutablue

Several things Immutablue ships have their own configuration systems, with their
own cascades. Do not try to drive them through `settings.yaml`:

| Component | Config |
|-----------|--------|
| gowl compositor | `~/.config/gowl/` — YAML plus optional C; see [`gowl.md`](gowl.md) |
| the gowl bar | `~/.config/gowl/bar-plugins/`; see [`gowl-bar.md`](gowl-bar.md) |
| cmacs | `init.el`, `~/.config/cmacs/init.c`, `init.bacon`; see [`cmacs.md`](cmacs.md) |
| gst | `~/.config/gst/config.yaml`, `config.c`; see [`gst.md`](gst.md) |
| gsurf | `~/.config/gsurf/config.yaml`, `config.c`, or Elisp under cmacs; see [`gsurf.md`](gsurf.md) |
| voxtype dictation | `~/.config/voxtype/config.toml`, or `voxtype configure` |
| `ai` (ai-glib) | `/usr/share/ai-glib/config.yaml` → `/etc/ai-glib/config.yaml` → `~/.config/ai-glib/config.yaml`, or `ai --setup`; see below |
| podomation | `$PODOMATION_CONFIG` → `~/.config/podomation/config.yaml` → `/etc/podomation/config.yaml`, or a bare `.pod` file; see [`automation.md`](automation.md#podomation-event-driven-automation) |

gowl, the bar, gst, gsurf and podomation read their YAML through yaml-glib, which
follows the YAML 1.2 core schema on images built from yaml-glib `46baefc` or
later: a *quoted* `"null"`, `"~"` or `""` is that string (older builds turned it
into null), and `0x1ED` / `0o17` are integers while `010` is still 10 (gowl
under `emacs --gowl` uses cmacs's own yaml-glib, which can lag). Quote a value
that must stay a string. On `freebsd-be` these programs live under
`/usr/local`, but ai-glib and podomation still read `/etc/ai-glib/`,
`/usr/share/ai-glib/` and `/etc/podomation/` (the paths are compiled in).

### ai-glib keys worth knowing

The ai-glib cascade is the same three layers as Immutablue's, later wins, and the
image ships no `/usr/share/ai-glib/config.yaml` of its own. `ai` and `ai-tui`
keep **separate** saved defaults; `immutablue ai_defaults` shows what resolved.

| Key | Default | Note |
|-----|---------|------|
| `updates.check` | `false` | Leave it off. The self-updater cannot work on an image build — see [`packages.md`](packages.md#updating-ai-and-ai-tui-update-the-image-not-the-binary). `ai --setup` scope `4` writes only this key |
| `updates.source-dir`, `updates.upstream`, `updates.interval`, `updates.run-tests` | — | Only meaningful for a from-source install; ignore on the image |
| `apps.ai-tui.open-dashboard-on-load` | `false` | A bare `ai-tui` opens the project dashboard (`ai-tui --dashboard`, `Ctrl+\`); `ai-tui --no-dashboard` overrides it for one run |
| `apps.<app>.default_provider`, `default_model` | — | Per-app defaults for `ai`, `ai-tui`, `ai-gui` and `ai-call` (note the underscores here, against the hyphens of `open-dashboard-on-load`); an unknown provider name invalidates the file |
| `voice.stt_url`, `tts_url`, `livekit_url`, `identity_file` | `ws://localhost:8001/stt/stream`, `http://localhost:8089/synthesize/stream`, `ws://localhost:7880`, none | `ai-call` only. The image ships no speech server; point these at yours. Overridden by `AI_VOICE_STT_URL`, `AI_VOICE_TTS_URL`, `AI_VOICE_LIVEKIT_URL`, `AI_VOICE_IDENTITY_FILE` |
| `ai_call:` (a mapping) | see `ai-call --list-call-settings` | `ai-call`'s own policy: `credentials`, `jwt-url`, `focus-url`, `greeting`, `turn-deadline-ms`, `barge-in-ms`, `noise-suppression`, `voice-commands`, `transcript-dir`, `state-file`, `local-input`, `local-output`, and since 0.13 room mode (`room-mode`, `assistant-names`, `chime-in-threshold`, `relevance-provider`) and speaker naming (`speaker-model` or `speaker-url`, `voiceprint-dir`, `speaker-threshold`, `track-guests`), … — see [`automation.md`](automation.md#voice-sessions-ai-call). Kebab-case keys; an unknown name or an out-of-range number fails startup and leaves the previous values |

A malformed value makes ai-glib **skip the whole file**, not just that key, and
it says so only at debug level (`ai-call` is stricter about its own `ai_call:`
mapping: it refuses to start). After editing, confirm the change took —
`immutablue ai_defaults`, or `ai --dry-run "hi"` for the provider and model —
before assuming the key does nothing; `yq . ~/.config/ai-glib/config.yaml`
catches a file that is not YAML at all. Environment overrides: `AI_GLIB_NO_UPDATE_CHECK=1`
forces update checks off, `AI_LOOP_DISABLE=1` stops every `/loop` and `/goal`
(see [`automation.md`](automation.md#scheduled-ai-prompts-loop-and-goal)).

`ai decide` (and `/decide` in `ai-tui` and `ai-gui`) asks a typed decision
model, not the chat provider, and since ai-glib 0.8.0 picks its backend from the
environment when `-p` is not given: `TYPESAFE_API_KEY` set → TypeSafe Jev
(`TYPESAFE_BASE_URL`, `TYPESAFE_DEFAULT_MODEL`, default `jev-latest`);
otherwise `LAYA_BASE_URL` set → a Laya server (`LAYA_API_KEY`); otherwise the
local Ollama at `OLLAMA_HOST` with the decision model `tev1`, which must be
pulled. Older builds assumed Laya on port 8000. `-p typesafe|jev|ollama|laya`
overrides it. None of these servers or weights ships with the image. The same
models can be compared with `ai benchmark --kind decision -T typesafe:jev-latest
-T ollama:tev1 -q 'QUESTION' --expect true 'TEXT'`.

Environment that changes what `ai` (and the library in podomation and cmacs)
talks to:

| Variable | Effect |
|---|---|
| `LIBRESEARCH_URL`, `LIBRESEARCH_TOKEN` | the `web_search` tool uses this libresearch server first (ai-glib 0.10+), before `BRAVE_API_KEY`, `BING_API_KEY` and the keyless DuckDuckGo scraper. The image ships no libresearch server |
| `AI_ACP_COMMAND` | the agent command for `-p acp` (any Agent Client Protocol agent, ai-glib 0.12+), split shell-style without a shell; `--set command="…"` overrides it. The agent must be installed and logged in already; ai-glib never authenticates it |

`--set NAME=VALUE` sets a provider property for one run: `ai -p codex-cli --set
transport=app-server` drives `codex app-server` instead of `codex exec`, which
lets a running turn be steered — ai-glib built it from the protocol and has not
run it against a real codex, so treat it as experimental. Since 0.11 a CLI
provider's usage limit, rate limit or expired login comes back as that error
(with the reset time when the CLI said one), not a generic failure; and no
request carrying a key follows an HTTP redirect (`Redirect refused (HTTP 307)`
means: configure the final URL).

`process-timeout-ms` for the CLI-wrapper providers (Claude Code, Codex, …) now defaults
to 0 — no deadline — in `ai` and the library; `ai --set process-timeout-ms=600000`
bounds one run.

## Checking your work

```bash
immutablue check_local_etc_overrides   # what in /etc diverges from the image
immutablue doctor                      # whether the result is coherent
```

`check_local_etc_overrides` is the fastest way to answer "what has been changed on
this machine" — on an atomic system that set is small and knowable, which is much
of the point.
