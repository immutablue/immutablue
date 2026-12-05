# gowl: Macros and Per-Device Input Remapping

Two opt-in gowl modules that are often used together:

| Module | What it is | Enable |
|---|---|---|
| `macro` | small C files compiled at runtime with crispy, loaded into the compositor, run by name | `modules: macro: {enabled: true}` |
| `inputremap` | remap keys/buttons/wheel/sticks on **one physical device** (foot pedal, macro pad, one mouse, a game controller), and drive virtual gamepads | `modules: inputremap: {enabled: true}` |

Neither is in any default module list. With the module off, its YAML section
and its IPC words do nothing — check that first when "nothing happens". Under
cmacs both are loaded by Elisp on first use instead: see [Under cmacs](#under-cmacs).

For a key, button or chord on the *normal* keyboard that runs actions, remaps
conditionally or acts as a layer (AutoHotkey-style), use the `hotkey` module
instead — [`gowl-hotkey.md`](gowl-hotkey.md). For typed text that expands, use
`gabbrev` — [`gowl-gabbrev.md`](gowl-gabbrev.md). Both can run a macro.

Everything below is driven through `gowl-msg` (the IPC client, see
[`gowl.md`](gowl.md)); MCP (`macro_*`, `input_remap_*` tools) and D-Bus wrap the
same words. The installed references are `deps/gowl/macros.org` and
`deps/gowl/input-remap.org` under `/usr/share/emacs/*/doc_org/cmacs/`.

## Macros

### Write one

`~/.config/gowl/macros/term-make.c` — first hit on the search path wins, and
`NAME`, `NAME.c` and `NAME.so` all name the same macro:

```c
#include <gowl/gowl.h>

G_MODULE_EXPORT const gchar *
gowl_macro_info(void)
{
	return "Type ARG (default: make) into the terminal, keep focus where it is";
}

G_MODULE_EXPORT gboolean
gowl_macro_run(GowlMacroContext *ctx)
{
	GowlClient *term;
	const gchar *cmd;
	g_autofree gchar *line = NULL;

	cmd  = gowl_macro_get_arg(ctx, 0) != NULL ? gowl_macro_get_arg(ctx, 0) : "make";
	term = gowl_macro_find_client(ctx, "app-id:gst");
	if (term == NULL) {
		gowl_macro_notify(ctx, "term-make", "no terminal open");
		return FALSE;                      /* a failure, not a fault */
	}
	line = g_strdup_printf("%s\n", cmd);
	gowl_macro_text(ctx, term, line);      /* that window only; focus stays put */
	return TRUE;
}
```

```bash
gowl-msg macro-compile term-make            # compile only; the gcc error on one line
gowl-msg macro-run term-make "make -j8"     # args are shell-parsed
gowl-msg macro-list                         # everything runnable by name (JSON)
gowl-msg macro-info term-make               # path, compiled path, threaded, budget
```

There is no rebuild or restart: an edited file recompiles on its next run
(cache in `$XDG_CACHE_HOME/gowl/macros`, keyed by source hash). Extra
compiler flags go in the source: `#define CRISPY_PARAMS "$(pkg-config --cflags --libs foo)"`.

| Search path, first to last | |
|---|---|
| `macro-dir` setting (`:`-separated), then `$GOWL_MACRO_DIR` | your overrides |
| `~/.config/gowl/macros`, `$XDG_DATA_HOME/gowl/macros` | yours — **the place to write** |
| `/etc/gowl/macros`, `/usr/local/share/gowl/macros` | site / local |
| `/usr/share/gowl/macros` | the 25 shipped examples — read these before writing |

A name containing `/` is a path, used as is. `gowl-msg macro-dirs` prints the
path in force.

### The API

| Optional exports and defines | Meaning |
|---|---|
| `gowl_macro_info()` | one line for `macro-list` and the menu |
| `const guint gowl_macro_abi = GOWL_MACRO_ABI;` | a mismatched build is refused, not run |
| `#define GOWL_MACRO_THREADED 1` | run on a worker thread (may sleep, may be slow) |
| `#define GOWL_MACRO_TIMEOUT_MS N` | its time budget; `0` disables the watchdog |

The `#define`s are read from the source text, so write them literally.

**Steps** — queued, played in order after `gowl_macro_run` returns:
`gowl_macro_key(ctx, target, "Super+9")` (modifiers plus ONE key, or `KEY_F13`),
`gowl_macro_key_code`, `gowl_macro_text(ctx, target, "make\n")`,
`gowl_macro_button(ctx, BTN_MIDDLE)`, `gowl_macro_wait(ctx, ms)`,
`gowl_macro_command(ctx, "scratchpad-toggle")`,
`gowl_macro_button_state(ctx, BTN_LEFT, TRUE)` (half a click: press, or `FALSE` for release),
`gowl_macro_pointer(ctx, x, y)` (move to a layout position), `gowl_macro_scroll(ctx, horizontal, delta, notch120ths)`,
`gowl_macro_action(ctx, GOWL_ACTION_SET_LAYOUT, "tile")`, `gowl_macro_focus(ctx, client)`.
A key/text `target` of `NULL` is the focused window **through the
compositor's keybinds**; a `GowlClient` is that window only, with focus left
where it is.

**Helpers** — act now and return: `gowl_macro_find_client(ctx, "app-id:GLOB" | "title:GLOB" | bare-app-id-glob)`,
`gowl_macro_list_clients`, `gowl_macro_sort_clients`, `gowl_macro_move_client`,
`gowl_macro_run_command(ctx, line)` (reply string, free it),
`gowl_macro_call_on_compositor` (required for raw API calls from a threaded macro).

**Context** — `gowl_macro_get_arg/argc/argv`, `gowl_macro_get_trigger`
(`API`, `IPC`, `DBUS`, `EVENT`, `TIMER`, `REMAP`, `VOICE`, `HOTKEY`), `gowl_macro_get_trigger_detail`
(the IPC line, event, remap input, what was said, the hotkey id; `gabbrev:TYPED` for a text expansion),
`gowl_macro_set_result` (the `macro-run` reply), `gowl_macro_log`,
`gowl_macro_notify` (a toast), `gowl_macro_set_timeout`, `gowl_macro_is_cancelled`.

Two modes, and picking the wrong one freezes the desktop:

| Mode | Runs on | Rules |
|---|---|---|
| timeline (default) | the compositor thread | return quickly; `gowl_macro_sleep()` is refused; use `gowl_macro_wait` steps for pauses; the whole gowl API is callable directly |
| threaded | its own worker | may sleep and take as long as it likes; steps and helpers are marshalled; anything else touching compositor state goes through `gowl_macro_call_on_compositor` |

Network, disk, subprocesses you wait for → threaded.

### Run it from things

```yaml
# ~/.config/gowl/config.yaml
modules:
  macro:
    enabled: true
    triggers:                                   # EVENT [filter]: MACRO ARGS, or every MS
      - "client-added: tidy-on-map"
      - "client-added [app-id=firefox* and monitor=HDMI-A-1]: gather-app firefox*"
      - "focus-changed [app-id=mpv or title~'(?i)youtube']: presentation on"
      - "every 600000 [time>=22:00 and not (weekday=sat or weekday=sun)]: night"
    on-fault: "bar-notify Macro failed|%n: %s"

keybinds:
  "Super+F1": { action: ipc_command, arg: "macro-run term-make 'make -j8'", desc: "make in terminal" }
```

- **Keybind / menu row:** the `ipc_command` action (`ipc-command` also works) with `macro-run NAME ARGS`. The Super+space menu has a *Macros* submenu listing every runnable macro.
- **Event triggers** run from an idle callback *after* the signal, never inside it. Events are compositor signal names: `client-added`, `client-removed`, `focus-changed`, `workspace-switched`, `layout-changed`, `monitor-added`, `lock-changed`, … — an unknown one is reported and skipped.
- **Filters** (the `[...]`) are judged during the emission: `and`/`or`/`not`/parentheses; `field=glob`, `field!=glob`, `field~regex`, `<` `<=` `>` `>=`. Fields: `event`, `app-id`, `title`, `floating`, `fullscreen`, `urgent`, `xwayland`, `focused-app-id`, `focused-title`, `monitor`, `layout`, `tags`, `tag`, `clients`, `arg`, `time`, `hour`, `weekday`. A bad filter refuses that one trigger only.
- **Test a filter before trusting it:** `gowl-msg macro-filter-test --event=focus-changed 'app-id=firefox* and clients>2'`, and `gowl-msg macro-triggers` shows every trigger as parsed with fired/skipped counts.
- **No file at all:** `gowl-msg macro-define web action focus-client app-id:librewolf` (also `command …` and `custom …`).
- **A hotkey** (`hotkey` module): `{key: "#F1", do: {macro: term-make, args: ["make -j8"], wait: true}}` — trigger `HOTKEY`, detail the hotkey id ([`gowl-hotkey.md`](gowl-hotkey.md)).
- **A text expansion** (`gabbrev` module): a `type: macro` variable runs the macro and types what it passed to `gowl_macro_set_result()`; a timeline or threaded macro is waited for. `wait: false` just starts it ([`gowl-gabbrev.md`](gowl-gabbrev.md)). The other way round, `gowl_macro_command(ctx, "gabbrev-insert TEXT")` types through gabbrev.
- **The first run compiles** (gcc, a few hundred ms to over a second), so a timer's first tick or an event's first run is that late; `gowl-msg macro-compile NAME` warms the cache ahead of time.
- **From C** (`config.c` or a module): `gowl_macro_register_func("tidy", fn, data, NULL)` makes a C function runnable by name; `gowl_macro_run_by_name(compositor, name, argv)` runs one (a timeline/threaded macro replies `OK started NAME id=N`), and `gowl_macro_add_finished_listener(fn, data, destroy)` is told on the compositor thread when any run ends — id, name, result, and an error if it was stopped, crashed or timed out.
- **D-Bus:** `dbus: true` owns `org.gowl.Macro1` (`Run`, `Stop`, `List`, `Status`; `Started`/`Finished`/`Faulted` signals).

### When a macro misbehaves

Every call into macro code is under a fault guard: SIGSEGV, SIGBUS, SIGFPE,
SIGILL, SIGABRT and the watchdog (default budget `timeout-ms: 2000`) unwind
the macro instead of the desktop. A faulted macro is then **held back** —
refused until cleared — and the hold survives a restart
(`$XDG_STATE_HOME/gowl/macros.journal`).

```bash
gowl-msg macro-status              # running, held back and why, fault count
gowl-msg macro-stop                # all (or NAME / ID); Super+Escape does the same standalone
gowl-msg macro-clear term-make     # after fixing it
gowl-msg macro-reload              # forget compiled macros, re-read triggers
```

An unwound macro leaks what it allocated and keeps any lock it held — fix the
bug, do not rely on the guard. Settings worth knowing: `macro-dir`,
`timeout-ms`, `max-running` (4), `reentrant`, `stop-key`, `log`
(`none|fault|run|all`), `log-file`, `journal`, `dbus`, `on-fault`,
`on-fault-custom`.

Do not use macros to automate a game or to type secrets.

### Record one, or say one

Two keys write and run macros without hand-writing C. Both need `macro` enabled
(the shipped binds are inert until it is).

| Key | IPC word | Does |
|---|---|---|
| Super+Alt+r | `macro-record` | start recording what you do; again to stop and write `last-recording.c` |
| Super+Alt+Shift+r | `macro-run last-recording` | replay it (`macro-run last-recording 2` is double speed) |
| Super+Alt+m | `macro-voice` | listen, transcribe, run the macro you named; again to finish |

```bash
gowl-msg macro-record start tidy-mail   # also writes tidy-mail.c on stop
gowl-msg macro-record cancel            # stop, write nothing
gowl-msg macro-record status            # JSON: recording, name, dir, max-seconds
gowl-msg macro-voice-match --dry-run "pip corner twenty five"   # what would run, runs nothing
```

- The output is an ordinary macro file in `record-dir` (default `~/.config/gowl/macros`): edit it like any other. Keys, clicks, drags and scrolls become `gowl_macro_key_code`, `_button`, `_button_state`, `_pointer`, `_scroll` and `gowl_macro_wait` steps, so a recording is only as portable as the screen layout it was made on.
- It is a *private* recording through the input recorder: a frame is drawn round the screen, nothing is recorded while locked or while a password manager, pinentry or polkit window has focus, and it stops at `record-max-seconds` (300) or on **Super+Shift+Escape**. A pause longer than `record-max-gap-ms` (3000) is shortened to it.
- The Super+Alt+r key needs no consent, but a *program* asking (MCP `macro_record`, cmacs `gowl_macro_record`) passes `--require-consent` and is refused unless `input-recording: true`.
- Voice runs `voice-command` (default `gowl-stt`, a bash script that records with `pw-record` or `arecord` and transcribes with whisper.cpp's `whisper-cli`; it needs a `ggml-base.en.bin` model — `$GOWL_STT_MODEL` or a copy under `~/.local/share`). Matching order: a `voice-phrases` entry (`"tidy up: sort-windows"`), then a macro name said as words ("pip corner 25" runs `pip-corner 25`), then every word of a name anywhere. A match runs with trigger `VOICE`.

```yaml
modules:
  macro:
    enabled: true
    record-dir: "~/.config/gowl/macros"
    voice-command: "gowl-stt -l en"
    voice-max-seconds: 8
    voice-phrases:
      - "tidy up: sort-windows"
```

Under cmacs, Super+Alt+m records with cmacs's own audio and embedded whisper
instead of `gowl-stt` (see [Under cmacs](#under-cmacs)).

## Per-device input remapping

### The workflow

```bash
gowl-msg inputremap-devices              # every keyboard and pointer: id, vendor-product, sysname, claimed
gowl-msg inputremap-identify 10          # then press the button on the device…
gowl-msg inputremap-identify-result      # …device identity + the KEY_*/BTN_* it sent
```

Identify only observes; the press still goes where it was going. Then write the
rule into `~/.config/gowl/config.yaml` and reload (`gowl-msg reload`):

```yaml
modules:
  inputremap:
    enabled: true
    log: claim                     # none | claim | match | all
    log-file: ~/.local/state/gowl/inputremap.log

input-remap:
  - name: pedals
    match: { id: "1a86:e026", type: keyboard }   # vendor:product in hex, as lsusb prints it
    unmatched: drop                # what to do with inputs the map does not name (default pass)
    map:
      KEY_A: { button: middle }
      KEY_B: { action: focus-client, arg: "title:World of Warcraft*" }
      KEY_C: { key: "Super+9" }
      KEY_D: { command: "scratchpad-toggle" }
      KEY_E: { macro: focus-or-launch, args: "'app-id:librewolf' librewolf" }
```

`/usr/share/gowl/example-input-remap.yaml` and `example-input-remap.c` are
complete, commented versions.

| `match:` key | Matches |
|---|---|
| `id: "VVVV:PPPP"`, or `vendor:` / `product:` (hex) | libinput ids — prefer these |
| `name: GLOB` | libinput device name (`*`, `?`) — the only option for virtual devices |
| `sysname: "event*"` | kernel sysname |
| `type: keyboard \| pointer \| gamepad \| joystick \| any` | narrows; not a criterion on its own |

At least one of the first four is required — a rule that matched everything
would claim the keyboard being typed on, so the loader refuses it. Composite
pedals expose a keyboard and a pointer with the same ids; use `type:`.

| Input | Target (one per input) |
|---|---|
| `KEY_*`, `BTN_*` (any kernel name, case-insensitive), raw codes `30` / `0x110` | `pass`, `drop` |
| `left`, `middle`, `right`, `side`, `extra`, `forward`, `back`, `task` | `{key: "Super+9"}` (keysym, resolved against the live layout) or `{key: KEY_F13}` (keycode) |
| `WHEEL_UP`/`DOWN`/`LEFT`/`RIGHT` (whole notches) | `{button: middle}` at the cursor |
| | `{action: NAME, arg: "..."}` — any keybind action |
| | `{command: "LINE"}` — one module IPC line |
| | `{macro: NAME, args: "..."}` — needs the macro module |

**One press → one output, enforced.** A list of targets, two target kinds in
one entry, `a+b` keys, multi-line commands, or `sequence`/`delay`/`repeat`/
`tap`/`hold`/… keys are refused (`NOT_ONE_TO_ONE`) and that rule is skipped;
the others load. The release mirrors the press and remapped keys never
auto-repeat in the compositor. This is what keeps a pedal a hardware remap
under "one keypress, one action" game rules. The `macro` target (and a C or
Elisp callback) is the deliberate exception — it runs code, so keep it out of
the game itself. Touchpad scrolling is never remapped; pointer motion only onto a
virtual stick (below). The continuous controller targets below are the other
declared exception, listed by `inputremap-list` in its `continuous` field.

Priority: runtime rules (`inputremap-add`) shadow config rules of the same
name; for one input the newest matching rule that names it decides, otherwise
the highest-priority matching rule's `unmatched:` does. Super+Escape on a
claimed keyboard always gets through as an escape hatch.

### Game controllers and virtual gamepads

Linux only (evdev, uinput, inotify). Controllers are not libinput devices: gowl
scans `/sys/class/input` (opening nothing) only while the `inputremap` module
is active, and **opens a controller only when a rule claims it** — or read-only
during `inputremap-identify`. Without `grab: true` the game still sees the pad.

```yaml
input-remap:
  - name: stick-wasd                      # a keyboard-only game, played on a pad
    match: { id: "045e:028e", type: gamepad }
    grab: true                            # EVIOCGRAB: hide the pad from the game
    analog: { press: 0.5, release: 0.3 }  # hysteresis for stick directions
    map:
      left-stick-up:    { key: KEY_W }
      left-stick-left:  { key: KEY_A }
      left-stick-down:  { key: KEY_S }
      left-stick-right: { key: KEY_D }
      pad-a:            { key: KEY_SPACE }
      right-trigger:    { button: left }  # a bare axis = its + direction
  - name: keypad-pad                      # a gamepad-only game, played from a keypad
    match: { id: "1234:5678", type: keyboard }
    unmatched: drop
    virtual-pad: { name: keypad }         # creates "gowl virtual pad: keypad" via /dev/uinput
    map:
      KEY_KP8: { stick: left, y: -1 }
      KEY_KP6: { stick: left, x: 1 }
      KEY_KP0: { pad-button: BTN_SOUTH }
      KEY_KPENTER: { trigger: right }
```

| Input | Meaning |
|---|---|
| `BTN_SOUTH`, `pad-a`/`-b`/`-x`/`-y`, `left-bumper`, `pad-start`, `left-stick-press`… | buttons (positional: `BTN_SOUTH` is the bottom face button) |
| `ABS_X+`, `left-stick-up`, `dpad-left`, `right-trigger` | a direction or trigger as a digital press (one press per crossing) |
| `ABS_RX`, `right-stick-x`, `left-stick-y` | a whole axis — only for `{pointer: x\|y}` or `{scroll: vertical\|horizontal}` |
| `REL_X`/`REL_Y`, `mouse-x`/`mouse-y` | mouse motion — only for `{stick: right}` (the virtual stick follows the mouse) |

| Target | Does |
|---|---|
| `{pointer: x}`, `{scroll: vertical}` | move the pointer / scroll while the stick is deflected (continuous) |
| `{stick: left, x: -1}` | hold the virtual pad's stick that way while the input is held (W+D is normalised onto the unit circle) |
| `{trigger: right, value: 1.0}`, `{pad-button: BTN_SOUTH}` | pull / hold on the virtual pad |

`analog:` keys (validated at load): `deadzone`, `press`, `release` (must be
below `press`), `invert`, `centred` (a stick reported on a 0-based axis such as
`ABS_Z`), `pointer-speed`, `pointer-curve`, `pointer-accel`, `scroll-rate`,
`mouse-gain`, `mouse-idle-ms`, `slant` (−60..60°, for a thumb that pushes up
and down both toward +X), `gate` (0..1, keep a near-cardinal push one key). A
device's `grab:` and `analog:` come from the highest-priority rule matching it.

A rule declares at most one `virtual-pad:` (`name`, optional `id`, `buttons`,
`axes`); its stick/trigger/pad-button targets are refused without one. The pad
is created on the first press that drives it and destroyed when no rule names
it. It needs write access to `/dev/uinput` (`getfacl /dev/uinput`); without
it, `inputremap-status` shows `pad-error="…"` and the socket gets
`EVENT inputremap pad-error NAME`. Reading a controller needs the udev
`uaccess` ACL or a seat session. `gowl-msg inputremap-pads` lists virtual pads;
`inputremap-devices` adds `axes`, `buttons`, `open`, `grabbed` for
controllers. No rumble; the pad reports `BUS_VIRTUAL` (set a real `id:` if a
game only accepts known controllers). Nothing new is pressed on a virtual pad
while the session is locked.

### At runtime

```bash
gowl-msg 'inputremap-add {name: pad, match: {name: "*Macro Pad*"}, map: {KEY_F13: {action: tag-view, arg: "256"}}}'
gowl-msg inputremap-list           # rules, source (config/runtime), devices each claims
gowl-msg inputremap-status
gowl-msg inputremap-remove pad     # removing a config rule lasts until the next reload
gowl-msg inputremap-log match      # log every remap while debugging
gowl-msg inputremap-disable        # release every device without unloading
```

`inputremap-add` takes flow YAML or JSON; the same validator applies.

### In C config

```c
#include <gowl/gowl.h>
#include <linux/input-event-codes.h>

extern GowlConfig *gowl_config;

G_MODULE_EXPORT gboolean
gowl_config_init(void)
{
	GowlInputRemapRule *rule;

	rule = gowl_input_remap_rule_new("pedals");
	gowl_input_remap_rule_set_match_ids(rule, 0x1a86, 0xe026);
	gowl_input_remap_rule_set_match_type(rule, GOWL_INPUT_REMAP_DEVICE_KEYBOARD);
	gowl_input_remap_rule_map_button(rule, KEY_A, BTN_MIDDLE, NULL);
	gowl_input_remap_rule_map_action(rule, KEY_B, GOWL_ACTION_FOCUS_CLIENT,
	                                 "title:World of Warcraft*", NULL);
	gowl_config_add_input_remap_rule(gowl_config, rule);
	gowl_input_remap_rule_unref(rule);
	return TRUE;
}
```

Also `gowl_input_remap_rule_map_key/command/macro/drop/pass`, and
`gowl_input_remap_rule_map_callback(rule, KEY_C, fn, data, destroy)` — a C
function called on press *and* release (`event->pressed`). A config that maps
a callback stays loaded for the session. The module must still be enabled in
YAML. `gowl --recompile` after editing.

## Under cmacs

cmacs loads neither module from YAML; its Elisp surface loads them on first
use and reinstalls rules and definitions at every compositor start.

```elisp
;; Input remap -- M-x cmacs-gowl-input-remap-identify puts a :match plist on the kill ring
(with-eval-after-load 'cmacs-gowl
  (cmacs-gowl-input-remap-define "pedals"
    :match '(:id "1a86:e026" :type keyboard)
    :unmatched 'drop
    :map '((KEY_A . (button middle))
           (KEY_B . (action focus-client "title:World of Warcraft*"))
           (KEY_C . (macro "focus-or-launch" "app-id:librewolf librewolf"))
           (KEY_D . my/pedal-function))))       ; Elisp, on the press, main thread

;; Macros -- C files by name, and Elisp functions as macros every trigger can name
(cmacs-gowl-macro-bind "Super+F1" "term-make" "make -j8")
(cmacs-gowl-macro-define "snapshot" (lambda (&rest _) (message "%S" (gowl-list-clients))))
(setq cmacs-gowl-macro-triggers                 ; the same strings gowl's YAML takes
      '("client-added: tidy-on-map"
        ("focus-changed" "app-id=mpv" "presentation" "on")))   ; or (EVENT FILTER MACRO ARG...)
```

| | Elisp |
|---|---|
| remap | `cmacs-gowl-input-remap-{define,remove,clear,list,devices,identify,status,enable,disable}`, `cmacs-gowl-input-remap-rules` (defcustom) |
| macros | `cmacs-gowl-macro-{run,bind,define,undefine,stop,clear,compile,reload,new,visit,list-macros,filter-test,record,record-status,replay,voice,voice-text}`, `cmacs-gowl-macro-definitions`, `cmacs-gowl-macro-triggers`, `cmacs-gowl-macro-fault-functions` |

- Recording and voice under cmacs: `(cmacs-gowl-macro-record)` / `(cmacs-gowl-macro-replay 2)` / `(cmacs-gowl-macro-voice-text "pip corner 25")` (matching with no microphone). Voice defaults to cmacs's embedded whisper (`cmacs-gowl-macro-voice-backend` = `whisper`; `M-x cmacs-whisper-download-model` the first time); set it to `command` to use the module's `gowl-stt`. Also `cmacs-gowl-macro-voice-phrases` and `-voice-max-seconds`.
- The stop key under cmacs is **Super+Alt+Escape** (`cmacs-gowl-macro-stop-key`) — Super+Escape is cmacs's menu.
- A crispy macro must never call Lisp: define the Elisp half with `cmacs-gowl-macro-define` and have the C half run it by name.
- `M-x cmacs-gowl-macro-new` writes a skeleton into your macro directory.

The full Elisp reference is the *Per-device input remapping* and *Macros*
sections of `gowl.org` in the cmacs manual.

## Troubleshooting

| Symptom | Check |
|---|---|
| `macro-run`/`inputremap-*` reply `ERROR unknown command` | the module is not loaded: `enabled: true` and reload; under cmacs, call any `cmacs-gowl-macro-`/`-input-remap-` function |
| `ERROR NAME is held back (...)` | it faulted earlier; fix it, then `gowl-msg macro-clear NAME` |
| A macro does nothing, no error | `gowl-msg macro-compile NAME` for the compile error; `macro-log all` and read the module log |
| The desktop stutters while a macro runs | it is a timeline macro doing slow work — make it threaded |
| A trigger never fires | `gowl-msg macro-triggers` (refused lines, skipped counts) and `macro-filter-test` |
| A pedal is not claimed | `gowl-msg inputremap-devices` — compare its `vendor-product`/`name` with the rule's `match:`; the log at `log: claim` says when a device is claimed |
| The rule is silently missing | it was refused at load (`NOT_ONE_TO_ONE`, no match criterion): the gowl log names it; `gowl --check-config` counts problems |
| A `{macro:}` pedal is logged and dropped | the macro module is not loaded |
| Remap or macro input does nothing while locked | by design: actions, commands, callbacks and macro steps do not run on a locked session |
| Super+Alt+r / Super+Alt+m do nothing | the `macro` module is not enabled (the binds are inert until it is) |
| `macro-record` is refused when asked over MCP | a program recording input needs `input-recording: true`; the key itself needs no consent |
| A gamepad rule matches nothing | not Linux, or the build had no evdev/uinput headers (`EVDEV_PADS=0`); `gowl-msg inputremap-devices` lists controllers with `type` `gamepad`/`joystick` |
| The game still reacts to the remapped pad | add `grab: true` to the rule that decides that device |
| A virtual pad never appears | `inputremap-status` `pad-error` — usually no write access to `/dev/uinput` |
| A cheap pad's right stick reads as a trigger | `analog: {centred: [ABS_Z]}` |
| Voice hears nothing or errors | `gowl-msg macro-voice status` (last-error); `gowl-stt` needs `pw-record` or `arecord` plus `whisper-cli` and a `ggml-base.en.bin` model |
