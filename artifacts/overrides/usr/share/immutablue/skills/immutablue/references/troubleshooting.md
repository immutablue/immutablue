# Troubleshooting: Start Here

A symptom-first index across the whole system. Find the row, run the first
check, then read the guide it points at — each component guide has its own
Troubleshooting section with the detail.

## Method

Five habits that settle most problems before a theory is needed:

1. **Establish what this machine is.** `immutablue sysinfo` and
   `echo "$XDG_CURRENT_DESKTOP"`. Advice for GNOME is wrong for gowl, and
   advice for one variant is wrong for another.
2. **Ask the system.** `immutablue doctor_json` returns structured health for
   ostree, disk, network, services, flatpak, brew, distrobox and crash capture.
3. **Read the log that already exists.** `journalctl -b -p warning`,
   `journalctl --user -b --grep <program>`, and each program's own log (gowl's
   `log-file`, cmacs's `*Messages*` and `*Warnings*` via `emacsctl logs`).
4. **Bisect the configuration.** Every in-house program starts without its
   config: `--no-yaml-config` and `--no-c-config` for gowl, gowlbar, gst and
   gsurf; `--no-modules` for gsurf. If the problem goes away, it is the config.
5. **Check which file actually won.** Every program searches several
   locations and uses the first hit; C config runs after YAML and overrides it.
   A change to the "wrong" file is the most common reason a change does nothing.

Immutablue's own documentation is installed too, as markdown under
`/usr/immutablue/docs/content/` — the same pages as the website, matching this
image. `rg -l <term> /usr/immutablue/docs/content` finds the relevant one.

For how an installed cmacs component behaves, the manual under
`/usr/share/emacs/*/doc_org/cmacs/` matches the installed build — read it
before answering from memory. See [`cmacs.md`](cmacs.md).

## System

| Symptom | First check | Guide |
|---|---|---|
| Update failed, or stopped half-way | `immutablue deployments`; `journalctl -b -u rpm-ostreed` | [`updates.md`](updates.md) |
| Broken after an update | roll back the image **and** restore the `/var` snapshot | [`updates.md`](updates.md) |
| An update is blocked by a layered package | `rpm-ostree status` — remove the layer | [`packages.md`](packages.md) |
| "dnf: command not found" / cannot install | use the decision tree, not `dnf` | [`packages.md`](packages.md) |
| A setting is ignored | `immutablue-settings <key>` prints the value that won | [`configuration.md`](configuration.md) |
| A service is not running | `systemctl status <unit>`, `immutablue doctor` | [`configuration.md`](configuration.md) |
| A scheduled or update hook did not run | `journalctl --user -u immutablue-<mode>.service`; hooks run as `bash - < script`, `.ignore` skips | [`automation.md`](automation.md) |
| First-boot wizard did not run, or should run again | markers in `/etc/immutablue/setup/`; `immutablue initial_setup` | [`automation.md`](automation.md) |
| A program crashed | `immutablue crashes`, `immutablue analyze_crash` | [`crash-analysis.md`](crash-analysis.md) |
| The whole machine froze or rebooted itself | there is no coredump; `immutablue crash_capture_status`, `logs_since_last_boot` | [`crash-capture.md`](crash-capture.md) |
| VMs will not start | `immutablue status_libvirt`; SELinux relabel recipe | [`hardware.md`](hardware.md) |
| Video stutters, battery drains in the browser | `vainfo` | [`hardware.md`](hardware.md) |
| Black screen or no NVIDIA driver on a cyan (Fedora 44+) image | `immutablue nvidia_status`; `journalctl -b -u immutablue-nvidia.service` | [`hardware.md`](hardware.md) |
| An always-on machine suspended anyway | the sleep targets are not masked | [`hardware.md`](hardware.md) |
| Image build fails | `make pre_test` first; then the failing build script's output | [`building.md`](building.md) |
| trueblue: the ZFS ARC is not capped at half of RAM | images before 0d27d9f never ran `zfs-arc-max.service` (wrong path, broken script); `cat /sys/module/zfs/parameters/zfs_arc_max` | update the image; meanwhile `echo <bytes> \| sudo tee` that file — [`updates.md`](updates.md) |
| `/etc/os-release` says `Silverblue` on a kuberblue/nucleus/trueblue machine | images before d280d3a shipped one generic file per release | `image-info.json` has the real tag; update the image |
| Arch `ZFS=1`/`TRUEBLUE=1` build stops in `32-kernel-zfs.sh` after "building zfs-dkms" | ArchZFS has not rebuilt for the kernel Arch just shipped, and OpenZFS does not support it yet | wait for ArchZFS, or build `TRUEBLUE=1` (linux-lts) — [`building.md`](building.md) |
| Arch kuberblue build: "names no kubernetes<major>.<minor> package" | `rpm_kuberblue.<CURRENT>` in `packages.yaml` lacks the `kubernetes1.NN` entry for the current Fedora release | add it with the Fedora list — [`building.md`](building.md) |
| `immutablue rebase` offers tags of another OS, or `-deps` tags | the image predates `immutablue-rebase-tags` and lists the whole registry | pick a bootable tag of `cat /usr/immutablue/backend`'s family — [`updates.md`](updates.md) |
| `immutablue rebase <tag>`: "is a <backend> image; this machine runs <backend>" | the tag belongs to another backend | pick one of this backend's; `--force` only if the user insists — [`updates.md`](updates.md) |
| freebsd-be: every `podman` command fails with `cannot open '<pool>/ROOT/<BE>/<layer>': dataset does not exist` after an update | podman storage is inside the boot environment; `zfs list <pool>/containers` | [`updates.md`](updates.md), *Podman storage across updates* |
| freebsd-be: `immutablue-backend upgrade` finishes but nothing changed | the image predates 72326fd and re-delivered its stale local copy (or the log says "pull failed; using the local copy" — offline) | [`updates.md`](updates.md) |
| freebsd-be: `podman run` fails with "The pf kernel module must be loaded to support ipMasq networks" | image predates 26218c4 — update; or `/etc/pf.conf` lacks the marker line and needs podman's nat rules | [`updates.md`](updates.md) |
| Building freebsd-be from Linux: make stops with "less than N GB free in the builder VM" | `builder-vm.sh ssh 'sudo podman rmi …'`, or lower `FREEBSD_VM_MIN_FREE_GB` | [`building.md`](building.md) |
| `make FREEBSD=1 push`: "the builder VM is not logged in to quay.io" | `builder-vm.sh --libvirt ssh`, then `sudo podman login quay.io` | [`building.md`](building.md) |

## Desktop and applications

| Symptom | First check | Guide |
|---|---|---|
| gowl / cmacs session returns straight to the login screen | `journalctl --user -b --grep gowl`; stale `WAYLAND_DISPLAY` in `systemctl --user show-environment` | [`gowl.md`](gowl.md) |
| A gowl keybind, rule or effect change does nothing | `gowl --check-config`; `~/.config/gowl/gowl.log`; `config.c` overrides YAML | [`gowl.md`](gowl.md) |
| Super+space menu / Super+q hints do nothing in standalone gowl | the `menu` / `hints` module is not enabled | [`gowl.md`](gowl.md) |
| A gowl macro is refused, held back, or freezes the desktop | `gowl-msg macro-status`; `macro-compile NAME` | [`gowl-macros.md`](gowl-macros.md) |
| A foot pedal / macro pad remap does nothing | `gowl-msg inputremap-devices` — is it claimed? is the module loaded? | [`gowl-macros.md`](gowl-macros.md) |
| Locked out after the lock screen crashed | from a TTY or SSH: `gowl-msg unlock` | [`gowl.md`](gowl.md) |
| A compositor module does not load, or loads and does nothing | "enabled but .so not found" in the log; `activate()` must return `TRUE` | [`gowl.md`](gowl.md) |
| An Electron app forgets its login under gowl | `echo $XDG_CURRENT_DESKTOP` must end in `:GNOME` | [`gowl.md`](gowl.md) |
| A bar widget is missing | `gowl-msg bar-widgets`, `gowl-msg bar-plugins` — unknown widget names are skipped silently | [`gowl-bar.md`](gowl-bar.md) |
| A bar plugin disappeared after a crash | `gowl-msg bar-quarantined`, then the plugin journal | [`gowl-bar.md`](gowl-bar.md) |
| No password dialog for a privileged action under gowl | `systemctl --user status immutablue-polkit-agent.service` | [`desktop.md`](desktop.md) |
| Dictation does not type | `immutablue dictation_status` — the typing backend differs by session | [`desktop.md`](desktop.md) |
| `immutablue enable_dictation`: recipe not found | the image predates the `09-dictation` import; `just -f /usr/libexec/immutablue/just/09-dictation.justfile …` | [`desktop.md`](desktop.md) |
| cmacs will not start, or `init.c` has no effect | `emacs --debug-init`; the `*Warnings*` buffer | [`cmacs.md`](cmacs.md) |
| A cmacs feature is missing | `emacsctl describe instance` lists what this build has | [`cmacs.md`](cmacs.md) |
| Terminal font, colours, keys or images wrong | run `gst` from another terminal and read its stderr | [`gst.md`](gst.md) |
| Browser keys go to the page, or a module does nothing | under cmacs: Escape returns focus to Emacs; `(cmacs-gsurf-modules-list)` | [`gsurf.md`](gsurf.md) |
| `ai --update` or ai-tui `/update` says "unavailable" | expected: an image build has no checkout and `/usr` is read-only | [`packages.md`](packages.md) |
| A podomation config or `.pod` does nothing | `podomation validate FILE`, then `podomation simulate FILE` | [`automation.md`](automation.md) |
| A scheduled `/loop` or `/goal` never fires | `ai loop list` (is its session running?); `AI_LOOP_DISABLE` | [`automation.md`](automation.md) |
| gowl keybinds and rules vanished after a reload in cmacs | `(gowl-reload-config)` with no argument resets to defaults; pass the YAML path | [`cmacs.md`](cmacs.md) |
| `ai` uses the wrong provider or model | `immutablue ai_defaults` shows what resolved and from where | [`configuration.md`](configuration.md) |
| Image build fails installing a 45Drives URL on trueblue | the pinned `rpm_post_url_trueblue` URL is dead or wrong | edit `packages.yaml` — [`building.md`](building.md) |
| A dep's GUI or voice feature is missing after a submodule bump | its `-devel` package is not in `packages.yaml` `build_deps`; optional parts are dropped silently | add it and rebuild the deps container — [`building.md`](building.md) |
| Super+Alt+r / Super+Alt+m / Super+g / floatdesk keys do nothing | the module behind them is not enabled | [`gowl.md`](gowl.md), [`gowl-macros.md`](gowl-macros.md) |
| `emacs --lrg=3dvr` opens a desktop 3D frame, or controllers do nothing | stderr; `M-x cmacs-lrg-vr-describe`; SteamVR dashboard must be closed | [`cmacs.md`](cmacs.md) |
| `ai-call` fails at join or has no audio | STT/TTS/LiveKit endpoints; `gst-inspect-1.0 livekitwebrtcsrc`; try `--local` | [`automation.md`](automation.md) |
| `cmacs-mcp` finds no socket | `emacsctl eval '(cmacs-mcp-socket-path)'`, then pass `--socket` | [`cmacs.md`](cmacs.md) |
| The agent does not know about this system | `immutablue install_immutablue_skill`; `ls -l ~/.agents/skills/immutablue` | this skill |
| freebsd-be: CMacs missing from LightDM's sessions | `cmacs:freebsd-15.1` built before cmacs 521d142 ships no session file — update the image | [`desktop.md`](desktop.md) |
| freebsd-be: gowl / CMacs not offered at login | the login screen is gdm (X11-only on FreeBSD) — `immutablue display_manager lightdm`, or start them from a text console | [`desktop.md`](desktop.md) |
| freebsd-be: GNOME says "Screen Locking requires the GNOME display manager" | expected under LightDM: GNOME cannot lock there (Super+L only notifies); for a lockable GNOME, `immutablue display_manager gdm` and reboot | [`desktop.md`](desktop.md) |
| freebsd-be: choosing gowl or CMacs at login returns to the greeter | `~/.xsession-errors`: "Found 0 GPUs" means no DRM driver (`kldstat`; VM or NVIDIA); "Unterminated quoted string" means an image before the LightDM wrapper fix — update | [`desktop.md`](desktop.md) |
| freebsd-be: clock off by seconds or more | images before ntpd was enabled ran without it: `sudo sysrc ntpd_enable=YES ntpd_sync_on_start=YES && sudo service ntpd start` (or update) | [`building.md`](building.md) |
| freebsd-be: no Wi-Fi panel in GNOME Settings, or no `wlan0` | expected (no NetworkManager on FreeBSD): `networkmgr`/`wifimgr`; `ifconfig wlan0` — `immutablue_wlan_enable`, firmware in the image; images before the devd rule (`/usr/local/etc/devd/immutablue-wlan.conf`) gave a late-attaching card (iwlwifi, rtw88/rtw89) no `wlan0` until `sudo service immutablue_wlan start` and a reboot | [`desktop.md`](desktop.md) |
| freebsd-be ISO under Ventoy stops at `mountroot>` | Ventoy older than 1.1.08 has no FreeBSD 15 module — update Ventoy, or `dd` the (hybrid) ISO to the stick | [`building.md`](building.md) |
| freebsd-be: the GNOME lock screen rejects the correct password | image predates b5341b3 (ConsoleKit2 patch, devfs `tty0` link) — update the image | [`desktop.md`](desktop.md) |
| freebsd-be: gst exits at X11 start with `BadRequest (major opcode 0)` | gst older than 118d542 — update; `--wayland` meanwhile | [`gst.md`](gst.md) |
| freebsd-be: gsurf shows a blank window, GTK criticals, or crashes | `GSURF_GVFS=1` or a non-`local` `GIO_USE_VFS` in the environment, or gsurf older than 268fb30 | [`gsurf.md`](gsurf.md) |
| `;today` or snippets do not expand under standalone gowl | the `gabbrev` module is opt-in | [`gowl-gabbrev.md`](gowl-gabbrev.md) |
| A `hotkey:` section does nothing | the `hotkey` module is opt-in; `gowl-msg hotkey-problems` | [`gowl-hotkey.md`](gowl-hotkey.md) |
| Workspace switch cuts instead of animating | no transition module loaded (standalone gowl loads none) | [`gowl.md`](gowl.md) |
| Screen share black or frozen | image's gowl predates 8512361 — update | [`gowl.md`](gowl.md) |
| Clipboard history empty under standalone gowl | image's gowl predates 720b394 — update | [`gowl.md`](gowl.md) |
| `:fire` / `;sticker` in Super+space says *Emoji/Stickers are off* | standalone gowl: enable `modules: emoji:` / `stickers:` and `gabbrev:` | [`gowl-stickers.md`](gowl-stickers.md) |
| A sticker or emoji is copied instead of pasted | `gowl-msg sticker-rule-test APP_ID` / `emoji-rule-test APP_ID` | [`gowl-stickers.md`](gowl-stickers.md) |
| `gowl-sticker: command not found` | image built before libarchive was a deps build dependency, or freebsd-be — update the image | [`gowl-stickers.md`](gowl-stickers.md) |
| An agent's window is invisible / not in `windows.list` | it is staged: `gowl-msg -c stage.list`, `window.present` | [`gowl-stage-hop.md`](gowl-stage-hop.md) |
| `gowl-hop migrate` refused or failed | `-32002`: target lacks a protocol (`--compat`) or GPU; `-32000`: wrong socket path — the program is unharmed | [`gowl-stage-hop.md`](gowl-stage-hop.md) |
| Keys from `wtype` / an on-screen keyboard reach no app (no physical keyboard) | `force-seat-keyboard: true` | [`gowl.md`](gowl.md) |
| A gamepad remap or virtual pad does nothing | `gowl-msg inputremap-devices`, `inputremap-status` `pad-error` (`/dev/uinput` access) | [`gowl-macros.md`](gowl-macros.md) |
| gsurf lost its address bar, tabs and vim keys after a config edit | the user file's `modules:` block replaces the built-in one | [`gsurf.md`](gsurf.md) |
| `gsurfctl` finds no instance | cmacs's embedded browser has no control socket; `control.enabled: false` | [`gsurf.md`](gsurf.md) |
| gsurf logs out of every site on each launch | `containers` with `new_tab: temporary` | [`gsurf.md`](gsurf.md) |
| `zfs`/`zpool` gone after an update on a plain tag | plain tags ship without ZFS since immutablue 49dd581 — `immutablue rollback`, then `immutablue rebase <ver>-lts` or `-trueblue` | [`updates.md`](updates.md) |
| `immutablue-windows connect`: black window | `noopenh264` stub (image before 76662b5) — update; meanwhile instance `rdp_args: ["/gfx:AVC420:off,AVC444:off"]` | [`hardware.md`](hardware.md) |
| cyan: GNOME on simpledrm, "Renaming of /etc/ld.so.cache~ … failed" | linker-cache race (image before 6ec044e) — reboot, update | [`hardware.md`](hardware.md) |
| `install_distrobox` hangs in `distrobox-export` | `bin_export` names a missing binary (image before 35380ad) — interrupt, update | [`updates.md`](updates.md) |
| root-on-ZFS install drops to emergency shell: pool "previously in use from another system" | the live ISO imported the pool (ISOs before 14dc626) — `zpool import -f -N <pool> && zpool export <pool>`, reboot | [`building.md`](building.md) |
| `make iso` on Fedora 45 finds no packages | image before 92-iso-repos.sh (a7b059d) — rebuild the image | [`building.md`](building.md) |
| kuberblue: `kuberblue mcp-serve` "not found" | image before 68091b1 — update | [`recipes.md`](recipes.md) |
| cmacs never speaks (no replies, `C-c v s` silent) | `M-x cmacs-speech`: the `tts` row is empty — the image has no TTS voice or `piper` | [`cmacs.md`](cmacs.md) |
| An agent cannot see a window/buffer that is open | cmacs redaction withholds it silently; `M-x cmacs-redact-test` | [`cmacs.md`](cmacs.md) |
| `Redirect refused (HTTP 30x)` from `ai` or a podomation module | credentialed requests no longer follow redirects; configure the final URL | [`configuration.md`](configuration.md) |
| podomation `container->create` rejects `init` / `selinux_level` | documented in cmacs's manual (newer podomation pin), not in the image's module | [`cmacs.md`](cmacs.md) |
| `emacs --gowl` dies with SIGSEGV in `pixman_region32_copy` | cmacs before 46c2bf7 — update the image | [`cmacs.md`](cmacs.md) |
| A podomation `fs_mount` rule never fires on freebsd-be | the event source is Linux-only (podomation #1) | [`automation.md`](automation.md) |

## Troubleshooting docs already on the machine

Under `/usr/share/emacs/*/doc_org/cmacs/`:

| Component | File |
|---|---|
| ai-brigade agents | `ai-brigade/troubleshooting.org` — no tools, "no such agent", interrupted tasks, memory search, relay, mailbox |
| AI in cmacs | `cmacs-ai.org`, Troubleshooting section; `deps/ai-glib/providers/ollama.org`, `claude-code.org` |
| libreclaw | `libreclaw/troubleshooting.org`, `deps/libreclaw/debugging.org` (log levels, verbose logging) |
| bacon | `deps/bacon/troubleshooting.org` — `--dump-tokens`, `--dump-ast`, symptom → cause → fix |
| crispy | `deps/crispy/scripting.org` — Known issues, Debugging with GDB |
| gsurf in cmacs | `cmacs-gsurf.org`, Troubleshooting section |
| audio, whisper, piper, video, lrgterm | the Troubleshooting section of `cmacs-audio.org`, `cmacs-whisper.org`, `cmacs-piper.org`, `cmacs-video.org`, `cmacs-lrgterm.org` |
| KVM / input capture | `deps/gowl/input-capture.org`, Troubleshooting section |
| building cmacs | `build.org`, Known Issues |

## When it is Immutablue's fault

If the cause is in the image — a shipped file, a recipe, a build script, a
default — read [`reporting.md`](reporting.md) before filing, and gather what it
asks for first.
