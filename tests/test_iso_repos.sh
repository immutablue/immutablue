#!/bin/bash
# Run the fedora-bootc ISO repository stage against scratch roots: Fedora 45's
# layout, an older one, and one where the repositories are missing.
# SPDX-License-Identifier: AGPL-3.0-or-later
set -euo pipefail
case "${1:-}" in
	-h|--help) echo 'Usage: bash tests/test_iso_repos.sh'; echo 'Example: bash tests/test_iso_repos.sh'; exit 0 ;;
	--license) echo 'AGPL-3.0-or-later'; exit 0 ;;
	'') ;;
	*) exit 2 ;;
esac
repo_dir="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")/.." > /dev/null && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf -- "${scratch}"' EXIT

fail () { echo "FAIL: ${1}" >&2; exit 1; }

# The stage with its absolute paths moved below ROOT; the logic is unchanged.
stage () {
	sed -e "s#\"/etc/yum#\"${1}/etc/yum#; s#\"/usr/share#\"${1}/usr/share#; s#mkdir -p /etc#mkdir -p ${1}/etc#" \
		"${repo_dir}/backends/fedora-bootc/stages/92-iso-repos.sh" | bash > "${scratch}/log" 2>&1
}

# Fedora 45: real files in /usr only, and possibly no /etc/yum.repos.d.
new="${scratch}/f45"
mkdir -p "${new}/usr/share/dnf5/repos.d"
for repo in fedora fedora-updates fedora-updates-testing
do
	echo "[${repo}]" > "${new}/usr/share/dnf5/repos.d/${repo}.repo"
done
stage "${new}" || fail "Fedora 45 layout: $(cat "${scratch}/log")"
for repo in fedora fedora-updates
do
	[[ "$(cat "${new}/etc/yum.repos.d/${repo}.repo")" == "[${repo}]" ]] || fail "${repo} not readable"
	[[ "$(readlink "${new}/etc/yum.repos.d/${repo}.repo")" == ../../usr/* ]] || fail "${repo} link is not relative"
done
[[ ! -e "${new}/etc/yum.repos.d/fedora-updates-testing.repo" ]] || fail 'linked a repository it should not'
stage "${new}" || fail 'not repeatable'

# The links resolve wherever the image is mounted.
mv "${new}" "${scratch}/elsewhere"
[[ "$(cat "${scratch}/elsewhere/etc/yum.repos.d/fedora.repo")" == '[fedora]' ]] || fail 'link broke when moved'

# A dangling link is repaired.
mkdir -p "${scratch}/dangling/etc/yum.repos.d"
cp -a "${scratch}/elsewhere/usr" "${scratch}/dangling/"
ln -s /nonexistent "${scratch}/dangling/etc/yum.repos.d/fedora.repo"
stage "${scratch}/dangling" || fail 'dangling link'
[[ "$(cat "${scratch}/dangling/etc/yum.repos.d/fedora.repo")" == '[fedora]' ]] || fail 'dangling link kept'

# Older releases, and an administrator's own file, keep what they have.
mkdir -p "${scratch}/f44/etc/yum.repos.d"
for repo in fedora fedora-updates
do
	echo mine > "${scratch}/f44/etc/yum.repos.d/${repo}.repo"
done
stage "${scratch}/f44" || fail "older layout: $(cat "${scratch}/log")"
[[ ! -L "${scratch}/f44/etc/yum.repos.d/fedora.repo" ]] || fail 'replaced a real file'
[[ "$(cat "${scratch}/f44/etc/yum.repos.d/fedora-updates.repo")" == mine ]] || fail 'changed a real file'

# Neither place: the build must stop rather than ship an image without them.
mkdir -p "${scratch}/none"
if stage "${scratch}/none"
then
	fail 'missing repositories accepted'
fi
echo 'PASS: ISO repositories are where bootc-image-builder looks'
