# 11-windows.justfile - Windows VMs in rootless podman (immutablue-windows)
#
# Thin front end to /usr/bin/immutablue-windows, which does all the work: each
# instance is a dockurr/windows container run as a per-user quadlet, with its
# own resources, network mode, shared folders and USB passthrough. Every recipe
# takes an optional instance name; empty means the default instance.
#
# Full guide: https://immutablue.io/user-guide/windows/

IMMUTABLUE_WINDOWS := "immutablue-windows"


# Create a Windows VM with the interactive (fzf) wizard
[group('windows')]
windows_create:
    {{ IMMUTABLUE_WINDOWS }} create

# List Windows VMs: state, resources, ports, attached USB
[group('windows')]
windows_list:
    {{ IMMUTABLUE_WINDOWS }} list

# Open a Windows VM's desktop over RDP (starts it if needed)
[group('windows')]
windows_connect instance="":
    #!/bin/bash
    set -euo pipefail
    if [[ -n "{{ instance }}" ]]; then exec {{ IMMUTABLUE_WINDOWS }} -i "{{ instance }}" connect; fi
    exec {{ IMMUTABLUE_WINDOWS }} connect

# Start a Windows VM
[group('windows')]
windows_start instance="":
    #!/bin/bash
    set -euo pipefail
    if [[ -n "{{ instance }}" ]]; then exec {{ IMMUTABLUE_WINDOWS }} -i "{{ instance }}" start; fi
    exec {{ IMMUTABLUE_WINDOWS }} start

# Shut a Windows VM down
[group('windows')]
windows_stop instance="":
    #!/bin/bash
    set -euo pipefail
    if [[ -n "{{ instance }}" ]]; then exec {{ IMMUTABLUE_WINDOWS }} -i "{{ instance }}" stop; fi
    exec {{ IMMUTABLUE_WINDOWS }} stop

# State, readiness, isolation and devices of a Windows VM
[group('windows')]
windows_status instance="":
    #!/bin/bash
    set -euo pipefail
    if [[ -n "{{ instance }}" ]]; then exec {{ IMMUTABLUE_WINDOWS }} -i "{{ instance }}" status; fi
    exec {{ IMMUTABLUE_WINDOWS }} status

# Change a Windows VM's settings (fzf menu)
[group('windows')]
windows_edit instance="":
    #!/bin/bash
    set -euo pipefail
    if [[ -n "{{ instance }}" ]]; then exec {{ IMMUTABLUE_WINDOWS }} -i "{{ instance }}" edit; fi
    exec {{ IMMUTABLUE_WINDOWS }} edit

# List host USB devices and which Windows VM holds them
[group('windows')]
windows_usb_list:
    {{ IMMUTABLUE_WINDOWS }} usb list

# Pass USB devices to a Windows VM (fzf picker)
[group('windows')]
windows_usb_attach instance="":
    #!/bin/bash
    set -euo pipefail
    if [[ -n "{{ instance }}" ]]; then exec {{ IMMUTABLUE_WINDOWS }} -i "{{ instance }}" usb attach; fi
    exec {{ IMMUTABLUE_WINDOWS }} usb attach

# Take a USB device back from a Windows VM (fzf picker)
[group('windows')]
windows_usb_detach instance="":
    #!/bin/bash
    set -euo pipefail
    if [[ -n "{{ instance }}" ]]; then exec {{ IMMUTABLUE_WINDOWS }} -i "{{ instance }}" usb detach; fi
    exec {{ IMMUTABLUE_WINDOWS }} usb detach

# Share a host folder with a Windows VM (fzf picker)
[group('windows')]
windows_share_add instance="":
    #!/bin/bash
    set -euo pipefail
    if [[ -n "{{ instance }}" ]]; then exec {{ IMMUTABLUE_WINDOWS }} -i "{{ instance }}" share add; fi
    exec {{ IMMUTABLUE_WINDOWS }} share add

# Check the host and every Windows VM for problems
[group('windows')]
windows_doctor:
    {{ IMMUTABLUE_WINDOWS }} doctor

# Snapshot a Windows VM's disk (instant on btrfs); NAME defaults to the time
[group('windows')]
windows_snapshot instance="" name="":
    #!/bin/bash
    set -euo pipefail
    args=()
    if [[ -n "{{ instance }}" ]]; then args+=(-i "{{ instance }}"); fi
    args+=(snapshot create)
    if [[ -n "{{ name }}" ]]; then args+=("{{ name }}"); fi
    exec {{ IMMUTABLUE_WINDOWS }} "${args[@]}"

# Roll a Windows VM back to a snapshot (fzf picks when NAME is empty)
[group('windows')]
windows_rollback instance="" name="":
    #!/bin/bash
    set -euo pipefail
    args=()
    if [[ -n "{{ instance }}" ]]; then args+=(-i "{{ instance }}"); fi
    args+=(rollback)
    if [[ -n "{{ name }}" ]]; then args+=("{{ name }}"); fi
    exec {{ IMMUTABLUE_WINDOWS }} "${args[@]}"

# Pause a running Windows VM (no CPU use; RAM stays allocated)
[group('windows')]
windows_pause instance="":
    #!/bin/bash
    set -euo pipefail
    if [[ -n "{{ instance }}" ]]; then exec {{ IMMUTABLUE_WINDOWS }} -i "{{ instance }}" pause; fi
    exec {{ IMMUTABLUE_WINDOWS }} pause

# Resume a paused Windows VM
[group('windows')]
windows_resume instance="":
    #!/bin/bash
    set -euo pipefail
    if [[ -n "{{ instance }}" ]]; then exec {{ IMMUTABLUE_WINDOWS }} -i "{{ instance }}" resume; fi
    exec {{ IMMUTABLUE_WINDOWS }} resume
