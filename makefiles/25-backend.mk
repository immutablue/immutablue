# ==============================================================================
# Immutablue Build System - Backend Selection
# ==============================================================================
# A backend is the operating system Immutablue is layered onto. Each lives in
# backends/<name>/ with its own Containerfile, deps Containerfile and
# backend.yaml; see backends/lib/interface.sh for the contract.
#
#   make build                          # BACKEND=fedora-bootc (default)
#   make BACKEND=arch-bootc build
#
# Included after 20-variants-logic.mk, so variant flags that imply a backend
# have already been applied.
# ==============================================================================

BACKEND_DIR := backends/$(BACKEND)

# Base image set by backends/<backend>/backend.mk wins over the Fedora base
# images the variant flags (NUCLEUS, ...) select.
ifdef BACKEND_BASE_IMAGE
    BASE_IMAGE := $(BACKEND_BASE_IMAGE)
endif
ifdef BACKEND_BASE_IMAGE_TAG
    BASE_IMAGE_TAG := $(BACKEND_BASE_IMAGE_TAG)
endif

# Backends that build the in-house C projects get the digest-pinned deps image;
# the others build against their Containerfile's empty 'no-deps' stage.
BACKEND_INHOUSE_DEPS := $(shell yq '.provides // [] | contains(["inhouse_deps"])' $(BACKEND_DIR)/backend.yaml 2>/dev/null)

# Backends whose deps image may exist only locally (not yet published) let the
# resolver fall back to local storage; fedora-bootc never does.
BACKEND_DEPS_RESOLVE_FLAGS := $(if $(filter true,$(shell yq '.deps_local_fallback // false' $(BACKEND_DIR)/backend.yaml 2>/dev/null)),--allow-local,)
CONTAINERFILE := $(BACKEND_DIR)/Containerfile
# A backend may reuse another backend's deps image (gnomeos runs the binaries
# built for Fedora): backend.yaml 'deps_backend'.
BACKEND_DEPS_FROM := $(shell yq '.deps_backend // "$(BACKEND)"' $(BACKEND_DIR)/backend.yaml 2>/dev/null)
DEPS_CONTAINERFILE := backends/$(or $(BACKEND_DEPS_FROM),$(BACKEND))/deps.Containerfile

# cmacs is published per architecture under the same naming: cmacs:45 is x86_64
# and cmacs:45-aarch64 is not. buildah does not refuse a base of the wrong
# architecture, so off x86_64 the image is named here and resolved before the
# build (CMACS_RESOLVE): a missing one stops 'make build' instead of putting
# foreign binaries in the image. NUCLEUS does not install cmacs and uses the
# Containerfile's 'empty' stage. A CMACS_IMAGE= of your own is used as given.
CMACS_RESOLVE :=
ifneq ($(ARCH_TAG_SUFFIX),)
ifneq ($(filter fedora-bootc gnomeos,$(BACKEND)),)
ifndef CMACS_IMAGE
ifneq ($(filter nucleus,$(subst $(BUILD_OPTION_COMMA), ,$(BUILD_OPTIONS))),)
    CMACS_IMAGE := empty
else
    CMACS_IMAGE := quay.io/zachpodbielniak/cmacs:$(VERSION)$(ARCH_TAG_SUFFIX)
    CMACS_RESOLVE := cmacs_image="$$(bash scripts/resolve-deps-image.sh "$(CMACS_IMAGE)")" &&
endif
endif
endif
endif

# ------------------------------------------------------------------------------
# backend_check: refuse a build that cannot work before podman starts.
#
# Verifies the backend exists, that this host can build it, and that every
# build option is supported by it (variants/<option>.yaml 'requires').
# ------------------------------------------------------------------------------
.PHONY: backend_check
backend_check:
	@bash scripts/check-backend.sh "$(BACKEND)" "$(BUILD_OPTIONS)"

.PHONY: backend
backend:
	@echo "$(BACKEND)"

# ------------------------------------------------------------------------------
# bootc-disk-image: a UEFI-bootable raw disk from the built image, for bootc
# backends bootc-image-builder does not support (arch-bootc). Uses
# 'bootc install to-disk' from the image itself; needs sudo.
#
#   make BACKEND=arch-bootc NUCLEUS=1 bootc-disk-image
#   make BACKEND=arch-bootc NUCLEUS=1 run-bootc-disk-image
# ------------------------------------------------------------------------------
BOOTC_DISK_IMAGE := ./images/disk/$(TAG).img
OVMF_CODE ?= /usr/share/edk2/ovmf/OVMF_CODE.fd

.PHONY: bootc-disk-image run-bootc-disk-image
bootc-disk-image:
	bash backends/lib/bootc-disk-image.sh "$(IMAGE):$(TAG)" "$(BOOTC_DISK_IMAGE)"

run-bootc-disk-image:
	qemu-system-x86_64 -machine q35 -enable-kvm -cpu host -m 4096 -smp 2 \
		-drive if=pflash,format=raw,readonly=on,file=$(OVMF_CODE) \
		-drive file=$(BOOTC_DISK_IMAGE),format=raw,if=virtio \
		-nic user,model=virtio-net-pci \
		-nographic

# A backend without a deps.Containerfile (freebsd-be, for now) has no deps
# image to build; say so instead of failing inside buildah.
$(DEPS_CONTAINERFILE):
	@echo "ERROR: BACKEND=$(BACKEND) has no deps container ($(DEPS_CONTAINERFILE) does not exist)" >&2
	@exit 1

# bootc-disk-libvirt: import the bootc-disk-image result into libvirt
# (qemu:///system) as domain immutablue-<tag>, UEFI, SPICE console -- it shows
# up and boots in virt-manager. backend.yaml 'osinfo' names the guest OS.
#
#   make BACKEND=arch-bootc bootc-disk-image bootc-disk-libvirt
BACKEND_OSINFO := $(shell yq '.osinfo // "detect=on,require=off"' $(BACKEND_DIR)/backend.yaml 2>/dev/null)

.PHONY: bootc-disk-libvirt
bootc-disk-libvirt:
	bash backends/lib/libvirt-import.sh --replace --uefi --osinfo "$(BACKEND_OSINFO)" \
		"immutablue-$(TAG)" "$(BOOTC_DISK_IMAGE)"
