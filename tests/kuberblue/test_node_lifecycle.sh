#!/bin/bash
# Run the real kuberblue node scripts against stub system tools: kubelet before
# kubeadm, cordon and uncordon, package tiers, Flux, and the ISO kickstart.
# SPDX-License-Identifier: AGPL-3.0-or-later
# shellcheck disable=SC2016 # stubs are expanded when they run
set -uo pipefail
case "${1:-}" in
	-h|--help)
		echo 'Usage: bash tests/kuberblue/test_node_lifecycle.sh'
		echo 'Example: bash tests/kuberblue/test_node_lifecycle.sh'
		exit 0
		;;
	--license) echo 'AGPL-3.0-or-later'; exit 0 ;;
	'') ;;
	*) exit 2 ;;
esac

repo="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")/../.." > /dev/null && pwd)"
overrides="${repo}/artifacts/overrides_kuberblue"
fix="$(mktemp -d)"
trap 'rm -rf -- "${fix}"' EXIT
export FIX="${fix}"
passed=0
failed=0

check () {
	local label="${1}"
	shift
	if "$@"
	then
		passed=$((passed + 1))
	else
		failed=$((failed + 1))
		echo "FAIL: ${label}"
		sed 's/^/    /' "${fix}/log" 2>/dev/null | tail -8
	fi
}

# The scripts with their absolute paths moved into the fixture; logic unchanged.
cp -a "${overrides}/usr/libexec/kuberblue" "${fix}/lib"
cp -a "${overrides}/usr/kuberblue" "${fix}/vendor"
cp -a "${overrides}/etc/kuberblue/manifests" "${fix}/manifests"
mkdir -p "${fix}/etc" "${fix}/state" "${fix}/bin" "${fix}/k8s" "${fix}/home"
find "${fix}/lib" -name '*.sh' -exec sed -i \
	-e "s|/usr/libexec/kuberblue|${fix}/lib|g" \
	-e "s|/etc/kuberblue/manifests|${fix}/manifests|g" \
	-e "s|/etc/kuberblue|${fix}/etc|g" \
	-e "s|/usr/kuberblue|${fix}/vendor|g" \
	-e "s|/var/lib/kuberblue|${fix}/state|g" \
	-e "s|/var/home/kuberblue|${fix}/home|g" \
	-e "s|/etc/kubernetes|${fix}/k8s|g" {} +
ln -s "$(command -v yq)" "${fix}/bin/yq"
for tool in systemctl kubeadm sleep hostname
do
	printf '#!/bin/bash\nprintf "%%s\\n" "%s $*" >> "${FIX}/trace"\n' "${tool}" > "${fix}/bin/${tool}"
done
printf '#!/bin/bash\necho node1\n' > "${fix}/bin/hostname"
# kube_init.sh advertises the address of the default route: CI may have none.
printf '#!/bin/bash\necho "1.0.0.0 via 192.0.2.1 dev eth0 src 192.0.2.10 uid 0"\n' > "${fix}/bin/ip"
printf '#!/bin/bash\nprintf "%%s\\n" "kubectl $*" "KUBECONFIG=${KUBECONFIG:-}" >> "${FIX}/trace"\n' > "${fix}/bin/kubectl"
cat >> "${fix}/bin/kubectl" <<'STUB'
case "$*" in
	*"uncordon "*) [[ ! -f "${FIX}/api-down" ]] ;;
	*spec.unschedulable*) cat "${FIX}/unschedulable" 2>/dev/null; [[ ! -f "${FIX}/get-fails" ]] ;;
	"get secret "*"data.identity"*) printf 'PRIVATE KEY' | base64 ;;
	"get secret "*"data.username"*) printf 'bot' | base64 ;;
	"get secret "*"data.password"*) printf 'tok3n' | base64 ;;
	"get secret "*) [[ ! -f "${FIX}/no-secret" ]] ;;
esac
STUB
# flux, accepting only flags the real commands have (fluxcd.io/flux/cmd).
cat > "${fix}/bin/flux" <<'STUB'
#!/bin/bash
printf '%s\n' "flux $*" >> "${FIX}/trace"
[[ "$1" == bootstrap ]] && shift 2 || shift
for arg in "$@"
do
	case "${arg%%=*}" in
		--url|--branch|--path|--secret-name|--namespace|--components-extra|--silent|--toleration-keys|--private-key-file|--username|--token-auth) ;;
		*) echo "unknown flag: ${arg}" >&2; exit 1 ;;
	esac
	if [[ "${arg}" == --private-key-file=* ]]
	then
		printf '%s %s\n' "$(stat -c %a "${arg#*=}")" "$(cat "${arg#*=}")" > "${FIX}/key-seen"
	fi
done
printf '%s' "${GIT_PASSWORD:-}" > "${FIX}/password-seen"
STUB
find "${fix}/bin" -type f -exec chmod +x {} +
export PATH="${fix}/bin:${PATH}"

run () {
	: > "${fix}/trace"
	bash "$@" > "${fix}/log" 2>&1 < /dev/null
}
traced () { grep -qF -- "${1}" "${fix}/trace"; }
untraced () { ! traced "${1}"; }
before () {
	awk -v a="${1}" -v b="${2}" 'index($0, a) && !x { x = NR } index($0, b) && !y { y = NR }
		END { exit !(x && y && x < y) }' "${fix}/trace"
}

# --- kubelet is usable before kubeadm, on every path ---
join="kubeadm join cp:6443 --token abcdef.0123456789abcdef --discovery-token-ca-cert-hash sha256:$(printf '%064d' 0)"
run "${fix}/lib/kube_setup/kube_join.sh" "${join}"
check "join unmasks kubelet first" before "systemctl unmask kubelet.service" "kubeadm join"
check "join enables kubelet" before "systemctl enable kubelet.service" "kubeadm join"
rm -rf "${fix}/state/state"
run "${fix}/lib/kube_setup/kube_join.sh" "kubeadm join cp:6443 --token bad"
check "a refused join leaves kubelet alone" untraced "unmask"
run "${fix}/lib/kube_setup/kube_init.sh"
check "init unmasks kubelet first" before "systemctl unmask kubelet.service" "kubeadm init"
check "init enables kubelet" before "systemctl enable kubelet.service" "kubeadm init"

# --- the shutdown cordon is undone, an operator's is not ---
marker="${fix}/state/state/cordoned-by-shutdown"
rm -rf "${fix}/state/state"
run "${fix}/lib/kube_setup/kube_uncordon.sh"
check "nothing to uncordon" test ! -s "${fix}/trace"
touch "${fix}/k8s/admin.conf"
run "${fix}/lib/setup/on_shutdown.sh"
check "shutdown records its cordon" test -f "${marker}"
check "shutdown cordons" traced "kubectl cordon node1"
touch "${fix}/api-down"
run "${fix}/lib/kube_setup/kube_uncordon.sh"
check "unreachable API fails" test $? -ne 0
check "and keeps the marker for the next boot" test -f "${marker}"
rm "${fix}/api-down"
run "${fix}/lib/kube_setup/kube_uncordon.sh"
check "boot uncordons" traced "uncordon node1"
check "and clears the marker" test ! -f "${marker}"
echo true > "${fix}/unschedulable"
run "${fix}/lib/setup/on_shutdown.sh"
check "an operator's cordon is not recorded" test ! -f "${marker}"
: > "${fix}/unschedulable"
touch "${fix}/get-fails"
run "${fix}/lib/setup/on_shutdown.sh"
check "an unknown state is not recorded" test ! -f "${marker}"
check "shutdown still drains then" traced "kubectl drain node1"
check "on_boot uncordons after first boot" awk '/first_boot.sh \|\|/ { f = NR } /kube_uncordon.sh/ { u = NR } END { exit !(f && u > f) }' "${fix}/lib/setup/on_boot.sh"

# --- doctor looks at the cluster, whoever runs it ---
run -c 'unset KUBECONFIG; bash "$1"' _ "${fix}/lib/kube_setup/kube_doctor.sh"
check "doctor uses the admin kubeconfig" traced "KUBECONFIG=${fix}/k8s/admin.conf"
check "doctor never runs without one" bash -c '! grep -qx "KUBECONFIG=" "$1/trace"' _ "${fix}"

# --- package tiers: the operator's file adds to the vendor's ---
enabled () {
	bash -c 'source "$1"; kuberblue_load_packages > /dev/null || exit 1
		kuberblue_is_manifest_enabled "${manifest_dir%/}/$2/x.yaml" > /dev/null ||
		kuberblue_is_manifest_enabled "${manifest_dir}$2/x.yaml" > /dev/null' _ \
		"${fix}/lib/kube_setup/kube_deploy.sh" "${1}" > "${fix}/log" 2>&1
}
disabled () { ! enabled "${1}"; }
cilium=00-infrastructure/00-cilium grafana=50-monitoring/10-grafana velero=50-backup/00-velero
check "default: core on" enabled "${cilium}"
check "default: optional off" disabled "${grafana}"
printf 'packages:\n  optional:\n    - name: grafana\n      enabled: true\n' > "${fix}/etc/packages.yaml"
check "partial file enables what it names" enabled "${grafana}"
check "and nothing else" disabled "${velero}"
check "core stays on" enabled "${cilium}"
check "custom manifests deploy" enabled 90-custom/app
printf 'packages:\n  optional:\n    - name: grafana\n' > "${fix}/etc/packages.yaml"
check "an entry without enabled keeps the vendor's" disabled "${grafana}"
printf 'packages:\n  optional:\n    - name: cilium\n      enabled: false\n' > "${fix}/etc/packages.yaml"
check "core cannot be disabled" enabled "${cilium}"
printf 'packages:\n  core: []\n' > "${fix}/etc/packages.yaml"
check "an empty override changes nothing" disabled "${grafana}"
: > "${fix}/etc/packages.yaml"
check "nor does an empty file" disabled "${grafana}"
printf 'packages: [unclosed\n' > "${fix}/etc/packages.yaml"
run "${fix}/lib/kube_setup/kube_deploy.sh" deploy_all
check "a broken file fails the deploy" test $? -ne 0
check "and deploys nothing" untraced "kubectl apply"
rm "${fix}/etc/packages.yaml"

# --- Flux: only real flags, credentials from the secret ---
flux="${fix}/lib/kube_setup/kube_flux_bootstrap.sh"
run "${flux}"
check "passive install" traced "flux install --namespace=flux-system"
gitops () { printf 'gitops:\n  enabled: true\n  repo:\n    url: %s\n' "${1}" > "${fix}/etc/gitops.yaml"; }
gitops ssh://git@example.invalid/fleet
run "${flux}"
check "ssh bootstrap" test $? -eq 0
check "names the secret" traced "--secret-name=flux-git-auth"
check "ssh key is private to root" grep -qx '600 PRIVATE KEY' "${fix}/key-seen"
key_path="$(sed -n 's/.*--private-key-file=\([^ ]*\).*/\1/p' "${fix}/trace")"
check "ssh key is removed afterwards" test -n "${key_path}" -a ! -e "${key_path}"
check "ssh key is not logged" bash -c '! grep -q "PRIVATE KEY" "$1"' _ "${fix}/log"
gitops https://example.invalid/fleet
run "${flux}"
check "https bootstrap" traced "--username=bot --token-auth"
check "https password reaches flux" grep -q tok3n "${fix}/password-seen"
check "but not its arguments or the log" bash -c '! grep -q tok3n "$1/trace" "$1/log"' _ "${fix}"
gitops git@example.invalid:fleet
run "${flux}"
check "other URL forms are refused" untraced "flux bootstrap"
gitops ssh://git@example.invalid/fleet
touch "${fix}/no-secret"
run "${flux}"
check "a missing secret stops before flux" untraced "flux bootstrap"
check "and says so" grep -q 'flux-git-auth not found' "${fix}/log"

# --- mcp-serve runs the binary that is shipped ---
bin="$(sed -n 's/^BIN_NAME *= *//p' "${repo}/deps/mcp-kuberblue-glib/config.mk" 2>/dev/null)"
check "mcp-serve runs the shipped binary" grep -q "exec /usr/bin/${bin:-mcp-kuberblue-glib}\$" "${overrides}/usr/libexec/immutablue/just/30-kuberblue.justfile"

# --- ISO: no build without a way to log in ---
ks="${repo}/scripts/kuberblue-kickstart.sh"
base="${repo}/kickstart/kuberblue-default.ks"
key='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIexample me@host'
printf '# mine\n%s\n\necdsa-sha2-nistp256 AAAAE2Vj= two' "${key}" > "${fix}/keys.pub"
out="$(bash "${ks}" "${base}" "${fix}/keys.pub" 2> "${fix}/log")"
check "kickstart has the key" grep -qxF "sshkey --username=kuberblue \"${key}\"" <<< "${out}"
check "every key, with or without a final newline" test "$(grep -c '^sshkey ' <<< "${out}")" -eq 2
check "the rest is unchanged" diff -q <(grep -v '^sshkey ' <<< "${out}") "${base}"
refused () { ! bash "${ks}" "${base}" "${1}" > "${fix}/log" 2>&1; }
check "no key is refused" refused ''
check "missing file is refused" refused "${fix}/nope"
printf -- '-----BEGIN OPENSSH PRIVATE KEY-----\n' > "${fix}/private"
check "private key is refused" refused "${fix}/private"
printf 'ssh-ed25519 AAAA "\nrootpw x\n' > "${fix}/inject"
check "quotes are refused" refused "${fix}/inject"
: > "${fix}/empty"
check "empty file is refused" refused "${fix}/empty"
check "none builds without a key" diff -q <(bash "${ks}" "${base}" none 2> /dev/null) "${base}"
check "kickstart leaves the image firewall setting alone" test "$(grep "^firewall " "${base}")" = "firewall --use-system-defaults"
check "both ISO targets use it" test "$(grep -c 'scripts/kuberblue-kickstart.sh' "${repo}/makefiles/40-images.mk")" -eq 2

echo "kuberblue node lifecycle: ${passed} passed, ${failed} failed"
[[ "${failed}" -eq 0 ]]
