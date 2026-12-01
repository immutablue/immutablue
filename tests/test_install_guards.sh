#!/bin/bash
# The checks that keep the installers off a disk in use, and deliver.sh from
# deleting through a mountpoint, run on the real functions with stub tools.
# Every stub writes a line at a time with a pause, so a reader that stops at
# its first match ('cmd | grep -q' under pipefail) reads the match as a miss.
# Nothing here touches a disk: the destructive commands are stubs too.
# SPDX-License-Identifier: AGPL-3.0-or-later
set -uo pipefail

case "${1:-}" in
	-h|--help) echo 'Usage: tests/test_install_guards.sh'; echo 'Example: tests/test_install_guards.sh'; exit 0 ;;
	--license) echo 'AGPL-3.0-or-later'; exit 0 ;;
	*) ;;
esac

root="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")/.." > /dev/null && pwd)"
fix="$(mktemp -d)"
trap 'rm -rf "${fix}"' EXIT
passed=0
failed=0
ok () { passed=$(( passed + 1 )); printf '  ok   %s\n' "$1"; }
bad () { failed=$(( failed + 1 )); printf '  FAIL %s (%s)\n' "$1" "$2" >&2; }

# One function's text from a script, or nothing.
func () { sed -n "/^${2} \{0,1\}() {/,/^}/p" "${root}/${1}"; }

# Stubs print ${fix}/<name>.out slowly, or fail when ${fix}/<name>.fail exists.
mkdir -p "${fix}/bin"
for tool in zpool mount swapctl lsblk lsinitrd
do
	cat > "${fix}/bin/${tool}" <<MOCK
#!/bin/bash
[[ "${tool} \$*" != "zpool list"* ]] || exit 1
[[ ! -e "${fix}/${tool}.fail" ]] || exit 1
while IFS= read -r line; do printf '%s\n' "\${line}" 2>/dev/null || exit 141; sleep 0.05; done < "${fix}/${tool}.out"
MOCK
done
for tool in geom bectl podman geli modprobe chflags
do
	printf '#!/bin/bash\nexit 0\n' > "${fix}/bin/${tool}"
done
chmod +x "${fix}/bin/"*

reset () {
	rm -f "${fix}/"*.fail
	printf '  pool: zroot\n state: ONLINE\nconfig:\n\tNAME STATE\n\tzroot ONLINE\n\t  ada9p4 ONLINE 0 0 0\nerrors: none\nend\n' > "${fix}/zpool.out"
	printf '/dev/ada9p1 on /boot/efi (msdosfs)\nzroot/a on /a (zfs)\nzroot/b on /b (zfs)\n' > "${fix}/mount.out"
	printf 'Device: 1024-blocks Used:\n/dev/ada9p3 1 0\nend\n' > "${fix}/swapctl.out"
	printf '\n\n\n' > "${fix}/lsblk.out"
	: > "${fix}/lsinitrd.out"
}

# in_script CODE...: run extracted code under the scripts' own shell options.
in_script () {
	PATH="${fix}/bin:${PATH}" bash -c "set -euo pipefail; log () { printf '%s\n' \"\$*\"; }; $1" > "${fix}/out" 2>&1
}

# expect NAME CODE MESSAGE SCRIPT
expect () {
	local got=0
	in_script "$4" || got=$?
	if [[ "${got}" == "$2" ]] && [[ "$(< "${fix}/out")" == *"$3"* ]]
	then
		ok "$1"
	else
		bad "$1" "exit ${got}, want $2 '$3': $(tr '\n' ' ' < "${fix}/out")"
	fi
}

# ------------------------------------------------ freebsd-be/install-disk.sh

check="$(func backends/freebsd-be/install-disk.sh check_disk); check_disk ada0 || exit \$?"
reset
expect 'install-disk: an idle disk is accepted' 0 '' "${check}"
sed -i 's/ada9p4/ada0p4/' "${fix}/zpool.out"
expect 'install-disk: a pool member is refused' 2 'belongs to an imported pool' "${check}"
reset
sed -i 's/ada9p4/ada0p4.eli/' "${fix}/zpool.out"
expect 'install-disk: an encrypted pool member is refused' 2 'belongs to an imported pool' "${check}"
reset
sed -i 's/ada9/ada0/' "${fix}/mount.out"
expect 'install-disk: a mounted disk is refused' 2 'has mounted partitions' "${check}"
reset
sed -i 's/ada9/ada0/' "${fix}/swapctl.out"
expect 'install-disk: a swap disk is refused' 2 'has active swap' "${check}"
reset
sed -i 's/ada9/ada00/' "${fix}/mount.out" "${fix}/zpool.out" "${fix}/swapctl.out"
expect 'install-disk: a disk with a longer name does not match' 0 '' "${check}"
for tool in zpool mount swapctl
do
	reset
	: > "${fix}/${tool}.fail"
	expect "install-disk: refuses when ${tool} fails" 2 'cannot tell' "${check}"
done

# ------------------------------------------------------ freebsd-be/deliver.sh

# cleanup_case NAME kept|deleted
cleanup_case () {
	local work="${fix}/work"
	mkdir -p "${work}/be"
	: > "${work}/be/precious"
	in_script "be=''; cid=''; staged=0; work='${work}'; $(func backends/freebsd-be/deliver.sh cleanup); cleanup" || true
	local state="deleted"
	[[ ! -e "${work}/be/precious" ]] || state="kept"
	if [[ "${state}" == "$2" ]]; then ok "$1"; else bad "$1" "${state}"; fi
	rm -rf "${work}"
}
reset
cleanup_case 'deliver: an unmounted work directory is removed' deleted
reset
sed -i "1i zroot/ROOT/x on ${fix}/work/be (zfs)" "${fix}/mount.out"
cleanup_case 'deliver: nothing is deleted through a mountpoint' kept
reset
: > "${fix}/mount.fail"
cleanup_case 'deliver: nothing is deleted when mount fails' kept

# --------------------------------- fedora-bootc/live/immutablue-zfs-install.sh

# The disk loop of validate(), with the block device test satisfied.
# shellcheck disable=SC2016  # matching the script text, not expanding it
loop="$(func backends/fedora-bootc/live/immutablue-zfs-install.sh validate \
	| sed -n '/for disk in "${DISKS\[@\]}"/,/^    done/p' | sed '/-b "${disk}"/d')"
if grep -q lsblk <<< "${loop}"; then ok 'zfs-install: disk loop found'; else bad 'zfs-install: disk loop found' 'the script changed shape'; fi
loop="DISKS=(/dev/vda); ${loop}"
reset
expect 'zfs-install: an idle disk is accepted' 0 '' "${loop}"
printf '/boot\n\n/home\n' > "${fix}/lsblk.out"
expect 'zfs-install: a mounted disk is refused' 2 'has mounted filesystems' "${loop}"
printf '\n\n[SWAP]\n' > "${fix}/lsblk.out"
expect 'zfs-install: a swap disk is refused' 2 'has mounted filesystems' "${loop}"
: > "${fix}/lsblk.fail"
expect 'zfs-install: refuses when lsblk fails' 2 'cannot tell' "${loop}"

# ------------------------------------------------- fedora-bootc/live/assemble.sh

# The initramfs check, up to the GRUB menu that follows it.
initrd="$(sed -n '/^# Read whole first/,/^# ----/p; /^if lsinitrd/,/^fi/p' "${root}/backends/fedora-bootc/live/assemble.sh")"
if grep -q lsinitrd <<< "${initrd}"; then ok 'live ISO: initramfs check found'; else bad 'live ISO: initramfs check found' 'the script changed shape'; fi
reset
printf 'bash\nsystemd\ndmsquash-live\n' > "${fix}/lsinitrd.out"
expect 'live ISO: an initramfs without zfs passes' 0 '' "${initrd}"
printf 'bash\nzfs\nsystemd\ndmsquash-live\n' > "${fix}/lsinitrd.out"
expect 'live ISO: a leftover zfs module stops the build' 1 'still contains the zfs module' "${initrd}"
: > "${fix}/lsinitrd.fail"
expect 'live ISO: an unreadable initramfs stops the build' 1 'cannot list' "${initrd}"

# ------------------------------------------------------------------- no return

# The multi-write producers the audit found must not come back in these files.
while IFS= read -r file
do
	early="$(grep -nE '\|[[:space:]]*grep +(-[a-zA-Z]+ +)*-[a-zA-Z]*q' "${root}/${file}" | grep -vE '^[0-9]+:[[:space:]]*#')"
	if [[ -z "${early}" ]]; then ok "${file}: no early-exit grep"; else bad "${file}: no early-exit grep" "${early}"; fi
done <<'FILES'
backends/freebsd-be/install-disk.sh
backends/freebsd-be/deliver.sh
backends/fedora-bootc/live/immutablue-zfs-install.sh
backends/fedora-bootc/live/assemble.sh
artifacts/overrides/usr/libexec/immutablue/immutablue-agents
artifacts/overrides/usr/libexec/immutablue/immutablue-crash
artifacts/overrides/usr/libexec/immutablue/immutablue-doctor
FILES

printf '%d passed, %d failed\n' "${passed}" "${failed}"
(( failed == 0 ))
