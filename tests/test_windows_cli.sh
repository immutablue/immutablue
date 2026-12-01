#!/bin/bash
# Drive immutablue-windows against stub podman/systemd/udev tools and a fake
# sysfs tree, and check the units, udev rules, settings and QEMU monitor
# commands it produces. Nothing here touches the real system.
# SPDX-License-Identifier: AGPL-3.0-or-later
set -uo pipefail
case "${1:-}" in
	-h|--help)
		echo 'Usage: bash tests/test_windows_cli.sh'
		echo 'Example: bash tests/test_windows_cli.sh'
		exit 0
		;;
	--license) echo 'AGPL-3.0-or-later'; exit 0 ;;
	'') ;;
	*) exit 2 ;;
esac

root="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")/.." > /dev/null && pwd)"
cli="${root}/artifacts/overrides/usr/bin/immutablue-windows"
fix="$(mktemp -d)"
trap 'rm -rf "${fix}"' EXIT

passed=0
failed=0

# ---------------------------------------------------------------- fixture

mkdir -p "${fix}/bin" "${fix}/home" "${fix}/etc-udev" "${fix}/run-udev" "${fix}/runtime" "${fix}/sys" "${fix}/lib/oem"
cp "${root}/artifacts/overrides/usr/libexec/immutablue/windows/versions.yaml" "${fix}/lib/"
cp "${root}/artifacts/overrides/usr/libexec/immutablue/windows/oem/install.bat" "${fix}/lib/oem/"
: > "${fix}/trace"
: > "${fix}/states"
: > "${fix}/iptables"
printf 'MemTotal:       33554432 kB\n' > "${fix}/meminfo"
: > "${fix}/mounts"

# Every external tool the CLI drives records its argv (and stdin, where the
# CLI feeds it data) instead of acting.
cat > "${fix}/bin/podman" <<'MOCK'
#!/bin/bash
case "$1" in
	--version) echo "podman version 6.0.0" ;;
	container)
		name="${*: -1}"
		state="$(awk -v n="${name}" '$1 == n { print $2 }' "${FIX}/states")"
		[[ -n "${state}" ]] || exit 125
		echo "${state}"
		;;
	secret)
		if [[ "$2" == "create" ]]; then
			printf 'podman secret create %s=%s\n' "${*: -2:1}" "$(cat)" >> "${TRACE}"
		else
			printf 'podman %s\n' "$*" >> "${TRACE}"
		fi
		;;
	exec)
		shift
		printf 'podman exec %s\n' "$*" >> "${TRACE}"
		shift
		case "$1" in
			ip) exit 0 ;;
			ip6tables) exit 0 ;;
			iptables)
				if [[ "$2" == "-S" ]]; then
					if [[ -n "${SLOW_WRITER:-}" ]]
					then
						set -o pipefail
						"${FIX}/bin/slow-lines" < "${FIX}/iptables"
					else
						cat "${FIX}/iptables"
					fi
					exit
				elif [[ "$2" == "-I" ]]; then
					[[ -n "${IPT_FAIL:-}" ]] && exit 1
					printf -- '-A FORWARD %s\n' "$*" >> "${FIX}/iptables"
				fi
				;;
		esac
		;;
	*) printf 'podman %s\n' "$*" >> "${TRACE}" ;;
esac
MOCK
for tool in systemctl journalctl udevadm update-desktop-database chattr
do
	printf '#!/bin/bash\nprintf "%%s %%s\\n" "%s" "$*" >> "${TRACE}"\n' "${tool}" > "${fix}/bin/${tool}"
done
# sudo just runs the command: the rule directories are inside the fixture.
cat > "${fix}/bin/sudo" <<'MOCK'
#!/bin/bash
printf 'sudo %s\n' "$*" >> "${TRACE}"
# Ownership changes would hit the real /dev/null the fake nodes point at.
case "$1" in chown|chmod) exit 0 ;; esac
exec "$@"
MOCK
# As root (CI) the CLI runs these itself, without sudo: record them the same
# way, and keep ownership changes off the real /dev/null here too.
as_root="sudo "
if (( EUID == 0 ))
then
	as_root="direct "
	for tool in chown chmod install
	do
		cat > "${fix}/bin/${tool}" <<MOCK
#!/bin/bash
printf 'direct ${tool} %s\n' "\$*" >> "\${TRACE}"
case "${tool} \${*: -1}" in
	"chown \${FIX}/devusb/"*|"chmod \${FIX}/devusb/"*) exit 0 ;;
esac
exec "$(type -P "${tool}")" "\$@"
MOCK
	done
fi
# yq and the iptables listing can be slowed down to a line at a time
# (SLOW_WRITER), so that a reader which stops at its first match leaves them
# writing to a closed pipe.
cat > "${fix}/bin/slow-lines" <<'MOCK'
#!/bin/bash
while IFS= read -r line; do printf '%s\n' "${line}" 2>/dev/null || exit 141; sleep 0.05; done
MOCK
cat > "${fix}/bin/yq" <<MOCK
#!/bin/bash
set -o pipefail
if [[ -n "\${SLOW_WRITER:-}" && "\$*" == *@tsv* ]]; then "$(type -P yq)" "\$@" | "\${FIX}/bin/slow-lines"; else exec "$(type -P yq)" "\$@"; fi
MOCK
# socat: record what was sent to the monitor and answer like HMP.
cat > "${fix}/bin/socat" <<'MOCK'
#!/bin/bash
input="$(cat)"
printf 'monitor %s\n' "${input}" >> "${TRACE}"
printf 'QEMU 10.0.0 monitor - type help for more information\n(qemu) %s\n' "${input}"
if [[ "${input}" == "info qtree" ]]; then cat "${FIX}/qtree" 2>/dev/null; fi
case "${input}" in
	"info status") printf 'VM status: %s\n' "$(cat "${FIX}/vmstatus" 2>/dev/null || echo running)" ;;
	stop) echo paused > "${FIX}/vmstatus" ;;
	cont) echo running > "${FIX}/vmstatus" ;;
esac
if [[ -n "${MONITOR_FAIL:-}" ]]; then echo "Error: could not add USB device"; fi
MOCK
printf '#!/bin/bash\necho 8\n' > "${fix}/bin/nproc"
printf '#!/bin/bash\nexit 0\n' > "${fix}/bin/ss"
# No desktop trash tools: removal must fall back to the XDG trash in $HOME.
printf '#!/bin/bash\nexit 1\n' > "${fix}/bin/gio"
printf '#!/bin/bash\nexit 1\n' > "${fix}/bin/trash-put"
chmod +x "${fix}/bin/"*

# Fake USB devices: a receiver on 3-2, a hub on 3-1, a flash drive on 3-4.
mkdev () {
	local port="${1}" vid="${2}" pid="${3}" class="${4}" product="${5}" iclass="${6}" isub="${7}"
	mkdir -p "${fix}/sys/${port}/${port}:1.0"
	printf '%s\n' "${vid}" > "${fix}/sys/${port}/idVendor"
	printf '%s\n' "${pid}" > "${fix}/sys/${port}/idProduct"
	printf '%s\n' "${class}" > "${fix}/sys/${port}/bDeviceClass"
	printf '%s\n' "${product}" > "${fix}/sys/${port}/product"
	printf 'Acme\n' > "${fix}/sys/${port}/manufacturer"
	printf '480\n' > "${fix}/sys/${port}/speed"
	printf '%s\n' "${iclass}" > "${fix}/sys/${port}/${port}:1.0/bInterfaceClass"
	printf '%s\n' "${isub}" > "${fix}/sys/${port}/${port}:1.0/bInterfaceSubClass"
	printf '00\n' > "${fix}/sys/${port}/${port}:1.0/bInterfaceProtocol"
}
mkdev 3-2 046d c52b 00 "USB Receiver" 03 00
printf '3\n' > "${fix}/sys/3-2/busnum"
printf '5\n' > "${fix}/sys/3-2/devnum"
mkdir -p "${fix}/devusb/003"
ln -s /dev/null "${fix}/devusb/003/005"
mkdev 3-1 05e3 0610 09 "USB Hub" 09 00
mkdev 3-4 0781 5583 00 "Flash Drive" 08 06
mkdir -p "${fix}/sys/3-4/3-4:1.0/host6/target6:0:0/6:0:0:0/block/sdz"
mkdir -p "${fix}/sys/usb3"
printf '1d6b\n' > "${fix}/sys/usb3/idVendor"

mkdir -p "${fix}/home/Projects" "${fix}/home/Firmware" "${fix}/home/with:colon"

# ---------------------------------------------------------------- helpers

run () {
	env -i PATH="${fix}/bin:/usr/bin:/bin" HOME="${fix}/home" LANG=en_US.UTF-8 \
		TRACE="${fix}/trace" FIX="${fix}" \
		SLOW_WRITER="${SLOW_WRITER:-}" IPT_FAIL="${IPT_FAIL:-}" MONITOR_FAIL="${MONITOR_FAIL:-}" \
		IMMUTABLUE_WINDOWS_SETTINGS_CASCADE="${fix}/home/.config/immutablue/settings.yaml" \
		IMMUTABLUE_WINDOWS_RUNTIME_DIR="${fix}/runtime" \
		IMMUTABLUE_WINDOWS_UDEV_ETC="${fix}/etc-udev" \
		IMMUTABLUE_WINDOWS_UDEV_RUN="${fix}/run-udev" \
		IMMUTABLUE_WINDOWS_SYSFS="${fix}/sys" \
		IMMUTABLUE_WINDOWS_DEV_USB="${fix}/devusb" \
		IMMUTABLUE_WINDOWS_PROC_MOUNTS="${fix}/mounts" \
		IMMUTABLUE_WINDOWS_MEMINFO="${fix}/meminfo" \
		IMMUTABLUE_WINDOWS_LIB_DIR="${fix}/lib" \
		IMMUTABLUE_WINDOWS_ARCH=x86_64 \
		IMMUTABLUE_WINDOWS_SKIP_KVM=1 \
		bash "${cli}" "$@"
}

cfg="${fix}/home/.config/immutablue/settings.yaml"
quadlet () { cat "${fix}/home/.config/containers/systemd/immutablue-windows-${1}.container"; }
setting () { N="${1}" yq -r ".services.windows.instances[strenv(N)].${2}" "${cfg}"; }
set_state () {
	grep -v "^immutablue-windows-${1} " "${fix}/states" > "${fix}/states.new"
	mv "${fix}/states.new" "${fix}/states"
	[[ "${2}" == "absent" ]] || printf 'immutablue-windows-%s %s\n' "${1}" "${2}" >> "${fix}/states"
}
make_socket () {
	mkdir -p "${fix}/runtime/${1}"
	python3 -I -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "${fix}/runtime/${1}/monitor.sock"
}

ok () { passed=$(( passed + 1 )); printf '  ok   %s\n' "$1"; }
bad () { failed=$(( failed + 1 )); printf '  FAIL %s\n' "$1" >&2; [[ -n "${2:-}" ]] && printf '       %s\n' "$2" >&2; }

# expect_exit NAME CODE CMD...
expect_exit () {
	local name="$1" want="$2" got
	shift 2
	"$@" > "${fix}/out" 2>&1
	got=$?
	if [[ "${got}" == "${want}" ]]; then ok "${name}"; else bad "${name}" "exit ${got}, want ${want}: $(tail -n3 "${fix}/out" | tr '\n' ' ')"; fi
}

# expect_in NAME NEEDLE TEXT
expect_in () {
	if grep -qF -- "$2" <<< "$3"; then ok "$1"; else bad "$1" "missing: $2"; fi
}

# expect_not_in NAME NEEDLE TEXT
expect_not_in () {
	if grep -qF -- "$2" <<< "$3"; then bad "$1" "unexpected: $2"; else ok "$1"; fi
}

echo "immutablue-windows CLI"

# ---------------------------------------------------------------- basics

expect_exit 'help exits 0' 0 run --help
expect_exit 'license exits 0' 0 run --license
expect_exit 'unknown command is a usage error' 2 run frobnicate
for c in create list info default clone rename remove start stop restart status logs web connect pause resume snapshot rollback autostart apply update doctor set edit password share app usb
do
	expect_exit "${c} --help exits 0" 0 run "${c}" --help
done
expect_exit 'no instance yet is an error' 1 run status

# ---------------------------------------------------------------- create

expect_exit 'create tools' 0 run create --name tools --cores 2 --ram 4G --disk 64G --network full --user zach --generate-password --no-start --yes
q="$(quadlet tools)"
expect_in 'quadlet: container name' 'ContainerName=immutablue-windows-tools' "${q}"
expect_in 'quadlet: web port' 'PublishPort=127.0.0.1:8006:8006' "${q}"
expect_in 'quadlet: rdp tcp' 'PublishPort=127.0.0.1:3389:3389/tcp' "${q}"
expect_in 'quadlet: rdp udp' 'PublishPort=127.0.0.1:3389:3389/udp' "${q}"
expect_in 'quadlet: cores' 'Environment=CPU_CORES=2' "${q}"
expect_in 'quadlet: ram' 'Environment=RAM_SIZE=4G' "${q}"
expect_in 'quadlet: kvm' 'AddDevice=/dev/kvm' "${q}"
expect_in 'quadlet: monitor socket' 'Environment=MONITOR=/run/imb/monitor.sock' "${q}"
expect_in 'quadlet: password via secret' 'Secret=immutablue-windows-tools-password,type=env,target=PASSWORD' "${q}"
expect_in 'quadlet: usb bus bind' 'Volume=/dev/bus/usb:/dev/bus/usb' "${q}"
expect_in 'quadlet: default share' "Volume=${fix}/home/Windows/tools:/shared" "${q}"
expect_in 'quadlet: storage' "Volume=${fix}/home/.local/share/immutablue/windows/tools/storage:/storage" "${q}"
expect_not_in 'quadlet: full network has no isolation hook' '_isolate' "${q}"
expect_not_in 'quadlet: password never in the unit' 'PASSWORD=' "$(grep -v '^Secret=' <<< "${q}")"
expect_not_in 'quadlet: no autostart by default' 'WantedBy=' "${q}"
expect_in 'secret created from stdin' 'podman secret create immutablue-windows-tools-password=' "$(cat "${fix}/trace")"
expect_in 'first instance becomes default' 'tools' "$(yq -r '.services.windows.default' "${cfg}")"
cred="${fix}/home/.config/immutablue/windows/tools/credentials"
if [[ "$(stat -c '%a' "${cred}")" == "600" ]]; then ok 'credentials are 0600'; else bad 'credentials are 0600'; fi
[[ -f "${fix}/home/.local/share/applications/immutablue-windows-tools.desktop" ]] && ok 'desktop entry written' || bad 'desktop entry written'
[[ -f "${fix}/home/.local/share/immutablue/windows/tools/oem/install.bat" ]] && ok 'OEM install.bat copied' || bad 'OEM install.bat copied'

expect_exit 'create flasher (isolated)' 0 run create --name flasher --version 11l --cores 4 --ram 6G --disk 48G --network isolated --generate-password --no-start --yes
q="$(quadlet flasher)"
expect_in 'second instance gets next web port' 'PublishPort=127.0.0.1:8007:8006' "${q}"
expect_in 'second instance gets next rdp port' 'PublishPort=127.0.0.1:3390:3389/tcp' "${q}"
expect_in 'isolated network installs the hook' "ExecStartPost=${cli} _isolate flasher" "${q}"
expect_in 'version passed through' 'Environment=VERSION="11l"' "${q}"

expect_exit 'create offline (none)' 0 run create --name offline --network none --disk 64G --generate-password --no-start --autostart --yes
q="$(quadlet offline)"
expect_in 'network none disables the NIC' 'Environment=NETWORK=N' "${q}"
expect_in 'autostart adds an install section' 'WantedBy=default.target' "${q}"

expect_exit 'create: bad name' 2 run create --name Bad_Name --yes --no-start
expect_exit 'create: duplicate name' 1 run create --name tools --yes --no-start
expect_exit 'create: too many cores' 2 run create --name x1 --cores 99 --yes --no-start
expect_exit 'create: too little ram' 2 run create --name x2 --ram 1G --yes --no-start
expect_exit 'create: too much ram' 2 run create --name x3 --ram 64G --yes --no-start
expect_exit 'create: disk below minimum' 2 run create --name x4 --disk 16G --yes --no-start
expect_exit 'create: bad network' 2 run create --name x5 --network wide --yes --no-start
expect_exit 'create: unknown version' 2 run create --name x6 --version 12 --yes --no-start
expect_exit 'create: name required without a terminal' 2 run create --no-start
expect_exit 'create: share with a colon refused' 2 run create --name x7 --share "c=${fix}/home/with:colon" --yes --no-start
if N=x7 yq -e '.services.windows.instances[strenv(N)]' "${cfg}" > /dev/null 2>&1; then bad 'failed create writes nothing'; else ok 'failed create writes nothing'; fi
expect_exit 'create with a share and usb' 0 run create --name extra --share "proj=${fix}/home/Projects:ro" --usb-port 3-2 --generate-password --no-start --yes
q="$(quadlet extra)"
expect_in 'create: read-only share mounted' "Volume=${fix}/home/Projects:/shared/proj:ro" "${q}"
expect_in 'create: permanent usb in ARGUMENTS' 'usb-host,bus=xhci.0,id=imb-p3-2,hostbus=3,hostport=2' "${q}"
: > "${fix}/trace"
expect_exit 'remove extra' 0 run -i extra remove --yes
[[ ! -e "${fix}/etc-udev/70-immutablue-windows-extra.rules" ]] && ok 'remove deletes the udev rule' || bad 'remove deletes the udev rule'
expect_in 'remove gives the node back to root' "${as_root}chown root:root -- ${fix}/devusb/003/005" "$(cat "${fix}/trace")"

# ---------------------------------------------------------------- set

expect_exit 'set cores' 0 run -i tools set cores 3
expect_in 'set cores reaches the unit' 'Environment=CPU_CORES=3' "$(quadlet tools)"
expect_exit 'set ram lowercase' 0 run -i tools set ram 6g
expect_in 'ram normalized' 'Environment=RAM_SIZE=6G' "$(quadlet tools)"
expect_exit 'set disk grows' 0 run -i tools set disk 96G
expect_exit 'set disk shrink refused' 2 run -i tools set disk 32G
expect_exit 'set network bogus' 2 run -i tools set network wide
expect_exit 'set unknown key' 2 run -i tools set colour blue
expect_exit 'set extra_args with a quote' 2 run -i tools set extra_args '-foo "bar"'
expect_exit 'set network isolated' 0 run -i tools set network isolated
expect_in 'isolation hook appears' '_isolate tools' "$(quadlet tools)"
expect_exit 'set network full' 0 run -i tools set network full
expect_exit 'autostart on' 0 run -i tools autostart on
expect_in 'autostart enables the unit' 'systemctl --user enable immutablue-windows-tools.service' "$(cat "${fix}/trace")"
expect_exit 'autostart off' 0 run -i tools autostart off

# A value that bypassed validation (hand edit) must not reach a unit.
N=tools yq -i '.services.windows.instances[strenv(N)].ram = "8G; rm -rf ~"' "${cfg}"
expect_exit 'tampered settings refused by apply' 1 run -i tools apply
N=tools yq -i '.services.windows.instances[strenv(N)].ram = "6G"' "${cfg}"
expect_exit 'apply after repair' 0 run -i tools apply

# ---------------------------------------------------------------- shares

expect_exit 'share add' 0 run -i tools share add projects "${fix}/home/Projects"
expect_in 'share mounted under /shared' "Volume=${fix}/home/Projects:/shared/projects" "$(quadlet tools)"
expect_exit 'share add read-only' 0 run -i tools share add fw "${fix}/home/Firmware" --ro
expect_in 'read-only share' "Volume=${fix}/home/Firmware:/shared/fw:ro" "$(quadlet tools)"
expect_exit 'duplicate share name' 2 run -i tools share add projects "${fix}/home/Firmware"
expect_exit 'sharing $HOME refused' 2 run -i tools share add home "${fix}/home"
expect_exit 'sharing / refused' 2 run -i tools share add root /
expect_exit 'sharing VM storage refused' 2 run -i tools share add disk "${fix}/home/.local/share/immutablue/windows/tools/storage"
expect_exit 'missing path refused' 2 run -i tools share add nope "${fix}/home/nope"
expect_exit 'bad share name' 2 run -i tools share add 'a b' "${fix}/home/Firmware"
expect_exit 'share list' 0 run -i tools share list
expect_exit 'share remove' 0 run -i tools share remove fw
expect_not_in 'removed share is unmounted' '/shared/fw' "$(quadlet tools)"
expect_exit 'share remove unknown' 1 run -i tools share remove fw

# ---------------------------------------------------------------- apps

expect_exit 'app add' 0 run -i tools app add notepad 'C:\Windows\notepad.exe'
[[ -f "${fix}/home/.local/share/applications/immutablue-windows-tools-notepad.desktop" ]] && ok 'app launcher written' || bad 'app launcher written'
expect_in 'app launcher runs the app' 'app run notepad' "$(cat "${fix}/home/.local/share/applications/immutablue-windows-tools-notepad.desktop")"
expect_exit 'app with a comma refused' 2 run -i tools app add bad 'C:\a,b.exe'
expect_exit 'app with a relative path refused' 2 run -i tools app add bad 'notepad.exe'
expect_exit 'duplicate app' 1 run -i tools app add notepad 'C:\Windows\notepad.exe'
expect_exit 'app remove' 0 run -i tools app remove notepad
[[ ! -f "${fix}/home/.local/share/applications/immutablue-windows-tools-notepad.desktop" ]] && ok 'app launcher removed' || bad 'app launcher removed'

# ---------------------------------------------------------------- usb

expect_exit 'usb list' 0 run usb list
list="$(cat "${fix}/out")"
expect_in 'usb list shows the receiver' '046d:c52b' "${list}"
expect_in 'usb list flags the hub' '[hub]' "${list}"
expect_not_in 'usb list skips root hubs' 'usb3' "${list}"

: > "${fix}/trace"
expect_exit 'permanent attach by port (stopped)' 0 run -i tools usb attach --port 3-2 --permanent --note "receiver"
rule="$(cat "${fix}/etc-udev/70-immutablue-windows-tools.rules" 2>/dev/null)"
expect_in 'port rule matches the socket' 'KERNEL=="3-2"' "${rule}"
expect_in 'rule hands the node to the user' "OWNER=\"$(id -un)\"" "${rule}"
expect_in 'rule is for usb devices only' 'ENV{DEVTYPE}=="usb_device"' "${rule}"
expect_in 'permanent port in ARGUMENTS' 'usb-host,bus=xhci.0,id=imb-p3-2,hostbus=3,hostport=2' "$(quadlet tools)"
expect_in 'udev reloaded' 'udevadm control --reload' "$(cat "${fix}/trace")"
expect_in 'udev re-triggered' 'udevadm trigger --action=change --subsystem-match=usb' "$(cat "${fix}/trace")"
expect_in 'rule written as root' "${as_root}install -D -m 0644" "$(cat "${fix}/trace")"
expect_not_in 'no hotplug while stopped' 'device_add' "$(cat "${fix}/trace")"

expect_exit 'permanent attach by id' 0 run -i tools usb attach --id 046D:C52B --permanent
expect_in 'id rule' 'ATTR{idVendor}=="046d", ATTR{idProduct}=="c52b"' "$(cat "${fix}/etc-udev/70-immutablue-windows-tools.rules")"
expect_in 'id in ARGUMENTS' 'id=imb-i046d_c52b,vendorid=0x046d,productid=0xc52b' "$(quadlet tools)"
expect_exit 'attach is idempotent' 0 run -i tools usb attach --port 3-2 --permanent
if [[ "$(setting tools 'usb | length')" == "2" ]]; then ok 'no duplicate usb entries'; else bad 'no duplicate usb entries' "$(setting tools usb)"; fi
SLOW_WRITER=1 expect_exit 'attach with a slow config reader' 0 run -i tools usb attach --port 3-2 --permanent
if [[ "$(setting tools 'usb | length')" == "2" ]]; then ok 'slow reader: no duplicate usb entries'; else bad 'slow reader: no duplicate usb entries' "$(setting tools usb)"; fi

expect_exit 'temporary attach needs a running instance' 1 run -i flasher usb attach --port 3-2
expect_exit 'invalid port refused' 2 run -i tools usb attach --port '3-2;reboot' --permanent
expect_exit 'invalid id refused' 2 run -i tools usb attach --id 'zz:zz' --permanent
expect_exit 'hub refused' 1 run -i tools usb attach --port 3-1 --permanent
expect_exit 'hub allowed with --force' 0 run -i tools usb attach --port 3-1 --permanent --force
expect_exit 'detach hub permanently' 0 run -i tools usb detach --port 3-1 --permanent
printf '/dev/sdz1 /mnt/stick vfat rw 0 0\n' > "${fix}/mounts"
expect_exit 'mounted storage refused' 1 run -i tools usb attach --port 3-4 --permanent
: > "${fix}/mounts"

# Temporary attach to a running instance goes through the monitor.
set_state flasher running
make_socket flasher
: > "${fix}/trace"
: > "${fix}/qtree"
set_state tools running
expect_exit 'device held by running tools refused' 1 run -i flasher usb attach --port 3-2
set_state tools stopped
: > "${fix}/trace"
expect_exit 'temporary attach (running)' 0 run -i flasher usb attach --port 3-2
expect_in 'hotplug via monitor' 'monitor device_add usb-host,bus=xhci.0,id=imb-p3-2,hostbus=3,hostport=2' "$(cat "${fix}/trace")"
expect_in 'temporary rule in /run' 'KERNEL=="3-2"' "$(cat "${fix}/run-udev/70-immutablue-windows-flasher.rules" 2>/dev/null)"
[[ ! -f "${fix}/etc-udev/70-immutablue-windows-flasher.rules" ]] && ok 'temporary attach writes no /etc rule' || bad 'temporary attach writes no /etc rule'
expect_in 'temporary attach recorded' "port	3-2" "$(cat "${fix}/runtime/flasher/usb-temporary" 2>/dev/null)"
expect_not_in 'temporary attach not in settings' '3-2' "$(setting flasher usb)"

printf '      dev: usb-host, id "imb-p3-2"\n' > "${fix}/qtree"
: > "${fix}/trace"
expect_exit 'detach temporary' 0 run -i flasher usb detach --port 3-2
expect_in 'unplug via monitor' 'monitor device_del imb-p3-2' "$(cat "${fix}/trace")"
expect_not_in 'node kept while another rule still grants it' "chown root:root -- ${fix}/devusb/003/005" "$(cat "${fix}/trace")"
[[ ! -e "${fix}/run-udev/70-immutablue-windows-flasher.rules" ]] && ok 'temporary rule removed' || bad 'temporary rule removed'
expect_exit 'detach something not attached' 1 run -i flasher usb detach --port 3-2

: > "${fix}/qtree"
: > "${fix}/trace"
MONITOR_FAIL=1 expect_exit 'QEMU refusal is reported' 1 run -i flasher usb attach --port 3-2
expect_not_in 'failed hotplug not recorded' '3-2' "$(cat "${fix}/runtime/flasher/usb-temporary" 2>/dev/null)"
[[ ! -e "${fix}/run-udev/70-immutablue-windows-flasher.rules" ]] && ok 'failed hotplug leaves no rule' || bad 'failed hotplug leaves no rule'
set_state flasher stopped

SLOW_WRITER=1 expect_exit 'detach permanent port removes config (slow reader)' 0 run -i tools usb detach --port 3-2 --permanent
expect_not_in 'port gone from ARGUMENTS' 'imb-p3-2' "$(quadlet tools)"
: > "${fix}/trace"
expect_exit 'detach last permanent' 0 run -i tools usb detach --id 046d:c52b --permanent
expect_in 'last grant gone: node back to root' "${as_root}chown root:root -- ${fix}/devusb/003/005" "$(cat "${fix}/trace")"
[[ ! -e "${fix}/etc-udev/70-immutablue-windows-tools.rules" ]] && ok 'rule file removed with the last device' || bad 'rule file removed with the last device'

# ---------------------------------------------------------------- isolation hook

# No pipeline may end in a grep that stops early: see win_grep_all.
early="$(grep -nE '\|[[:space:]]*grep +(-[a-zA-Z]+ +)*-[a-zA-Z]*[qm]' "${cli}")"
if [[ -z "${early}" ]]; then ok 'no early-exit grep in a pipeline'; else bad 'no early-exit grep in a pipeline' "${early}"; fi

: > "${fix}/trace"
: > "${fix}/iptables"
expect_exit 'isolate installs the firewall rule' 0 run _isolate flasher
expect_in 'isolate drops new forwarded connections' 'iptables -I FORWARD 1 -i docker ! -o docker -m conntrack --ctstate NEW -m comment --comment IMMUTABLUE_ISOLATE -j DROP' "$(cat "${fix}/trace")"
: > "${fix}/trace"
expect_exit 'isolate is idempotent' 0 run _isolate flasher
expect_not_in 'no second rule' 'iptables -I' "$(cat "${fix}/trace")"
printf -- '-A FORWARD -j %s\n' A B C >> "${fix}/iptables"
: > "${fix}/trace"
SLOW_WRITER=1 expect_exit 'isolate with a slow rule listing' 0 run _isolate flasher
expect_not_in 'slow listing: no second rule' 'iptables -I' "$(cat "${fix}/trace")"
: > "${fix}/iptables"
IPT_FAIL=1 expect_exit 'isolate fails closed' 1 run _isolate flasher
expect_exit 'isolate rejects bad names' 2 run _isolate 'x;y'

# ---------------------------------------------------------------- lifecycle commands

expect_exit 'list' 0 run list
expect_in 'list shows instances' 'flasher' "$(cat "${fix}/out")"
expect_exit 'status (stopped)' 0 run -i tools status
expect_exit 'info' 0 run -i tools info
expect_exit 'several instances and no -i uses the default' 0 run status
expect_exit 'default set' 0 run default flasher
expect_in 'default changed' 'flasher' "$(yq -r '.services.windows.default' "${cfg}")"
expect_exit 'default unknown' 1 run default nope
expect_exit 'unknown instance' 1 run -i nope status
expect_exit 'connect to network=none refused' 1 run -i offline connect

# ---------------------------------------------------------------- pause / resume

expect_in 'quadlet resumes a paused guest before stopping' "ExecStop=-${cli} _resume tools" "$(quadlet tools)"
expect_exit 'pause a stopped instance refused' 1 run -i tools pause
set_state tools running
make_socket tools
echo running > "${fix}/vmstatus"
: > "${fix}/trace"
expect_exit 'pause' 0 run -i tools pause
expect_in 'pause sends stop to QEMU' 'monitor stop' "$(cat "${fix}/trace")"
expect_exit 'status (paused)' 0 run -i tools status
expect_in 'status shows paused' 'tools: paused' "$(cat "${fix}/out")"
expect_in 'status does not probe RDP while paused' 'frozen while paused' "$(cat "${fix}/out")"
expect_exit 'list (paused)' 0 run list
expect_in 'list shows paused' 'paused' "$(grep tools "${fix}/out")"
: > "${fix}/trace"
expect_exit 'pause twice is fine' 0 run -i tools pause
expect_not_in 'no second stop' 'monitor stop' "$(cat "${fix}/trace")"
expect_exit '_resume hook resumes' 0 run _resume tools
expect_in '_resume sends cont' 'monitor cont' "$(cat "${fix}/trace")"
expect_exit '_resume ignores bad names' 0 run _resume 'x;y'
expect_exit 'resume when not paused is fine' 0 run -i tools resume
run -i tools pause > /dev/null 2>&1
expect_exit 'resume' 0 run -i tools resume
[[ "$(cat "${fix}/vmstatus")" == "running" ]] && ok 'resume leaves the guest running' || bad 'resume leaves the guest running'
set_state tools stopped
expect_exit 'resume a stopped instance refused' 1 run -i tools resume

# ---------------------------------------------------------------- snapshots

st="${fix}/home/.local/share/immutablue/windows/tools/storage"
snaps="${fix}/home/.local/share/immutablue/windows/tools/snapshots"
printf 'disk-v1' > "${st}/data.img"
printf 'vars-v1' > "${st}/windows.vars"
printf 'iso' > "${st}/win11x64.iso"
expect_exit 'snapshot before install refused' 1 run -i flasher snapshot create --yes
expect_exit 'snapshot bad name' 2 run -i tools snapshot create 'a b' --yes
expect_exit 'snapshot note too long' 2 run -i tools snapshot create n1 --note "$(printf 'x%.0s' {1..201})" --yes
expect_exit 'snapshot create' 0 run -i tools snapshot create s1 --note 'first one' --yes
[[ "$(cat "${snaps}/s1/storage/data.img" 2>/dev/null)" == "disk-v1" ]] && ok 'snapshot copies the disk' || bad 'snapshot copies the disk'
[[ -f "${snaps}/s1/storage/windows.vars" ]] && ok 'snapshot copies UEFI vars' || bad 'snapshot copies UEFI vars'
[[ ! -e "${snaps}/s1/storage/win11x64.iso" ]] && ok 'snapshot skips the install ISO' || bad 'snapshot skips the install ISO'
expect_in 'snapshot records the note' 'first one' "$(yq -r '.note' "${snaps}/s1/snapshot.yaml")"
expect_in 'snapshot records kind cold' 'cold' "$(yq -r '.kind' "${snaps}/s1/snapshot.yaml")"
expect_in 'snapshot records the disk size' '96G' "$(yq -r '.disk' "${snaps}/s1/snapshot.yaml")"
# Ask the filesystem rather than go by its name: overlayfs (CI) reflinks when
# the filesystem below it does, and XFS can be made without reflinks.
if cp --reflink=always -- "${st}/data.img" "${fix}/reflink-probe" 2>/dev/null
then
	expect_in 'snapshot is a reflink here' 'reflink' "$(yq -r '.copy' "${snaps}/s1/snapshot.yaml")"
else
	expect_in 'snapshot falls back to a full copy here' 'full' "$(yq -r '.copy' "${snaps}/s1/snapshot.yaml")"
fi
rm -f -- "${fix}/reflink-probe"
expect_exit 'duplicate snapshot refused' 1 run -i tools snapshot create s1 --yes
expect_exit 'snapshot without a name' 0 run -i tools snapshot create --yes
expect_exit 'two unnamed snapshots in one second' 0 run -i tools snapshot create --yes
[[ "$(find "${snaps}" -mindepth 1 -maxdepth 1 -name '2*' | wc -l)" == "2" ]] && ok 'unnamed snapshots get distinct names' || bad 'unnamed snapshots get distinct names'

set_state tools running
echo running > "${fix}/vmstatus"
expect_exit 'snapshot of a running instance needs --live' 1 run -i tools snapshot create r1 --yes
: > "${fix}/trace"
expect_exit 'live snapshot' 0 run -i tools snapshot create live1 --live --yes
expect_in 'live snapshot pauses' 'monitor stop' "$(cat "${fix}/trace")"
expect_in 'live snapshot resumes' 'monitor cont' "$(cat "${fix}/trace")"
expect_in 'live snapshot kind' 'live' "$(yq -r '.kind' "${snaps}/live1/snapshot.yaml")"
echo paused > "${fix}/vmstatus"
: > "${fix}/trace"
expect_exit 'live snapshot of a paused instance' 0 run -i tools snapshot create live2 --live --yes
expect_not_in 'paused instance stays paused' 'monitor cont' "$(cat "${fix}/trace")"
echo running > "${fix}/vmstatus"
expect_exit 'rollback of a running instance without a terminal refused' 1 run -i tools rollback s1
set_state tools stopped

expect_exit 'snapshot list' 0 run -i tools snapshot list
expect_in 'list shows the snapshot' 's1' "$(cat "${fix}/out")"
expect_in 'list shows the note' 'first one' "$(cat "${fix}/out")"
expect_exit 'snapshot with no subcommand lists' 0 run -i tools snapshot
expect_exit 'info counts snapshots' 0 run -i tools info
expect_in 'info shows snapshots' 'snapshots:  5' "$(cat "${fix}/out")"

printf 'disk-v2' > "${st}/data.img"
N=tools yq -i '.services.windows.instances[strenv(N)].disk = "64G"' "${cfg}"
expect_exit 'rollback unknown refused' 1 run -i tools rollback nope --yes
expect_exit 'rollback without --yes and no terminal refused' 1 run -i tools rollback s1
expect_exit 'rollback' 0 run -i tools rollback s1 --yes
[[ "$(cat "${st}/data.img")" == "disk-v1" ]] && ok 'rollback restores the disk' || bad 'rollback restores the disk'
[[ -f "${st}/win11x64.iso" ]] && ok 'rollback keeps the install ISO' || bad 'rollback keeps the install ISO'
[[ ! -e "${st}.previous" && ! -e "${st}.rollback" ]] && ok 'rollback leaves no temporary folders' || bad 'rollback leaves no temporary folders'
backup="$(find "${snaps}" -mindepth 1 -maxdepth 1 -name 'pre-rollback-*' | head -n1)"
[[ -n "${backup}" && "$(cat "${backup}/storage/data.img")" == "disk-v2" ]] && ok 'rollback keeps the previous disk as a snapshot' || bad 'rollback keeps the previous disk as a snapshot'
expect_in 'rollback grows the disk setting back' '96G' "$(setting tools disk)"
expect_exit 'rollback again in the same second' 0 run -i tools rollback s1 --yes
[[ "$(find "${snaps}" -mindepth 1 -maxdepth 1 -name 'pre-rollback-*' | wc -l)" == "2" ]] && ok 'each rollback keeps its own backup' || bad 'each rollback keeps its own backup'
printf 'disk-v3' > "${st}/data.img"
expect_exit 'rollback --no-backup' 0 run -i tools rollback live1 --no-backup --yes
[[ "$(find "${snaps}" -mindepth 1 -maxdepth 1 -name 'pre-rollback-*' | wc -l)" == "2" ]] && ok '--no-backup takes no backup' || bad '--no-backup takes no backup'
[[ -d "${fix}/home/.local/share/Trash/files/storage.previous" ]] && ok '--no-backup trashes the old disk' || bad '--no-backup trashes the old disk'

expect_exit 'snapshot delete without --yes and no terminal refused' 1 run -i tools snapshot delete s1
expect_exit 'snapshot delete' 0 run -i tools snapshot delete s1 --yes
[[ ! -e "${snaps}/s1" && -d "${fix}/home/.local/share/Trash/files/s1" ]] && ok 'snapshot delete trashes it' || bad 'snapshot delete trashes it'
expect_exit 'snapshot delete unknown' 1 run -i tools snapshot delete s1 --yes
expect_exit 'snapshot unknown subcommand' 2 run -i tools snapshot frob

# ---------------------------------------------------------------- clone / rename / remove

mkdir -p "${fix}/home/.local/share/immutablue/windows/tools/storage"
printf 'disk' > "${fix}/home/.local/share/immutablue/windows/tools/storage/data.img"
set_state tools running
expect_exit 'clone a running instance refused' 1 run clone tools tools2
set_state tools stopped
expect_exit 'clone' 0 run clone tools tools2
[[ -f "${fix}/home/.local/share/immutablue/windows/tools2/storage/data.img" ]] && ok 'clone copies the disk' || bad 'clone copies the disk'
if [[ "$(setting tools2 'usb | length')" == "0" ]]; then ok 'clone drops usb devices'; else bad 'clone drops usb devices'; fi
expect_in 'clone gets its own port' '127.0.0.1:8009:8006' "$(quadlet tools2)"
expect_exit 'clone onto existing refused' 1 run clone tools flasher

expect_exit 'rename' 0 run rename tools2 tools3
[[ -f "${fix}/home/.config/containers/systemd/immutablue-windows-tools3.container" && ! -f "${fix}/home/.config/containers/systemd/immutablue-windows-tools2.container" ]] \
	&& ok 'rename moves the unit' || bad 'rename moves the unit'
[[ -f "${fix}/home/.local/share/immutablue/windows/tools3/storage/data.img" ]] && ok 'rename moves the disk' || bad 'rename moves the disk'

expect_exit 'remove without --yes and no terminal refused' 1 run -i tools3 remove
expect_exit 'remove' 0 run -i tools3 remove --yes
if N=tools3 yq -e '.services.windows.instances[strenv(N)]' "${cfg}" > /dev/null 2>&1; then bad 'remove drops settings'; else ok 'remove drops settings'; fi
[[ -d "${fix}/home/.local/share/Trash/files/tools3" ]] && ok 'remove trashes the disk' || bad 'remove trashes the disk'
[[ -f "${fix}/home/.local/share/Trash/info/tools3.trashinfo" ]] && ok 'trash entry has info' || bad 'trash entry has info'

# ---------------------------------------------------------------- generated units parse

generator=""
for candidate in /usr/libexec/podman/quadlet /usr/lib/podman/quadlet
do
	[[ -x "${candidate}" ]] && generator="${candidate}" && break
done
if [[ -n "${generator}" ]]
then
	out="$(QUADLET_UNIT_DIRS="${fix}/home/.config/containers/systemd" "${generator}" -dryrun -user 2>&1)"
	if [[ $? -eq 0 ]] && grep -q 'immutablue-windows-flasher.service' <<< "${out}" && ! grep -qi 'error\|unsupported' <<< "${out}"
	then
		ok 'podman quadlet accepts the generated units'
	else
		bad 'podman quadlet accepts the generated units' "$(grep -i 'error\|unsupported' <<< "${out}" | head -n3)"
	fi
else
	printf '  skip podman quadlet generator not installed\n'
fi

echo
echo "Passed: ${passed}"
echo "Failed: ${failed}"
if (( failed > 0 ))
then
	echo "RESULT: FAILED"
	exit 1
fi
echo "RESULT: PASSED"
