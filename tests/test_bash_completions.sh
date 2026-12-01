#!/bin/bash
# Every command Immutablue ships has a bash completion, it loads silently and
# registers itself, it offers the commands the program really has, and the
# profile script loads all of them without the bash-completion package.
# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck disable=SC2016,SC2013 # SC2016: expanded by the inner bash; SC2013: words are wanted
set -uo pipefail
case "${1:-}" in
	-h|--help)
		echo 'Usage: bash tests/test_bash_completions.sh'
		echo 'Example: bash tests/test_bash_completions.sh'
		exit 0
		;;
	--license) echo 'AGPL-3.0-or-later'; exit 0 ;;
	'') ;;
	*) exit 2 ;;
esac

root="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")/.." > /dev/null && pwd)"
fix="$(mktemp -d)"
trap 'rm -rf "${fix}"' EXIT
passed=0
failed=0
comp_dir="usr/share/bash-completion/completions"
trees=("${root}"/artifacts/overrides "${root}"/artifacts/overrides_* "${root}"/backends/*/overrides)

check () {
	local label="${1}"
	shift
	if "$@"
	then
		passed=$((passed + 1))
	else
		failed=$((failed + 1))
		echo "FAIL: ${label}"
	fi
}

# What completing WORDS... offers, with a clean environment and no helpers.
# stdin is /dev/null: bash reads the profile when it looks like a remote shell.
offered () {
	local file="${1}"
	shift
	env -i PATH="${fix}/bin:/usr/bin:/bin" HOME="${fix}/home" bash --norc -c '
		source "$1" || exit 1
		shift
		COMP_WORDS=("$@"); COMP_CWORD=$(( $# - 1 )); COMPREPLY=()
		spec="$(complete -p "$1")" || exit 1
		fn="${spec#*-F }"
		[[ "${spec}" == *"-F "* ]] && "${fn%% *}"
		printf "%s\n" "${COMPREPLY[@]}"' _ "${file}" "$@" < /dev/null 2>/dev/null
}

offers () {
	local want="${1}"
	shift
	offered "$@" | grep -xF -- "${want}" > /dev/null
}

loads_silently () {
	[[ -z "$(env -i PATH=/usr/bin:/bin bash --norc -c 'source "$1"; complete -p "$2" > /dev/null' _ "${1}" "${2}" < /dev/null 2>&1)" ]]
}

mkdir -p "${fix}/bin" "${fix}/home/.config/immutablue"
printf '#!/bin/bash\nprintf "bash-5.3.0-2.fc45.x86_64\\nbash-color\\nzsh\\n"\n' > "${fix}/bin/immutablue-backend"
chmod +x "${fix}/bin/immutablue-backend"
printf 'services:\n  kali:\n    tier: full\n' > "${fix}/home/.config/immutablue/settings.yaml"
if [[ -x /home/linuxbrew/.linuxbrew/bin/yq && ! -x /usr/bin/yq ]]
then
	ln -s /home/linuxbrew/.linuxbrew/bin/yq "${fix}/bin/yq"
fi

# Every shipped command, in every override tree.
for tree in "${trees[@]}"
do
	for cmd in "${tree}"/usr/bin/{immutablue,immutablue-*,kuberblue}
	do
		[[ -f "${cmd}" ]] || continue
		name="${cmd##*/}"
		file="${tree}/${comp_dir}/${name}"
		check "${name} has a completion" test -f "${file}"
		[[ -f "${file}" ]] || continue
		check "${name} completion parses" bash -n "${file}"
		check "${name} completion loads silently and registers" loads_silently "${file}" "${name}"
	done
done

common="${root}/artifacts/overrides"
comp="${common}/${comp_dir}"

# Commands documented by a program must be offered, so adding one without
# updating its completion fails here.
for verb in $(sed -n 's/^VERB_LIST="\(.*\)"/\1/p' "${common}/usr/bin/immutablue-backend")
do
	check "backend offers ${verb}" offers "${verb}" "${comp}/immutablue-backend" immutablue-backend ""
done
modes="$(sed -n 's/.*<\(on_boot|[^>]*\)>.*/\1/p' "${common}/usr/bin/immutablue-script-orchestrator")"
check "orchestrator modes found" test -n "${modes}"
for mode in ${modes//|/ }
do
	check "orchestrator offers ${mode}" offers "${mode}" "${comp}/immutablue-script-orchestrator" immutablue-script-orchestrator ""
done
help_commands () {
	# First word(s) of each "#   command   text" line; "a | b" lists several.
	awk '/^# Commands:|^# Instances:/ { on = 1; next } /^# Options:/ { on = 0 }
		on && /^#   [a-z]/ { print $2; i = 3; while ($i == "|") { print $(i + 1); i += 2 } }' "${1}" | sort -u
}
for name in immutablue-kali immutablue-windows
do
	commands="$(help_commands "${common}/usr/bin/${name}")"
	check "${name} commands found" test "$(wc -l <<< "${commands}")" -ge 8
	for cmd in ${commands}
	do
		[[ "${cmd}" =~ ^[a-z-]+$ ]] || continue
		check "${name} offers ${cmd}" offers "${cmd}" "${comp}/${name}" "${name}" ""
	done
done
kube="${root}/artifacts/overrides_kuberblue"
for cmd in $(sed -n '/^Commands:/,/^EOF/s/^  \([a-z][a-z-]*\).*/\1/p' "${kube}/usr/bin/kuberblue")
do
	check "kuberblue offers ${cmd}" offers "${cmd}" "${kube}/${comp_dir}/kuberblue" kuberblue ""
done
bsd="${root}/backends/freebsd-be/overrides"
for cmd in setup status mount shell run chroot brew-setup box
do
	check "linux offers ${cmd}" offers "${cmd}" "${bsd}/${comp_dir}/immutablue-linux" immutablue-linux ""
done

check "backend has-pkg" test "$(offered "${comp}/immutablue-backend" immutablue-backend has-pkg ba | paste -sd' ')" = "bash bash-color"
check "settings path" offers .services.kali.tier "${comp}/immutablue-settings" immutablue-settings .services.k
check "settings takes one path" test -z "$(offered "${comp}/immutablue-settings" immutablue-settings .a "")"
check "libvirt status" offers status "${comp}/immutablue-libvirt-manager" immutablue-libvirt-manager --dry-run ""
check "libvirt stops after its command" test -z "$(offered "${comp}/immutablue-libvirt-manager" immutablue-libvirt-manager status "")"
check "update offers nothing" test -z "$(offered "${comp}/immutablue-update" immutablue-update "")"
cyan="${root}/artifacts/overrides_cyan/${comp_dir}/immutablue-nvidia-setup"
check "nvidia drivers" offers 580 "${cyan}" immutablue-nvidia-setup --driver ""

# The profile script, with its paths pointed at a fixture holding every
# variant's completions. `complete -p` after it must know each command.
mkdir -p "${fix}/completions"
for tree in "${trees[@]}"
do
	[[ -d "${tree}/${comp_dir}" ]] && cp "${tree}/${comp_dir}"/* "${fix}/completions/"
done
: > "${fix}/completions/unrelated"
echo 'echo SOURCED-UNRELATED' > "${fix}/completions/unrelated"
sed -e "s#/usr/share/bash-completion/completions#${fix}/completions#g" \
	-e 's#/home/linuxbrew#/nonexistent#g' \
	"${common}/etc/profile.d/25-immutablue.sh" > "${fix}/profile.sh"
profile () {
	# $1: bash flags, $2: what the setting reads as
	printf '#!/bin/bash\n[[ "$1" == *enable_immutablue_bash_completions ]] && echo "%s"\nexit 0\n' "${2}" > "${fix}/bin/immutablue-settings"
	chmod +x "${fix}/bin/immutablue-settings"
	env -i PATH="${fix}/bin:/usr/bin:/bin" HOME="${fix}/home" bash --norc --noprofile "${1}" \
		'source "$0"; complete -p' "${fix}/profile.sh" < /dev/null 2>/dev/null
}
on="$(profile -ic true)"
for file in "${fix}/completions"/*
do
	name="${file##*/}"
	[[ "${name}" == unrelated ]] && continue
	check "profile loads ${name}" grep -Eq " ${name}\$" <<< "${on}"
done
check "profile loads only Immutablue's" bash -c '! grep -q SOURCED-UNRELATED <<< "$1"' _ "${on}"
check "an unset setting means on" grep -q immutablue-kali <<< "$(profile -ic '')"
check "false turns it off" bash -c '! grep -q immutablue- <<< "$1"' _ "$(profile -ic false)"
check "scripts do not load them" bash -c '! grep -q immutablue- <<< "$1"' _ "$(profile -c true)"

echo "bash completions: ${passed} passed, ${failed} failed"
[[ "${failed}" -eq 0 ]]
