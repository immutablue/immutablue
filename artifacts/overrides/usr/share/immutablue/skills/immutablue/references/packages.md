# Installing Software

Read this before installing anything on a machine running Immutablue.

This guide is written for the `fedora-bootc` backend (`immutablue-backend name`).
On `arch-bootc` the host package manager is pacman inside the same image model
(layering is `bootc usroverlay` + `pacman`, transient); on `freebsd-be` it is
`pkg`, and changes made in the running boot environment are replaced by the next
update — add the package to `packages.yaml` (see [`building.md`](building.md))
instead. On `freebsd-be`, Linux software comes through the Linuxulator:
`brew` runs Homebrew in a Fedora/Arch userland at `/compat/linux` (formulae run
from the FreeBSD shell), `immutablue-linux box create|enter` gives podman Linux
containers with `/home` shared in place of distrobox, and `immutablue-linux
status` shows whether the userland exists (`sudo immutablue-linux setup` creates
it); `immutablue-linux chroot dnf install X` (or `pacman -S`) adds Linux packages
to the userland itself. Flatpak is impossible there: bubblewrap needs Linux namespaces.

There is no `dnf` on the host in the sense that matters, and `rpm-ostree install`
is the *last* option rather than the first. Work down this list and stop at the
first one that fits.

## The decision tree

### 1. GUI application → Flatpak

```bash
flatpak install --user flathub org.example.App
```

`--user` by default. System-wide flatpaks live in `/var` and are shared, which is
occasionally what you want but is also what a `/var` snapshot restore reverts.

### 2. CLI tool → Homebrew

```bash
brew install ripgrep
```

Immutablue ships brew already wired up. This is the right answer for most
developer CLI tools: no layering, no reboot, no effect on update time.

### 3. Anything needing a different distro, a package manager, or system headers → distrobox

```bash
distrobox enter dev
```

Immutablue declares its boxes in `packages.yaml`, so they are reproducible rather
than hand-assembled — image, mount flags, package lists per architecture, npm/pip
lists, and binary/app exports are all data. `immutablue install_distrobox`
assembles them.

This is where build dependencies belong when you are compiling something ad hoc.

### 4. Needs to be part of the OS → change the image

A kernel module, a system service, a shell, anything that has to exist before you
log in — that belongs in `packages.yaml` and a rebuild. See
[`building.md`](building.md). This is the *preferred* answer on this system, not
the exotic one: it survives updates and reaches every machine.

### 5. Last resort → rpm-ostree layering

```bash
rpm-ostree install <package>
systemctl reboot
```

Say what it costs before recommending it:

- Every OS update must rebuild the layered set, so updates get slower.
- A layered package whose dependencies stop resolving **blocks updates entirely**
  until it is removed.
- It is per-machine, so it does not reach anything else you run.

`rpm-ostree uninstall <package>` reverses it. Layering is legitimate for a driver
or an agent that genuinely must be in the image and cannot wait for a rebuild —
it is not a substitute for the four options above.

## What is already installed

The image's package set is data, not mystery:

```bash
cat /usr/immutablue/packages.yaml
immutablue-backend list-pkgs      # what is actually in this deployment (rpm, pacman or pkg)
rpm-ostree status                 # including anything layered on top
flatpak list
brew list
distrobox list
```

`packages.yaml` is organised by variant and architecture. Packages shared by
backends are logical lists — `pkg`, `pkg_gui`, `pkg_silverblue`, `pkg_kuberblue`,
`pkg_trueblue`, … — whose entries are a plain name or
`{name: <fedora>, pacman: <arch>, freebsd: <freebsd>}` (`null` = not on that
backend). Backend-only packages are in native lists named by the backend's
package manager: `rpm*` (e.g. `rpm_kuberblue.<ver>`, Fedora's versioned
Kubernetes), `pacman*`, `freebsd*`. Each splits into `all`, `<version>`,
`all_<arch>` and `<version>_<arch>` sub-keys (`.immutablue.pkg.all`), and the
`*_rm*` lists remove packages from the base image. If you are asked why some
package is or is not present, that file is the answer — see
[`building.md`](building.md) for the full schema.

### Tools that arrive with cmacs, not with a package

The cmacs image (desktop variants only; `nucleus` has no cmacs) also installs
`lql` and `lql-language-server` (the libre query language: queries over files,
logs, configuration and SQL databases — `lql --help`), and `tallow`,
`tallowc`, `tallow-lsp`, `tallow-dap`, `tallow-suet`, `tallow-watch` with
`libtallow-*`, and libregnum, the game engine: `lrgldr` (runs a game module),
`lrgeditor` and `lrgeditorctl` (the level editor and its command line),
`lrgpack`, `lrgmaterial`, `lrghrtf`, `lrgrelay`, `liblibregnum.so.0` and
`/usr/share/libregnum`. Its scripts there are crispy and Lua, not Python or
JavaScript. They are not in `packages.yaml`; they change when the cmacs
image does ([`cmacs.md`](cmacs.md#other-subsystems-worth-knowing)).

## Updating what is installed

```bash
immutablue update        # everything: bootc, distrobox, flatpak, brew, per settings.yaml
```

Which components it touches is controlled by the `immutablue.run_*` keys — see
[`configuration.md`](configuration.md). See [`updates.md`](updates.md) for what
happens around an OS update, including the automatic `/var` snapshot.

## AI coding agent harnesses

These are installed on demand rather than baked in, because each installs into the
user's home, self-updates, and authenticates per user — none of which survives a
read-only `/usr` replaced on update.

```bash
immutablue list_agents
immutablue install_agents claude-code codex
immutablue install_agents all
```

Any agent that speaks the Agent Client Protocol can also be driven through
`ai` without a dedicated provider: install and log in to it as above, then
`ai -p acp --set command="gemini --experimental-acp" "…"` (or set
`AI_ACP_COMMAND`; see [`configuration.md`](configuration.md#ai-glib-keys-worth-knowing)).

The list is data in `packages.yaml` under `.immutablue.agent_harnesses`. Note that
`ai` itself is different: it is a **shipped binary**, part of ai-glib, built into
the image. It is the built-in harness and needs no installation.

### Updating `ai` and `ai-tui`: update the image, not the binary

ai-glib ships a self-updater — `ai --check-update`, `ai --update`, and `/update`
in `ai-tui` — that fast-forwards the git checkout the binary was built from,
rebuilds, and `sudo make install`s into the build's prefix. **None of that
applies here.** The image builds `ai` from a submodule copy under `/build`
inside the dependency container: there is no checkout on the machine, the
binary records no commit, and its prefix is the read-only `/usr`. The updater
reports the state `unavailable` ("the source checkout /build/ai-glib does not
exist", or "not built from a git checkout") and refuses; `ai --update` exits 1.
That is the correct outcome, not a fault to fix.

Do not work around it — no `AI_GLIB_SOURCE_DIR` pointed at a clone, no
`make install` into `/usr`, no `bootc usr-overlay` to make it stick. A newer
`ai` arrives with a newer image (`immutablue update`), and a pin bump in the
immutablue repository is how it gets there ([`building.md`](building.md)). To
try a newer ai-glib before the image has it, build and run it inside a
distrobox, never over the host's copy.

What does work:

```bash
ai --version            # "ai (ai-glib) 0.16.0 (built …)": no git describe on an image build
jq '.deps[] | select(.name == "ai-glib")' /usr/immutablue/deps/dep_info.json   # the commit it was built from
```

The background update check is off unless `updates.check: true` is set (or
`ai --setup` scope `4` answered yes); leave it off.

### What ai-glib installs

All from the one build, so one image update moves them together:

| Binary | What it is |
|---|---|
| `ai` | the CLI (`ai project`, `ai loop`, `ai goal`, `ai decide`, `ai benchmark`, `ai --usage`, `ai --setup`, …) |
| `ai-tui` | the terminal client and project dashboard |
| `ai-gui` | the GTK4/libadwaita client, with a launcher (`org.copyleft.AiGlib.Gui.desktop`, `StartupWMClass=ai-gui`) |
| `ai-call` | the voice frontend — needs a speech service you provide, see [`automation.md`](automation.md#voice-sessions-ai-call) |
| `ai-voiceprint-server` | serves speaker voiceprints over HTTP for `ai-call`'s `speaker-url` (0.13+); built because the dependency container has `onnxruntime-devel`, and it needs the `onnxruntime` runtime package the image carries. No auth, no unit shipped — see [`automation.md`](automation.md#a-device-in-a-room-room-mode-and-naming-speakers-ai-glib-013) |

`ai benchmark` (ai-glib 0.8.0 and later) runs the same work against several
providers, models or decision models and compares latency, accuracy against
labelled answers, calibration and token use: `ai benchmark --list-kinds`,
`ai benchmark SUITE.yaml --dry-run` to see the calls before making them, or
quick mode, `ai benchmark --kind chat --stream -T ollama:llama3.2 -T claude 'Say hi'`.
Calls run one at a time; results go to stdout (`--format table|yaml|json|csv`,
`-o FILE`), progress to stderr. Every call costs what the provider charges —
check the plan with `--dry-run` first. `ai decide` and its backends are in
[`configuration.md`](configuration.md#ai-glib-keys-worth-knowing).

On `freebsd-be` ai-glib's binaries install under `/usr/local/bin` (`ai-tui`
builds there from ai-glib `02678e0`), and the provenance file is still
`/usr/immutablue/deps/dep_info.json`.

`ai-gui` is built into the image: the dependency container carries `gtk4-devel`
and `libadwaita-devel` precisely so ai-glib's `make` does not skip it, and
`make install` copies the desktop file because the built binary exists. If it
is missing from the launcher on a given machine, check that the file is
installed (`ls /usr/share/applications/org.copyleft.AiGlib.Gui.desktop`) before
concluding anything — a dependency container built without the toolkit drops
both the binary and the launcher silently.
