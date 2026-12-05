# gowl: Staged Windows and Moving Programs (gowl-hop)

Two features for letting a program — usually one an agent drives — run without
getting in the person's way:

- **Staged windows**: a window that runs in the live session (its clipboard,
  fonts, portals, GPU) but is shown on **no** monitor. An agent screenshots it,
  clicks and types into it while the person keeps working, then marks it ready;
  the person presents it. Built into gowl, on by default.
- **`gowl-hop`**: runs a Wayland program behind a proxy that can move its
  windows — the same process, all its state — to **another compositor**, live:
  from a headless agent desktop onto the person's session and back, or off a
  compositor that is about to die.

They combine: cmacs's agent desktops start programs under `gowl-hop` on a
private headless gowl, and *present* moves them into the person's session as
staged, already-ready windows.

Related: [`gowl.md`](gowl.md) (`gowl-msg`, the wire protocol).

## Staged windows

Everything is a JSON-RPC method on gowl's socket (`gowl-msg -c METHOD k=v`):

| Method | Params | Does |
|---|---|---|
| `spawn` | `argv`/`command`, `stage: true`, `width`, `height` | start a program; its first window maps staged → `{pid, staged}` |
| `window.stage` | `id?`, `width?`, `height?` (64–4000) | take a mapped window off the screen, still running |
| `stage.list` | | staged windows, each with `stage={width, height, ready, note}` |
| `window.screenshot` | `id`, `path` (absolute) | a staged window renders its own stage, popups and GPU buffers included |
| `window.pointer` | `id`, `steps` | click/drag/scroll in window-local pixels; the real cursor never moves |
| `window.type_text`, `window.send_key` | `id`, `text` / `key` | keyboard focus is lent to it for the call, then handed back |
| `window.stage_resize` | `id`, `width`, `height` | |
| `window.stage_ready` | `id`, `note?` | "done": nothing moves; emits `window.stage_ready` |
| `window.present` | `id`, `monitor?` | onto that output's current tags, focused |

```bash
gowl-msg -c spawn command='gnome-text-editor' stage=true width=1280 height=800
gowl-msg -c stage.list
gowl-msg -c window.screenshot id=42 path=/tmp/look.png
gowl-msg -c window.pointer id=42 steps='[{"type":"click","x":120,"y":64},
  {"type":"down","x":200,"y":300},{"type":"move","x":400,"y":300},{"type":"up"},
  {"type":"scroll","x":300,"y":400,"dy":3}]'           # a K=V value that parses as JSON is JSON
gowl-msg -c window.type_text id=42 text='hello'
gowl-msg -c window.stage_ready id=42 note='Draft is ready for review'
gowl-msg -c window.present id=42
```

All steps of one `window.pointer` call are one gesture (a press, moves and a
release in one call is a drag). `click` takes `count` and `button`
(`left`/`right`/`middle`); `scroll` takes `dx`/`dy` in wheel notches.

Events: `window.staged`, `window.presented`, `window.stage_ready`
(`{id, note?}`), `window.stage_closed`. A staged window is `staged: true` and
`embedded: true` in the window object, so `windows.list` omits it unless asked
for embedded windows — use `stage.list`.

Behaviour worth knowing:

- Each staged window gets a headless output of its own, sized to it, at 30 Hz,
  outside the output layout: the cursor cannot reach it, desktop screenshots
  and bars do not include it, it never takes focus or tiles.
- A dialog of a staged window (file chooser, error box) is staged too.
- Fullscreen requests and client-initiated move/resize are refused while staged.
- X11 windows stage and capture; keys to them move X focus.
- Typing is refused while the menu/launcher or the lock screen holds the keyboard.
- At most 16 stages at once by default. `GOWL_STAGE=0` in the session's
  environment turns staging off.

From C (a module or config): `gowl_compositor_stage_pid()`,
`gowl_compositor_stage_pid_full(…, every)` (stage *every* window a pid maps
until one is presented), `gowl_compositor_stage_client()`,
`gowl_compositor_present_client()`, `gowl_compositor_stage_ready()`,
`gowl_compositor_stage_pointer()`, `gowl_compositor_screenshot_staged()`.
Full page: `/usr/share/emacs/*/doc_org/cmacs/deps/gowl/stage.org`.

## gowl-hop

```bash
gowl-hop run --display wayland-1 --name editor -- gnome-text-editor
gowl-hop list [--json]
gowl-hop status editor                       # JSON
gowl-hop migrate editor --to wayland-0       # -T MS: deadline (5000)
```

| `run` option | Meaning |
|---|---|
| `-d`, `--display A` | where it starts (default `$WAYLAND_DISPLAY`); a socket name under `$XDG_RUNTIME_DIR`, or an absolute path |
| `-n`, `--name ID` | instance name (default gowl-hop's pid) |
| `-c`, `--compat B` (repeatable) | offer only globals `B` has too — use it when the program will move to `B` later |
| `-o`, `--orphan-timeout S` | keep the program this long when its compositor dies, waiting for a `migrate` (30; `0` never, `-1` forever) |
| `-i`, `--inhibit-shortcuts` | while focused, the compositor's keys go to the program — for a whole nested session |
| `-x`, `--x11` / `-X`, `--no-x11` | X11 program: start its own `xwayland-satellite` now / no X display at all |
| `-D`, `--debug` | log to stderr (or `GOWL_HOP_DEBUG=1`) |

- **A migration is all or nothing.** The program is rebuilt on the target
  first; if the target dies, errors or misses the deadline, the program stays
  exactly where it was. `-32002 refused` means the target lacks a protocol the
  program bound (or is on a different GPU, for dmabuf programs); `-32000 failed`
  means it could not be reached or timed out.
- **A whole nested session** is one Wayland client, so it hops whole:
  `gowl-hop run -d A -n desk -i -- env XDG_RUNTIME_DIR=$HOME/.cache/desk WLR_BACKENDS=wayland gowl`,
  then `gowl-hop migrate desk --to wayland-0`.
- **X11 programs** get an X server of their own (`xwayland-satellite`, shipped
  in the image), started on demand when they first connect; the compositor's
  own Xwayland could never move.
- **GPU programs** move only to a compositor on the same render node; a
  headless/nested gowl meant to receive them must run
  `WLR_RENDERER=gles2` (not pixman).
- Popups are dismissed at a move, a drag in progress is cancelled, the window
  lands where the target puts new windows, and the compositor sees gowl-hop's
  pid as the window's owner.
- Programs never get screencopy, data-control, virtual input, layer-shell,
  session-lock or foreign-toplevel through gowl-hop.

Control socket: `$XDG_RUNTIME_DIR/gowl-hop/ID.sock` (0700 directory), gowl's
JSON-RPC dialect — `rpc.discover`, `rpc.ping`, `hop.status`,
`hop.migrate {to, timeout_ms?}`. `migrate` resolves a bare display name
against the **caller's** runtime dir, so reach an agent desktop with a private
runtime dir by its absolute socket path.

Full page: `/usr/share/emacs/*/doc_org/cmacs/deps/gowl/hop.org`.

## Under cmacs

cmacs's agent desktops (`cmacs-brigade-desktop-hop.el`) start each program with
`gowl-hop --compat <your session> --orphan-timeout 0` on the agent's headless
gowl; presenting moves it into your session as staged, ready windows with the
agent's note, and `M-x cmacs-brigade-desktop-hand-back` moves one back. When a
desktop stops, programs still on it stop with it; ones already moved live on.

## Troubleshooting

| Symptom | Check |
|---|---|
| `window.stage` fails / `stage.list` empty | `GOWL_STAGE=0` in the session env; the 16-stage limit |
| Staged window stops redrawing | it should not — check it is in `stage.list`; a minimized/hidden-tag window is not staged |
| `window.type_text` refused | the menu, a launcher or the lock screen holds the keyboard |
| `migrate` → `-32002 refused` | the target lacks a protocol: start with `--compat TARGET`; or a GPU program and the target is pixman/another GPU |
| `migrate` → `-32000 failed` | the target socket path is wrong (use an absolute path across runtime dirs) or it died; the program is unharmed |
| X11 program has no `DISPLAY` | `xwayland-satellite` missing (image older than its addition), or `--no-x11` |
| Program died with its compositor | `--orphan-timeout 0` (cmacs's choice), or the timeout passed before a `migrate` |
| Host keys go to the nested session | that is `--inhibit-shortcuts` while it is focused; focus another window. Super+Escape is never inhibited |
