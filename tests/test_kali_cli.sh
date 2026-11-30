#!/bin/bash
# Drive immutablue-kali against a stub podman and check the arguments it
# produces and the mistakes it refuses. Nothing here touches real containers.
# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck disable=SC2016,SC2088 # literals are expanded by the stubs and the CLI
set -uo pipefail
case "${1:-}" in
	-h|--help)
		echo 'Usage: bash tests/test_kali_cli.sh'
		echo 'Example: bash tests/test_kali_cli.sh'
		exit 0
		;;
	--license) echo 'AGPL-3.0-or-later'; exit 0 ;;
	'') ;;
	*) exit 2 ;;
esac

root="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")/.." > /dev/null && pwd)"
cli="${root}/artifacts/overrides/usr/bin/immutablue-kali"
fix="$(mktemp -d)"
trap 'rm -rf "${fix}"' EXIT
passed=0
failed=0
out=""
rc=0

mkdir -p "${fix}/bin" "${fix}/home"
export TRACE="${fix}/trace" FIX="${fix}" HOME="${fix}/home"
export IMMUTABLUE_KALI_LIB_DIR="${root}/artifacts/overrides/usr/libexec/immutablue/kali"
export PATH="${fix}/bin:${PATH}"

# Containers are lines of "name label" in $FIX/containers; images are names.
cat > "${fix}/bin/podman" <<'MOCK'
#!/bin/bash
printf 'podman %s\n' "$*" >> "${TRACE}"
case "$1 ${2:-}" in
	"container exists") grep -q "^$3 " "${FIX}/containers" ;;
	"container inspect") awk -v n="${*: -1}" '$1 == n { print $2; f = 1 } END { exit !f }' "${FIX}/containers" ;;
	"image exists") grep -qx "$3" "${FIX}/images" ;;
	"ps "*)
		# Real podman rejects `index .Labels` here: ps labels are not a map.
		[[ "$*" == *'{{.Label '* ]] || exit 125
		echo 'acme|localhost/immutablue-kali:full|Up 2 minutes'
		;;
	"build "*) exit "${BUILD_RC:-0}" ;;
	"exec "*) printf 'output\n'; exit "${EXEC_RC:-0}" ;;
esac
MOCK
cat > "${fix}/bin/immutablue-settings" <<'MOCK'
#!/bin/bash
case "$1" in
	*.workspace_root) echo "${SET_ROOT:-null}" ;;
	*.tier) echo "${SET_TIER:-null}" ;;
	*) echo null ;;
esac
MOCK
# The suite may run as root in CI; the CLI refuses root on purpose.
printf '#!/bin/bash\necho "${FAKE_UID:-1000}"\n' > "${fix}/bin/id"
printf '#!/bin/bash\necho "${FAKE_OS:-Linux}"\n' > "${fix}/bin/uname"
chmod +x "${fix}/bin/"*

reset () {
	: > "${TRACE}"
	: > "${fix}/containers"
	echo "localhost/immutablue-kali:essentials" > "${fix}/images"
}

run () {
	out="$("${cli}" "$@" 2>"${fix}/err" < /dev/null)"
	rc=$?
}

check () {
	local label="${1}"
	shift
	if "$@"
	then
		passed=$((passed + 1))
	else
		failed=$((failed + 1))
		echo "FAIL: ${label} (rc=${rc}; out=${out}; err=$(cat "${fix}/err"))"
	fi
}

rc_is () { [[ "${rc}" -eq "${1}" ]]; }
traced () { grep -qF -- "${1}" "${TRACE}"; }
untraced () { ! traced "${1}"; }

# Completion: the words offered for a command line ("" is the word being typed).
offer () {
	out="$(bash -c '
		source "$1"; shift
		COMP_WORDS=("$@"); COMP_CWORD=$(( $# - 1 )); COMPREPLY=()
		_immutablue_kali
		echo "${COMPREPLY[*]}"' _ "${root}/artifacts/overrides/usr/share/bash-completion/completions/immutablue-kali" immutablue-kali "$@" 2>"${fix}/err")"
	rc=$?
}
offers () { test "${out}" = "${1}"; }

reset
printf '#!/bin/bash\nprintf "acme\nlab\n\$(touch %s/pwned)\n"\n' "${fix}" > "${fix}/bin/podman-names"
chmod +x "${fix}/bin/podman-names"
mv "${fix}/bin/podman" "${fix}/bin/podman-cli"
cp "${fix}/bin/podman-names" "${fix}/bin/podman"
offer sh;               check "completes a command" offers shell
offer --l;              check "completes an option" offers --license
offer shell "";         check "completes instances" offers "acme lab"
offer shell l;          check "completes one instance" offers lab
offer shell lab "";     check "one name only" offers ""
offer run lab "";       check "run wants --" offers --
offer run lab -- "";    check "nothing inside the box" offers ""
offer create shell "";  check "a name equal to a command" offers "--tier --network --tun"
offer create x --tier f;  check "completes tiers" offers full
offer create x --network ""; check "completes networks" offers "bridge none"
offer build e;          check "build tiers" offers "essentials everything"
offer remove --yes "";  check "remove after --yes" offers "acme lab"
offer remove lab "";    check "remove offers --yes" offers --yes
check "labels are not expanded" test ! -e "${fix}/pwned"
mv "${fix}/bin/podman-cli" "${fix}/bin/podman"
rm "${fix}/bin/podman-names"

# Help and license need neither podman nor a valid host.
reset
FAKE_OS=FreeBSD run --help
check "help succeeds" rc_is 0
check "help has examples" grep -q '^Examples:' <<< "${out}"
check "help hides code" bash -c '! grep -q "set -euo" <<< "$1"' _ "${out}"
run --license
check "license" test "${out}" = "AGPL-3.0-or-later"
run create --help
check "help after a command" rc_is 0
check "help runs no podman" test ! -s "${TRACE}"

run
check "no command is a usage error" rc_is 2
run bogus
check "unknown command" rc_is 2
FAKE_UID=0 run list
check "root refused" rc_is 1
FAKE_OS=FreeBSD run list
check "non-Linux refused" rc_is 1

# Create: what is passed, and what is never passed.
reset
run create acme
check "create" rc_is 0
check "raw sockets" traced "--cap-add NET_RAW --cap-add NET_ADMIN"
check "no new privileges" traced "--security-opt no-new-privileges"
check "bridge" traced "--network bridge"
check "own workspace only" traced "--volume ${HOME}/.local/immutablue/kali/acme:/work:Z"
check "never privileged" untraced "--privileged"
check "SELinux kept" untraced "label=disable"
check "no tun by default" untraced "/dev/net/tun"
check "does not rebuild" untraced "podman build"
check "nothing new in plain sight in HOME" test -z "$(ls "${HOME}")"
check "private workspace" test "$(stat -c %a "${HOME}/.local/immutablue/kali/acme")" = 700

reset
run create vpn --tun --network none
check "tun device" traced "--device /dev/net/tun --security-opt label=disable"
check "network none" traced "--network none"

reset
SET_TIER=full run create big
check "tier from settings" traced "TIER_PACKAGE=kali-linux-large"
check "instance uses that tier" traced "localhost/immutablue-kali:full"
reset
SET_ROOT='~/else' run create tilde
check "workspace_root expands ~" traced "--volume ${HOME}/else/tilde:/work:Z"
reset
SET_ROOT="${fix}/over ride/" run create custom
check "workspace_root override" traced "--volume ${fix}/over ride/custom:/work:Z"
: > "${fix}/over ride/custom/notes"
reset
SET_ROOT="${fix}/over ride" run create custom
check "existing workspace is reused" rc_is 0
check "its files survive" test -f "${fix}/over ride/custom/notes"
mkdir -m 0755 "${HOME}/source"
: > "${HOME}/source/file"
reset
SET_ROOT='~' run create source
check "someone else's directory refused" rc_is 1
check "its mode is untouched" test "$(stat -c %a "${HOME}/source")" = 755
check "and nothing created" untraced "podman create"
SET_ROOT='~root/x' run create other
check "~user refused" rc_is 1
reset
SET_ROOT='rel' run create relative
check "relative workspace refused" rc_is 1

reset
BUILD_RC=1 run create nope --tier standard
check "failed build fails create" rc_is 1
check "failed build creates nothing" untraced "podman create"

for mode in host pasta slirp4netns
do
	reset
	run create net --network "${mode}"
	check "network ${mode} refused" rc_is 2
	check "network ${mode} creates nothing" untraced "podman create"
done
for name in "" "../up" "UPPER" "-dash" "a b" "a/b" "a:b"
do
	reset
	run create -- "${name}"
	check "name '${name}' refused" rc_is 2
	run create "${name}"
	check "name '${name}' refused without --" rc_is 2
	check "name '${name}' creates nothing" untraced "podman create"
done
reset
run create acme --tier huge
check "unknown tier" rc_is 2
run create acme --tier
check "missing value" rc_is 2
ln -s "${fix}" "${HOME}/.local/immutablue/kali/link"
run create link
check "symlinked workspace refused" rc_is 1
check "refusals create nothing" untraced "podman create"

reset
echo "immutablue-kali-acme acme" > "${fix}/containers"
run create acme
check "duplicate refused" rc_is 1

run list
check "list" rc_is 0
check "list shows the instance and tier" grep -Eq '^acme +full +Up 2 minutes$' <<< "${out}"

# Running commands keeps argument boundaries, output and exit status.
run run acme -- nmap -sS "two words"
check "run" rc_is 0
check "run output" test "${out}" = "output"
check "run argv" traced "--workdir /work immutablue-kali-acme nmap -sS two words"
check "no tty in a pipe" untraced "--tty"
run run acme -- tool --help
check "run passes --help through" traced "immutablue-kali-acme tool --help"
EXEC_RC=42 run run acme -- false
check "exit status" rc_is 42
run run acme nmap
check "run needs --" rc_is 2
run run acme --
check "run needs a command" rc_is 2
run shell missing
check "unknown instance" rc_is 1

# Remove only acts on its own containers, and never on the workspace.
run remove acme
check "remove needs --yes without a terminal" rc_is 1
check "unconfirmed remove deletes nothing" untraced "podman rm"
run remove acme --yes
check "remove" traced "podman rm --force --time 5 immutablue-kali-acme"
check "workspace kept" test -d "${HOME}/.local/immutablue/kali/acme"
reset
echo "immutablue-kali-other someone" > "${fix}/containers"
run remove other --yes
check "foreign container refused" rc_is 1
check "foreign container kept" untraced "podman rm"

reset
run update essentials
check "update pulls fresh packages" traced "--pull=newer --no-cache"
run build
check "build skips an existing tier" test "$(grep -c '^podman build' "${TRACE}")" -eq 1

echo "immutablue-kali: ${passed} passed, ${failed} failed"
[[ "${failed}" -eq 0 ]]
