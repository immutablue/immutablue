#!/bin/bash
# Inspect the actual build recipes without running engines or prerequisites.
set -euo pipefail
case "${1:-}" in
	-h|--help) echo 'Usage: bash tests/test_build_platform.sh'; exit 0 ;;
	--license) echo 'AGPL-3.0-or-later'; exit 0 ;;
	'') ;;
	*) exit 2 ;;
esac
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." > /dev/null && pwd)"
cd "$repo_dir"

# The image build jobs invoke the suite as `make LTS=1 test`, and Make exports
# command-line assignments into every recipe's environment as well as into
# MAKEFLAGS. Both channels leak into the Make instances evaluated below and
# silently rewrite the variables under test. Scrub the environment so these
# assertions describe the Makefiles themselves rather than the job that
# happened to launch them; PATH is kept because the Makefiles shell out to
# date(1) while expanding variables.
hermetic_make () {
	env -i PATH="$PATH" make "$@"
}

# Dry-run the complete Makefile so conditional recipe selection is tested too.
# Mark generated prerequisites old to avoid regenerating any context metadata.
check_platform () {
	local platform="$1"
	shift
	local recipe
	recipe="$(hermetic_make --no-print-directory -n -o pre_test -o deps_manifest \
		-o .containerignore.image "PLATFORM=${platform}" "$@")"
	if [[ "$(printf '%s\n' "$recipe" | grep -Fc -- "--platform ${platform} " || true)" != 1 ]]; then
		printf 'FAIL: expected exactly one --platform %s in %s\n%s\n' "$platform" "$*" "$recipe" >&2
		return 1
	fi
}
for platform in linux/amd64 linux/arm64; do
	check_platform "$platform" build
	check_platform "$platform" DISTROLESS=1 build
	check_platform "$platform" build-deps
done

fail () {
	printf 'FAIL: %s\n' "$*" >&2
	exit 1
}

dry_run () {
	hermetic_make --no-print-directory -n -o pre_test -o deps_manifest \
		-o deps_build_manifest -o .containerignore.image "$@"
}

# Tags and inputs per architecture. x86_64 is never named, every other
# architecture is, and ASAHI implies both the platform and the architecture.
# want <TAG> <LATEST_TAG> <deps tag> <cyan-deps input tag> <cmacs input> -- <make args>
check_names () {
	local want="$1" actual
	shift
	actual="$(hermetic_make --no-print-directory -s -f - "$@" print_names <<'MAKE'
include Makefile
.PHONY: print_names
print_names:
	@printf '%s %s %s %s %s %s\n' '$(PLATFORM)' '$(TAG)' '$(LATEST_TAG)' \
		'$(lastword $(subst :, ,$(DEPS_CONTAINER)))' '$(lastword $(subst :, ,$(CYAN_DEPS_IMAGE)))' \
		'$(or $(lastword $(subst :, ,$(CMACS_IMAGE))),default)'
MAKE
)"
	[[ "$actual" == "$want" ]] || fail "$*: expected '$want', got '$actual'"
}
check_names 'linux/amd64 45 latest 45-deps 45-cyan-deps default' VERSION=45 PLATFORM=linux/amd64
check_names 'linux/amd64 45-lts-nucleus latest 45-deps 45-cyan-deps default' VERSION=45 PLATFORM=linux/amd64 NUCLEUS=1 LTS=1
check_names 'linux/arm64 45-aarch64 latest-aarch64 45-deps-aarch64 empty 45-aarch64' VERSION=45 PLATFORM=linux/arm64
check_names 'linux/arm64/v8 45-aarch64 latest-aarch64 45-deps-aarch64 empty 45-aarch64' VERSION=45 PLATFORM=linux/arm64/v8
check_names 'linux/arm64 45-nucleus-aarch64 latest-aarch64 45-deps-aarch64 empty empty' VERSION=45 PLATFORM=linux/arm64 NUCLEUS=1
check_names 'linux/arm64 45-cyan-aarch64 latest-aarch64 45-deps-aarch64 45-cyan-deps-aarch64 45-aarch64' VERSION=45 PLATFORM=linux/arm64 CYAN=1
check_names 'linux/arm64 45-cyan-lts-aarch64 latest-aarch64 45-deps-aarch64 45-cyan-deps-lts-aarch64 45-aarch64' VERSION=45 PLATFORM=linux/arm64 CYAN=1 LTS=1
check_names 'linux/arm64 45-asahi latest-aarch64 45-deps-aarch64 empty 45-aarch64' VERSION=45 ASAHI=1
check_names 'linux/arm64 45-nucleus-asahi latest-aarch64 45-deps-aarch64 empty empty' VERSION=45 ASAHI=1 NUCLEUS=1
check_names 'linux/arm64 45-aarch64 latest-aarch64 45-deps-aarch64 empty mine' VERSION=45 PLATFORM=linux/arm64 CMACS_IMAGE=localhost/cmacs:mine
check_names 'linux/amd64 arch latest arch-deps arch-cyan-deps default' BACKEND=arch-bootc

# With no PLATFORM the machine decides.
stub="$(mktemp -d)"
trap 'rm -rf "$stub"' EXIT
printf '#!/bin/bash\n[[ "$1" == -m ]] && echo "$STUB_MACHINE" || echo Linux\n' > "$stub/uname"
chmod +x "$stub/uname"
for machine in x86_64:45 aarch64:45-aarch64 arm64:45-aarch64; do
	got="$(env -i PATH="$stub:$PATH" STUB_MACHINE="${machine%%:*}" make --no-print-directory -s VERSION=45 tag-string)"
	[[ "$got" == "${machine#*:}" ]] || fail "on ${machine%%:*} the default tag is $got"
done

# No aarch64 recipe may write a name the x86_64 build owns.
recipe="$(dry_run VERSION=45 PLATFORM=linux/arm64 CYAN=1 SET_AS_LATEST=1 build push build-deps push-deps build-cyan-deps push-cyan-deps)"
if grep -E '(-t|push|tag) ' <<< "$recipe" | grep -E 'immutablue:' | grep -v aarch64 | grep -q .; then
	fail 'an aarch64 build writes a tag without the architecture'
fi
# The missing cmacs of an architecture stops the build before it starts.
grep -q 'cmacs_image="$(bash scripts/resolve-deps-image.sh "quay.io/zachpodbielniak/cmacs:45-aarch64")" && deps_image=' <<< "$recipe" || fail 'cmacs is not resolved before the build'
grep -Fq -- '--build-arg=CMACS_IMAGE="$cmacs_image"' <<< "$recipe" || fail 'the resolved cmacs is not used'

grep -q 'BASE_IMAGE=quay.io/fedora-asahi-remix-atomic-desktops/base-atomic ' <<< "$(dry_run ASAHI=1 NUCLEUS=1 build)" || fail 'ASAHI NUCLEUS base image'
if dry_run ASAHI=1 PLATFORM=linux/amd64 build > /dev/null 2>&1; then fail 'ASAHI=1 accepted linux/amd64'; fi
for option in LTS ZFS TRUEBLUE; do
	if hermetic_make -s ASAHI=1 "$option=1" backend_check > /dev/null 2>&1; then fail "ASAHI=1 $option=1 accepted"; fi
done
hermetic_make -s ASAHI=1 NUCLEUS=1 KUBERBLUE=1 backend_check > /dev/null || fail 'ASAHI=1 refused'
echo 'PASS: builds select the requested platform and name every architecture but x86_64'
