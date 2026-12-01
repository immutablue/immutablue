#!/bin/bash
# kuberblue-kickstart.sh - the default kuberblue kickstart plus an SSH key
#
# The kickstart locks root and the kuberblue user, so an SSH key is the only
# way into an installed node. Prints the kickstart with the key added.
#
# Usage:
#   kuberblue-kickstart.sh KICKSTART KEY
#
# KEY is an SSH public key file (one key per line), or "none" to leave the
# installed system without a login.
#
# Examples:
#   kuberblue-kickstart.sh kickstart/kuberblue-default.ks ~/.ssh/id_ed25519.pub
#   kuberblue-kickstart.sh kickstart/kuberblue-default.ks none
#
# Exit codes: 0 success, 1 failure, 2 usage error
# SPDX-License-Identifier: AGPL-3.0-or-later
set -euo pipefail

main () {
	local kickstart key="${2:-}" line found=""
	local -a keys=()

	case "${1:-}" in
		-h|--help) awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; return 0 ;;
		--license) echo 'AGPL-3.0-or-later'; return 0 ;;
	esac
	[[ $# -eq 2 ]] || { echo 'Usage: kuberblue-kickstart.sh KICKSTART KEY' >&2; return 2; }
	kickstart="${1}"

	if [[ "${key}" == "none" ]]
	then
		echo 'WARNING: ISO_SSH_KEY=none: no account on the installed system can log in' >&2
	elif [[ -z "${key}" ]]
	then
		echo 'ERROR: the kuberblue kickstart locks every account, so nobody could log in.' >&2
		echo 'Set ISO_SSH_KEY=<public key file>, or ISO_SSH_KEY=none to build it anyway.' >&2
		return 1
	else
		[[ -r "${key}" ]] || { echo "ERROR: cannot read ${key}" >&2; return 1; }
		while IFS= read -r line || [[ -n "${line}" ]]
		do
			[[ -n "${line}" && "${line}" != \#* ]] || continue
			# Goes into a quoted kickstart argument, and must not be a private key.
			[[ "${line}" =~ ^(ssh-|ecdsa-|sk-)[a-zA-Z0-9@.-]+\ [A-Za-z0-9+/=]+(\ [A-Za-z0-9@._+=:,/ -]*)?$ ]] ||
				{ echo "ERROR: ${key} holds something that is not a plain SSH public key" >&2; return 1; }
			keys+=("${line}")
		done < "${key}"
		[[ "${#keys[@]}" -gt 0 ]] || { echo "ERROR: no public key in ${key}" >&2; return 1; }
	fi

	# After the user line, so the account it refers to is already defined.
	while IFS= read -r line || [[ -n "${line}" ]]
	do
		printf '%s\n' "${line}"
		if [[ "${line}" == "user --name=kuberblue"* ]]
		then
			found="yes"
			if [[ "${#keys[@]}" -gt 0 ]]
			then
				printf 'sshkey --username=kuberblue "%s"\n' "${keys[@]}"
			fi
		fi
	done < "${kickstart}"
	[[ -n "${found}" ]] || { echo "ERROR: ${kickstart} has no kuberblue user" >&2; return 1; }
}

main "$@"
