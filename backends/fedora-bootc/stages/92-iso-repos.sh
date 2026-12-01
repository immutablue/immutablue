#!/bin/bash
# 92-iso-repos.sh (fedora-bootc)
#
# bootc-image-builder depsolves the installer of 'make iso' and
# 'make anaconda-iso' from the image's own repositories, and reads them from
# /etc/yum.repos.d only (osbuild/solver/dnf*.py). Fedora 45 ships fedora.repo
# in /usr/share/dnf5/repos.d, so the builder found no packages at all.
#
# Link the two repositories it needs back. A link, so that they follow the
# package; dnf5 itself takes a file in /etc as overriding the one of the same
# name in /usr/share, so nothing is listed twice. Older releases already have
# real files in /etc and are left alone.
set -euo pipefail

for repo in fedora fedora-updates
do
    target="/etc/yum.repos.d/${repo}.repo"
    source="/usr/share/dnf5/repos.d/${repo}.repo"

    if [[ -e "${target}" ]]
    then
        continue
    fi
    if [[ ! -f "${source}" ]]
    then
        echo "ERROR: ${repo}.repo is in neither /etc/yum.repos.d nor /usr/share/dnf5/repos.d; ISOs could not be built from this image" >&2
        exit 1
    fi

    mkdir -p /etc/yum.repos.d
    # Relative: the builder reads it below the image's mount point. -f replaces
    # a dangling link, which -e above does not see.
    ln -sfn "../../usr/share/dnf5/repos.d/${repo}.repo" "${target}"
done
