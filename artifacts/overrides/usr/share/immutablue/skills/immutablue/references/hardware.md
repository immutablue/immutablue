# Hardware, Virtualisation, and Peripherals

Machine-level features that are neither package installs nor desktop config.

## Libvirt / virt-manager

libvirt ships but is off by default.

```bash
immutablue status_libvirt
immutablue enable_libvirt_dry_run     # see the plan
immutablue enable_libvirt             # services + adds you to the libvirt group
```

Group membership takes effect at the **next login**, so "permission denied" right
after enabling is expected. Two failure modes have their own fix:

- VMs fail with `network 'default' is not active`, or virtlogd logs
  `Permission denied` → `immutablue fix_libvirt_selinux_mislabel`. libvirt's
  state under `/var` has the wrong SELinux labels; this relabels it.
- No password dialog for system-libvirt actions under gowl → the polkit agent.
  See [`desktop.md`](desktop.md); GNOME has its own.

`immutablue-libvirt-manager [-s] [--dry-run] enable|disable|status` is what the
recipes call.

## Windows VMs (immutablue-windows)

For hardware that can only be configured or flashed from a Windows tool, and for Windows-only apps. Each named instance is a rootless `dockurr/windows` container run as the user quadlet `immutablue-windows-<name>.service`; no libvirt involved. Settings live under `.services.windows` in `~/.config/immutablue/settings.yaml`, written by the CLI. Full guide: `/usr/immutablue/docs/content/user-guide/windows.org`.

```bash
immutablue-windows create                               # fzf wizard (or flags + --yes)
immutablue-windows list                                 # state, resources, ports, USB
immutablue-windows -i NAME connect                      # RDP desktop
immutablue-windows -i NAME set cores 6 | ram 12G | disk 128G | network isolated
immutablue-windows usb list                             # port paths and ids
immutablue-windows -i NAME usb attach --port 3-2        # temporary, by socket
immutablue-windows -i NAME usb attach --id 046d:c52b --permanent
immutablue-windows -i NAME share add projects ~/Projects [--ro]
immutablue-windows -i NAME app add NAME 'C:\Path\tool.exe'   # RemoteApp launcher
immutablue-windows -i NAME snapshot create before-fw   # reflink: instant on btrfs (--live if running)
immutablue-windows -i NAME rollback before-fw          # keeps the current disk as pre-rollback-<time>
immutablue-windows -i NAME pause | resume              # freeze vCPUs; RAM stays
immutablue-windows doctor
```

- Match by **port** for firmware flashing: the device re-enumerates into DFU/bootloader mode with a new PID, and a port match keeps it in the guest.
- USB access is a udev rule (`/etc/udev/rules.d/70-immutablue-windows-<name>.rules` permanent, `/run/udev/rules.d/` temporary) that makes the user own the usbfs node; that is the only sudo. Temporary devices are hot-plugged through the QEMU monitor at `$XDG_RUNTIME_DIR/immutablue-windows/<name>/monitor.sock`.
- `network: isolated` blocks the guest's outbound connections (iptables rule installed by the unit's `ExecStartPost`, fail-closed); `none` removes the NIC (console only, no RDP).
- RemoteApp (`app run`) fails while a desktop session is signed in on the VM console (exit 1, "Windows refused the RemoteApp"): sign it out from the web console. New installs turn dockur's auto-logon off in `install.bat`; older ones need `AutoAdminLogon=0` set once in Windows.
- Readiness is two-stage: an RDP X.224 probe, then FreeRDP `/sec:nla /auth-only` (dockur disables NLA, so plain auth-only checks nothing). `IMMUTABLUE_WINDOWS_RDP_LOG=FILE` keeps FreeRDP's log from `app run`.
- Before any risky step in Windows (vendor installer, firmware tool, feature update), stop the instance and `snapshot create`. Snapshots live in `~/.local/share/immutablue/windows/<name>/snapshots/`, hold `storage/` minus the ISO, and are reflinks into a `+C` folder (btrfs refuses reflinks between NOCOW and COW files). A `--live` snapshot pauses the guest for the copy and is only crash-consistent.
- A paused instance (`status` says `paused`) has frozen RDP; `connect`/`app run` resume it, and the unit's `ExecStop` resumes it so shutdown is clean.
- Not available on freebsd-be (no KVM). PCI/VFIO passthrough is not implemented; use libvirt for that.
- **`connect` shows a black window:** the image predates immutablue `76662b5`, which installs real `openh264` over the base's `noopenh264` stub. With the stub FreeRDP cannot decode H.264 yet still offers it, so Windows sends frames it cannot draw. `rpm -q openh264 noopenh264` (or "Failed to create OpenH264 decoder" in FreeRDP's output) tells; update the image. Until then, turn H.264 off for that instance in `~/.config/immutablue/settings.yaml`: `.services.windows.instances.<name>.rdp_args: ["/gfx:AVC420:off,AVC444:off"]` (`["/gfx:off"]` if the screen still stays black). The CLI only uses a FreeRDP 3 on `PATH` (`sdl-freerdp3`, `xfreerdp3`, `wlfreerdp3`, or `.services.windows.defaults.rdp_client`), so a Flatpak FreeRDP is no workaround.
- Images before `c9ecffb` could read a match as a miss under `pipefail`: `usb detach` called an attached device missing, `usb attach` wrote duplicate rules, and the isolation check could add a second firewall rule. Update rather than work around it; `usb rules` shows what was written.
- The `windows_*` recipes (`immutablue windows_list`, `windows_connect`, `windows_usb_attach`, `windows_snapshot`, …, [`recipes.md`](recipes.md)) are fzf front ends to the same commands; bash completion offers the instance names.

## Kali tools (immutablue-kali)

Kali in rootless podman, one container per engagement. `immutablue-kali create NAME [--tier essentials|standard|full|everything]` builds the image locally on first use; then `shell NAME` or `run NAME -- COMMAND`. `~/.local/immutablue/kali/NAME` (root configurable: `.services.kali.workspace_root`) is `/work`; the rest of `$HOME` is not mounted.

- Raw sockets work (bridge, `NET_RAW`, `NET_ADMIN`). ARP discovery of the LAN, monitor mode and host packet capture do not: the instance is behind NAT.
- Do not move it to pasta or host networking: rootless pasta answers ARP for every address, and host networking blocks raw sockets.
- `--tun` allows VPN tunnels and turns off SELinux confinement for that instance.
- `--network none` cuts the instance off entirely; `bridge` (default) still reaches the LAN and the internet through NAT.
- `remove` keeps the workspace. `podman container prune` also deletes stopped instances, and with them anything `apt` installed inside.
- `tiers` shows which tier images are built, `update [TIER]` rebuilds one from the newest Kali packages, `doctor` checks the host. Linux only. Recipes: `kali_create name tier="essentials"`, `kali_list`, `kali_shell`, `kali_remove`, `kali_tiers`.
- Only use it against systems the user owns or is authorized to test.

## Hardware video acceleration

GUI variants ship the RPM Fusion *freeworld* Mesa VA-API/VDPAU drivers, so AMD and
Intel GPUs get H.264, HEVC and VC-1 in hardware, on top of AV1/VP9/JPEG. The
browser still has to be told to use it.

```bash
vainfo                    # driver loads (radeonsi / iHD / i965) and the profile list
```

No `H264`/`HEVC` profiles in that list means the freeworld swap is not in this
image — rebase to a current one. No driver at all is a kernel/DRM problem
(`/dev/dri/renderD128` missing), not a browser problem.

In Firefox/LibreWolf `about:config`: `media.hardware-video-decoding.enabled` and
`.force-enabled` → `true`, `widget.dmabuf.force-enabled` → `true`,
`gfx.x11-egl.force-enabled` → `true` on X11 only. The old
`media.ffmpeg.vaapi.enabled` pref no longer exists. Verify in `about:support`:
**HARDWARE_VIDEO_DECODING** should read `available` or `force_enabled`, and
`radeontop` / `intel_gpu_top` / `nvtop` should show the decode engine busy while
the CPU stays idle.

**The AV1 trap:** YouTube serves AV1 by default and only Intel Arc / 11th gen+,
RTX 30+, and RDNA2+ decode it in hardware. On older GPUs it falls back to CPU
*even with freeworld*. The fix is a codec-blocking extension (`enhanced-h264ify`)
so YouTube serves H.264.

## Power and suspend

`immutablue disable_suspend` / `enable_suspend`, with `_ac` and `_battery` halves,
change GNOME's idle-suspend for the current user. They do **not** stop GDM
suspending at the login screen or `systemctl suspend`. An always-on machine
wants the sleep targets masked instead:

```bash
sudo systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target
```

Masking is also what the crash-capture watchdog interlock requires — see
[`crash-capture.md`](crash-capture.md).

## Hardware overrides

`immutablue hardware_override_asmedia_prefer_usb_storage_over_uas` forces the
`usb-storage` driver over UAS for ASMedia USB-SATA bridges. Reach for it when
`dmesg` shows repeated `uas_eh_device_reset_handler` / `uas_eh_abort_handler` on
an external drive. `..._unprefer_...` undoes it.

## NVIDIA (cyan)

**Fedora 44+ cyan carries two driver stacks in one image** and picks one per
machine at boot. Fedora 42/43 cyan still bakes a single akmod-built driver into
the image (modules in `modules-load.d`) and has none of the below.

| Stack | Driver | Hardware |
|-------|--------|----------|
| `open` | current branch, open kernel modules | Turing and newer; the only choice for Blackwell |
| `580` | proprietary 580xx legacy branch | Maxwell, Pascal, Volta; also Turing–Ada, so a Pascal + Ampere box gets `580` |
| `none` | neither is activated | no NVIDIA GPU, or deliberately off |

How it picks: `immutablue-nvidia.service` (early boot, before the display
manager) runs `immutablue-nvidia-setup --activate`. With no saved choice it reads
every NVIDIA display device from `/sys/bus/pci/devices` and selects `open` if
`open` supports **all** of them, else `580` if that does, else **fails without
saving** — a mix with one pre-Maxwell (legacy-branch) card is unsupported. No
NVIDIA GPU saves `none`. The choice is written once to
`/etc/immutablue/nvidia.json` and reused on every later boot and update; it is
**not** re-detected automatically.

Activation links `/usr/lib/immutablue/nvidia/<driver>/immutablue-nvidia.raw` to
`/run/extensions/` and merges it with `systemd-sysext` — kernel modules, GL/Vulkan,
CUDA driver libraries and the NVIDIA systemd units (580 suspend/resume hooks
included) all live in that read-only image, not in the RPM database. Nouveau and
Nova are blacklisted and kept out of the initramfs; `none` does **not** bring
Nouveau back.

```bash
immutablue nvidia_status                 # the saved choice (no root); not proof it loaded
immutablue nvidia_setup                  # re-detect and save — after swapping a GPU
immutablue nvidia_setup --driver 580     # force a stack; not checked against the hardware
immutablue nvidia_setup --driver none    # turn both off
systemctl reboot                         # a choice applies at the next boot, never live
```

When the display is gone or `nvidia-smi` fails:

```bash
journalctl -b -u immutablue-nvidia.service    # "no bundled driver supports all NVIDIA GPUs", "missing … stack", "invalid saved driver"
systemd-sysext status                         # is immutablue-nvidia merged into /usr?
cat /etc/immutablue/nvidia.json
cat /usr/lib/immutablue/nvidia/*/manifest.json   # driver version and the kernel each stack was built for
lsmod | grep -E 'nvidia|nouveau'
nvidia-smi
```

- GNOME on `simpledrm` (no acceleration, `lsmod` shows no `nvidia_drm`) with
  "Renaming of /etc/ld.so.cache~ to /etc/ld.so.cache failed" in the unit's
  journal: images before immutablue `6ec044e` rebuilt the linker cache before
  loading the modules and lost a race with `ldconfig.service`. It is
  intermittent — reboot, and update the image; current images load the modules
  first and retry `ldconfig`.
- A malformed `nvidia.json` fails activation; `immutablue nvidia_setup` rewrites it atomically.
- A boot with `/.autorelabel` present skips activation; the next normal boot activates.
- `enable_nvidia_kmod` on 44+ re-runs detection (replacing a forced `--driver`) and
  appends the nouveau-blacklist and `nvidia-drm.modeset=1` kargs; `disable_nvidia_kmod`
  saves `none` and removes those kargs. Run `disable_nvidia_kmod` **before** rebasing
  off `-cyan` — the image-level blacklists leave with the image, the kargs do not.
- `rpm -q` shows no NVIDIA packages on 44+; the version is in `manifest.json`.
- CUDA *toolkits* are not included, only the driver libraries.
- Secure Boot module signing is not established; do not promise it works.

## Asahi

Tags `45-asahi`, `45-nucleus-asahi`: aarch64, on Fedora Asahi's `kernel-16k`,
built by hand and not by CI. There is no LTS or ZFS Asahi image.

`asahi_enable_notch_render` / `asahi_disable_notch_render` render into, or avoid,
the display notch.

## Print to cmacs

GUI variants ship (from the cmacs image, not `artifacts/overrides/`) a virtual
CUPS printer named `cmacs`: print from any application and the job becomes a
directory under
`~/Documents/notes/03_resources/cmacs-print/` with `index.org`, `source.pdf`,
and one PNG per page. Nothing to install.

```bash
lpstat -p cmacs                                   # printer cmacs is idle
systemctl --user status cmacs-print-drain.path    # Active: active (waiting)
lp -d cmacs file.pdf                              # scripted print
```

Three pieces: the CUPS backend `/usr/lib/cups/backend/cmacs-print` writes the PDF
to `/tmp/cmacs-print-<uid>/`; a user `path`+`service` pair drains it with
`emacs --batch`; `cmacs-print-register.service` runs `lpadmin` at boot. The
`/tmp` spool is deliberate — it is the one place stock SELinux lets `cupsd_t`
write that a user service can read; the obvious D-Bus and `/run/user` designs
fail with no AVC logged.

If either unit is missing on a fresh install, the preset did not fire:

```bash
sudo systemctl enable --now cmacs-print-register.service
systemctl --user enable --now cmacs-print-drain.path
```

Tunables are Emacs `customize-group cmacs-print` (target dir, DPI, formats);
restart `cmacs-print-drain.path` after changing them. To turn it off:

```bash
sudo systemctl disable --now cmacs-print-register.service
sudo lpadmin -x cmacs
systemctl --user disable --now cmacs-print-drain.path
```

The image keeps shipping the files; this only stops them running.

## Speech input

Two separate systems ship. `voxtype` (push-to-talk, Super+D) is the supported one
and is covered in [`desktop.md`](desktop.md). `ibus-speech-to-text` is also in the
package set for GNOME users who want an input-method-style dictation source
(Settings → Keyboard → Input Sources → "Speech To Text"). Do not suggest
`rpm-ostree install` for it; it is already there.
