#!/bin/bash 
if [[ -f "/usr/libexec/immutablue/immutablue-header.sh" ]]; then source "/usr/libexec/immutablue/immutablue-header.sh"; fi
PACKAGES_YAML="${INSTALL_DIR}/packages.yaml"
MARCH="$(uname -m)"
VERSION="${VERSION:-${FEDORA_VERSION}}"

MODULES_CONF="/etc/modules-load.d/10-immutablue.conf"

# -----------------------------------
# Backend selection.
#
# Every OS-specific action a stage takes (installing packages, enabling
# services, finalizing the image) goes through the backend's functions; see
# backends/lib/interface.sh. The library is found relative to this file so it
# works both inside the build (INSTALL_DIR) and on a host running tests.
# -----------------------------------
IMMUTABLUE_COMMON_DIR="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=backends/lib/interface.sh
source "${IMMUTABLUE_COMMON_DIR}/../backends/lib/interface.sh"
backend_load

LTS_VERSION=$(yq ".immutablue.lts_version.${VERSION}" < "${PACKAGES_YAML}")
ZFS_RPM_URL=$(yq ".immutablue.zfs_rpm_url.${VERSION}" < "${PACKAGES_YAML}")

# LTS_REPO_URL="https://copr.fedorainfracloud.org/coprs/kwizart/kernel-longterm-6.6/repo/fedora-42/kwizart-kernel-longterm-${LTS_VERSION}-fedora-42.repo"
LTS_REPO_URL="https://copr.fedorainfracloud.org/coprs/kwizart/kernel-longterm-${LTS_VERSION}/repo/fedora-${FEDORA_VERSION}/kwizart-kernel-longterm-${LTS_VERSION}-fedora-${FEDORA_VERSION}.repo"

HUGO_RELEASE_URL_x86_64="https://github.com/gohugoio/hugo/releases/download/v0.165.0/hugo_extended_withdeploy_0.165.0_linux-amd64.tar.gz"
HUGO_RELEASE_URL_aarch64="https://github.com/gohugoio/hugo/releases/download/v0.165.0/hugo_extended_withdeploy_0.165.0_linux-arm64.tar.gz"
HUGO_RELEASE_URL=""
FZF_GIT_URL="https://raw.githubusercontent.com/junegunn/fzf-git.sh/refs/heads/main/fzf-git.sh"
STARSHIP_RELEASE_URL="https://github.com/starship/starship/releases/latest/download/starship-$(uname -m)-unknown-linux-musl.tar.gz"
JUST_RELEASE_URL="https://github.com/casey/just/releases/download/1.42.3/just-1.42.3-$(uname -m)-unknown-linux-musl.tar.gz"
ZEROFS_RELEASE_URL="https://github.com/Barre/ZeroFS/releases/download/v0.0.2/zerofs-linux-multiarch.tar.gz"
CHAINSAW_RELEASE_URL_x86_64="https://github.com/kyverno/chainsaw/releases/download/v0.2.12/chainsaw_linux_amd64.tar.gz"
CHAINSAW_RELEASE_URL_aarch64="https://github.com/kyverno/chainsaw/releases/download/v0.2.12/chainsaw_linux_arm64.tar.gz"
CHAINSAW_RELEASE_URL=""
FLUX_RELEASE_URL_x86_64="https://github.com/fluxcd/flux2/releases/download/v2.5.1/flux_2.5.1_linux_amd64.tar.gz"
FLUX_RELEASE_URL_aarch64="https://github.com/fluxcd/flux2/releases/download/v2.5.1/flux_2.5.1_linux_arm64.tar.gz"
FLUX_RELEASE_URL=""
SOPS_RELEASE_URL_x86_64="https://github.com/getsops/sops/releases/download/v3.9.4/sops-v3.9.4.linux.amd64"
SOPS_RELEASE_URL_aarch64="https://github.com/getsops/sops/releases/download/v3.9.4/sops-v3.9.4.linux.arm64"
SOPS_RELEASE_URL=""
# Voxtype -- push-to-talk voice-to-text (https://voxtype.io, MIT).
#
# Upstream also publishes a .rpm, but it is 363 MB because it bundles every
# transcription engine plus the CUDA/MIGraphX ONNX providers. The image takes
# the single Whisper binary for the architecture instead, at 18 MB (x86_64,
# AVX2) and 15 MB (aarch64). Whisper models are NOT shipped -- they are
# per-user data downloaded on demand by `immutablue enable_dictation`.
#
# x86_64 uses the AVX2 build rather than AVX512: AVX2 is Haswell (2013) and
# later, AVX512 is not present on most consumer parts including every Ryzen
# before Zen 4. The Vulkan build exists and is 65 MB; GPU acceleration is not
# worth 47 MB of image for a base.en model that transcribes a sentence in
# well under a second on CPU.
#
# The SHA256s are pinned. Every other binary this script fetches is taken on
# trust from whatever the URL serves today; this one records audio and injects
# keystrokes, so it gets verified. Upstream also GPG-signs each asset with
# 9CCF7915B750CAE8B095ED1AA3FC9F33FD209279 (verified against the checksums
# below when this was pinned), but a pinned hash needs no keyserver at build
# time and fails closed the same way.
VOXTYPE_VERSION="1.0.1"
VOXTYPE_RELEASE_URL_x86_64="https://github.com/peteonrails/voxtype/releases/download/v${VOXTYPE_VERSION}/voxtype-${VOXTYPE_VERSION}-linux-x86_64-avx2"
VOXTYPE_RELEASE_URL_aarch64="https://github.com/peteonrails/voxtype/releases/download/v${VOXTYPE_VERSION}/voxtype-${VOXTYPE_VERSION}-linux-aarch64-cpu"
VOXTYPE_SHA256_x86_64="cb3843a894ef47aca230b30bb1c45c2ef8e0d015adf2fa754d60e55123165fd0"
VOXTYPE_SHA256_aarch64="b5e31a85aaa952d1a78c12b8a16ba5cbdcd92eb31adc7d1a908f3c9d06edd4f1"
VOXTYPE_RELEASE_URL=""
VOXTYPE_SHA256=""

if [[ "${MARCH}" == "aarch64" ]]
then
    HUGO_RELEASE_URL="${HUGO_RELEASE_URL_aarch64}"
    CHAINSAW_RELEASE_URL="${CHAINSAW_RELEASE_URL_aarch64}"
    FLUX_RELEASE_URL="${FLUX_RELEASE_URL_aarch64}"
    SOPS_RELEASE_URL="${SOPS_RELEASE_URL_aarch64}"
    VOXTYPE_RELEASE_URL="${VOXTYPE_RELEASE_URL_aarch64}"
    VOXTYPE_SHA256="${VOXTYPE_SHA256_aarch64}"
else
    HUGO_RELEASE_URL="${HUGO_RELEASE_URL_x86_64}"
    CHAINSAW_RELEASE_URL="${CHAINSAW_RELEASE_URL_x86_64}"
    FLUX_RELEASE_URL="${FLUX_RELEASE_URL_x86_64}"
    SOPS_RELEASE_URL="${SOPS_RELEASE_URL_x86_64}"
    VOXTYPE_RELEASE_URL="${VOXTYPE_RELEASE_URL_x86_64}"
    VOXTYPE_SHA256="${VOXTYPE_SHA256_x86_64}"
fi


# -----------------------------------
# Download retry policy.
#
# A transient network failure -- a DNS hiccup, a CDN dropping a connection, a
# mirror briefly returning 503 -- otherwise kills an entire image build at
# whichever download happened to be unlucky, after however many minutes of
# work already went in.
#
# IMMUTABLUE_CURL_RETRIES is the number of retries *after* the first attempt,
# so the default of 5 allows up to 6 attempts. Set it to 0 to disable
# retrying entirely. IMMUTABLUE_CURL_BASE_DELAY is the first backoff in
# seconds and doubles on each subsequent failure, giving 1, 2, 4, 8, 16 by
# default -- 31 seconds of waiting in the worst case, which is nothing next
# to restarting the build.
#
# Both can be overridden from the environment, so a build on a flaky link can
# raise the retry count without editing this file.
# -----------------------------------
IMMUTABLUE_CURL_RETRIES="${IMMUTABLUE_CURL_RETRIES:-5}"
IMMUTABLUE_CURL_BASE_DELAY="${IMMUTABLUE_CURL_BASE_DELAY:-1}"


# Run curl, retrying with exponential backoff on failure.
#
# The loop re-executes curl rather than using curl's own --retry, and that is
# the whole point. curl resolves the host once and reuses that result for the
# lifetime of the invocation, so when the failure *is* the name resolution --
# one of the transient errors actually seen here -- every one of its internal
# retries repeats the same bad answer. Re-executing forces a fresh lookup.
#
# Arguments are passed through untouched, so call sites read as plain curl.
#
# Do NOT pipe this directly into a consumer that cannot be rewound, such as
# 'tar' or 'sh'. A retry after a partial transfer would hand the consumer a
# second, overlapping stream on top of the bytes it already read. Download to
# a file first and read the file; the call sites that used to pipe were
# rewritten that way.
#
# param $@: arguments for curl
# returns: 0 on success, otherwise curl's exit status from the final attempt
immutablue_curl() {
    local attempts=$(( IMMUTABLUE_CURL_RETRIES + 1 ))
    local attempt=1
    local delay="${IMMUTABLUE_CURL_BASE_DELAY}"
    local rc

    while true
    do
        # '|| rc=$?' rather than an if-condition: a failed 'if' with no else
        # yields status 0, which would silently swallow curl's real exit code.
        rc=0
        curl "$@" || rc=$?

        if [[ ${rc} -eq 0 ]]
        then
            return 0
        fi

        if [[ ${attempt} -ge ${attempts} ]]
        then
            echo "ERROR: curl failed after ${attempts} attempt(s), last exit ${rc}" >&2
            return "${rc}"
        fi

        echo "WARNING: curl attempt ${attempt}/${attempts} failed (exit ${rc}); retrying in ${delay}s" >&2
        sleep "${delay}"
        delay=$(( delay * 2 ))
        attempt=$(( attempt + 1 ))
    done
}


# Install the Starship prompt to /usr/bin.
#
# Takes the release tarball rather than running starship.rs/install.sh, which
# downloads it with a curl of its own that never retries. Every step is
# checked, so a caller may use '||' (which turns errexit off in here).
install_starship() {
    local archive="/tmp/starship.tar.gz"

    immutablue_curl -fLo "${archive}" "${STARSHIP_RELEASE_URL}" || return 1
    tar --no-same-owner -xzf "${archive}" -C /usr/bin/ starship || return 1
    rm -f "${archive}"
    starship --version
}

get_immutablue_build_options() {
    IFS=',' read -ra entry_array <<< "${IMMUTABLUE_BUILD_OPTIONS}" 
    for entry in "${entry_array[@]}"
    do
        echo -e "${entry}"
    done 
}

is_option_in_build_options() {
    local option="$1"
    IFS=',' read -ra entry_array <<< "${IMMUTABLUE_BUILD_OPTIONS}"
    for entry in "${entry_array[@]}"
    do
        if [[ "${option}" == "${entry}" ]]
        then
            echo "${TRUE}"
            return 0
        fi
    done
    echo "${FALSE}"
}

# Check if a specific item should be skipped during build
# Uses the SKIP environment variable which is a CSV list (e.g., SKIP=hugo,tests,docs)
# param $1: The item to check for (e.g., "hugo", "tests")
# returns: TRUE if the item should be skipped, FALSE otherwise
is_skipped() {
    local item="$1"
    if [[ -z "${SKIP:-}" ]]
    then
        echo "${FALSE}"
        return 0
    fi
    IFS=',' read -ra skip_array <<< "${SKIP}"
    for entry in "${skip_array[@]}"
    do
        if [[ "${item}" == "${entry}" ]]
        then
            echo "${TRUE}"
            return 0
        fi
    done
    echo "${FALSE}"
}

# Validates that packages.yaml is parseable before anything tries to read
# keys out of it.
#
# get_yaml_array() probes a large number of keys that are legitimately absent
# (every variant/architecture permutation), so it cannot treat "no output" as
# an error. That means a malformed packages.yaml would otherwise surface as
# every lookup returning nothing -- an image built from empty package lists
# rather than a failed build. Catching the parse error once, up front, is what
# makes the per-key leniency below safe.
validate_packages_yaml() {
    local yq_stderr

    if [[ ! -f "${PACKAGES_YAML}" ]]
    then
        echo "ERROR: packages.yaml not found at ${PACKAGES_YAML}" >&2
        return 1
    fi

    # A no-op expression forces yq to parse the whole document without
    # emitting it, which is the cheapest way to force a syntax check.
    if ! yq_stderr="$(yq 'true' < "${PACKAGES_YAML}" 2>&1 >/dev/null)"
    then
        echo "ERROR: ${PACKAGES_YAML} is not valid YAML" >&2
        echo "${yq_stderr}" >&2
        return 1
    fi

    return 0
}


# Emits the elements of a packages.yaml sequence, one per line.
#
# get_yaml_array() probes many keys that will not exist for a given build, so
# an absent key must stay silent. What must NOT stay silent is a key that
# exists with the wrong shape -- a string or a map where a list was meant,
# which is what a hand-edit typo in packages.yaml actually produces. yq exits
# 0 in that case and simply prints nothing, so the shape is checked explicitly
# via the node's tag rather than inferred from yq's status.
#
# With a second argument the sequence is read as logical package entries (see
# the 'pkg' key in packages.yaml) and each is resolved to the name the given
# backend field uses: a plain string is used as-is; a map yields its '<field>'
# value when that key is present (null -> nothing, a list -> each element)
# and its 'name' otherwise.
#
# param $1: the path to a sequence node, e.g. '.immutablue.rpm.all'
# param $2: optional backend name field to resolve logical entries with,
#           e.g. 'rpm', 'pacman', 'freebsd', 'systemd'
# returns: 0 on success (including an absent key), non-zero on a bad shape or
#          a yq failure
yq_query() {
    local path="$1"
    local field="${2:-}"
    local node_tag

    # Determine what is actually at this path. '| tag' reports '!!null' for an
    # absent key, so this single call separates "not present" from "present
    # but wrong".
    if ! node_tag="$(yq "${path} | tag" < "${PACKAGES_YAML}" 2>&1)"
    then
        echo "ERROR: yq failed reading '${path}' from ${PACKAGES_YAML}" >&2
        echo "${node_tag}" >&2
        return 1
    fi

    case "${node_tag}" in
        '!!null')
            # Key is absent for this variant/architecture/version. Expected.
            return 0
            ;;
        '!!seq')
            ;;
        *)
            echo "ERROR: ${PACKAGES_YAML}: '${path}' is ${node_tag}, expected a list (!!seq)" >&2
            echo "       A scalar or mapping here is silently ignored by yq and would" >&2
            echo "       produce an image built from an incomplete package list." >&2
            return 1
            ;;
    esac

    # The tag check above already proved this is a sequence, so the expansion
    # cannot fail on shape; a failure here would be an unreadable file, which
    # the caller's 'set -e' should surface.
    if [[ -z "${field}" ]]
    then
        yq "${path}[]" < "${PACKAGES_YAML}"
        return
    fi

    # Logical entries, resolved in order. 'has' rather than '//' because a
    # field explicitly set to null must drop the entry, not fall back to
    # 'name'; flatten expands a list of names, and the final select drops the
    # nulls.
    # Written without if/then/else, which older yq releases (FreeBSD's
    # textproc/go-yq 4.53) cannot parse; each entry yields one array, so the
    # order of the list is kept.
    yq "${path} | map([(select(tag == \"!!str\")), (select(tag == \"!!map\" and has(\"${field}\")) | .${field}), (select(tag == \"!!map\" and (has(\"${field}\") | not)) | .name)]) | flatten | .[] | select(tag == \"!!str\")" < "${PACKAGES_YAML}"
}


# looks up entries in packages.yaml
# takes into account the version, architecture and build options
#
# param $1: the base key, e.g. '.immutablue.rpm' or '.immutablue.pkg'
# param $2: optional backend field for resolving logical entries (yq_query)
#
# Every lookup is guarded with '|| return': without it the function would
# report the status of only its LAST probe, so a malformed key early in the
# list would be swallowed and the caller would receive a short list with a
# success status -- the exact failure mode this guarding exists to prevent.
get_yaml_array() {
    local key="$1"
    local field="${2:-}"
    # Base all
    yq_query "${key}.all" "${field}" || return
    # Version specific
    if [[ -n "${VERSION}" ]]; then
        yq_query "${key}.${VERSION}" "${field}" || return
    fi
    # Architecture all
    yq_query "${key}.all_${MARCH}" "${field}" || return
    # Version + architecture
    if [[ -n "${VERSION}" ]]; then
        yq_query "${key}.${VERSION}_${MARCH}" "${field}" || return
    fi
    # Architecture as a key suffix, e.g. '.immutablue.rpm_x86_64.all'
    #
    # This is the shape packages.yaml and the documentation both use for
    # architecture-specific entries, and the shape repo_urls_<arch> uses in
    # 20-add-repos.sh -- but it was never probed here. Only the nested
    # '.all_<arch>' form above was, which nothing in packages.yaml actually
    # uses, so every '<key>_<arch>' block was dead configuration: the two
    # packages under rpm_x86_64 had never been installed in any image.
    yq_query "${key}_${MARCH}.all" "${field}" || return
    if [[ -n "${VERSION}" ]]; then
        yq_query "${key}_${MARCH}.${VERSION}" "${field}" || return
    fi
    # Build options
    while read -r option
    do
        # Option all
        yq_query "${key}_${option}.all" "${field}" || return
        # Option version
        if [[ -n "${VERSION}" ]]; then
            yq_query "${key}_${option}.${VERSION}" "${field}" || return
        fi
        # Option architecture all
        yq_query "${key}_${option}.all_${MARCH}" "${field}" || return
        # Option version architecture
        if [[ -n "${VERSION}" ]]; then
            yq_query "${key}_${option}.${VERSION}_${MARCH}" "${field}" || return
        fi
        # Option with the architecture as a key suffix, e.g.
        # '.immutablue.rpm_silverblue_aarch64.all' -- dead for the same reason
        # as the block above.
        yq_query "${key}_${option}_${MARCH}.all" "${field}" || return
        if [[ -n "${VERSION}" ]]; then
            yq_query "${key}_${option}_${MARCH}.${VERSION}" "${field}" || return
        fi
    done < <(get_immutablue_build_options)
}


# Emit each line of stdin once, keeping first-seen order.
dedupe_lines() {
    awk 'NF && !seen[$0]++'
}


# Packages for the selected backend: its native list (.immutablue.<pkg_key>,
# e.g. rpm) plus the shared logical list (.immutablue.pkg) resolved to the
# backend's names, without duplicates.
#
# param $1: list suffix, '' for packages to install or '_rm' for removals
get_backend_package_list() {
    local suffix="${1:-}"
    local pkg_key

    pkg_key="$(backend_get pkg_key)"
    if [[ -z "${pkg_key}" ]]
    then
        return 0
    fi

    # '|| return' on each: a group reports only its last command's status, so
    # a malformed native list would otherwise print its error and still hand
    # the caller a shorter list with success.
    {
        get_yaml_array ".immutablue.${pkg_key}${suffix}" || return
        get_yaml_array ".immutablue.pkg${suffix}" "${pkg_key}" || return
    } | dedupe_lines
}


get_immutablue_packages() {
    get_backend_package_list ''
}


get_immutablue_pip_packages() {
    get_yaml_array '.immutablue.pip_packages'
}


get_immutablue_packages_to_remove() {
    get_backend_package_list '_rm'
}


get_immutablue_package_urls() {
    get_yaml_array '.immutablue.rpm_url'
}


get_immutablue_package_post_urls() {
    get_yaml_array '.immutablue.rpm_post_url'
}


get_immutablue_files_to_remove() {
    get_yaml_array '.immutablue.file_rm'
}


# Service lists accept the same logical entries as 'pkg': a plain unit name, or
# {name: sshd.service, rc: sshd} where the field is the backend's init system
# (backend.yaml 'init': systemd, rc).
get_immutablue_system_services_to_unmask() {
    get_yaml_array '.immutablue.services_unmask_sys' "$(backend_get init)"
}


get_immutablue_system_services_to_disable() {
    get_yaml_array '.immutablue.services_disable_sys' "$(backend_get init)"
}


get_immutablue_system_services_to_enable() {
    get_yaml_array '.immutablue.services_enable_sys' "$(backend_get init)"
}


get_immutablue_system_services_to_mask() {
    get_yaml_array '.immutablue.services_mask_sys' "$(backend_get init)"
}


get_immutablue_user_services_to_unmask() {
    get_yaml_array '.immutablue.services_unmask_user' "$(backend_get init)"
}


get_immutablue_user_services_to_disable() {
    get_yaml_array '.immutablue.services_disable_user' "$(backend_get init)"
}


get_immutablue_user_services_to_enable() {
    get_yaml_array '.immutablue.services_enable_user' "$(backend_get init)"
}


get_immutablue_user_services_to_mask() {
    get_yaml_array '.immutablue.services_mask_user' "$(backend_get init)"
}

get_nix_install_packages() {
    get_yaml_array '.immutablue.nix.install'
}

