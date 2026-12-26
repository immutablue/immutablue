# ==============================================================================
# Immutablue Build System - Core Variables
# ==============================================================================
# This file contains all fundamental variable definitions used throughout
# the build system. Variables are organized by category.
# ==============================================================================

# ------------------------------------------------------------------------------
# Registry and Image Configuration
# ------------------------------------------------------------------------------
ifndef REGISTRY
    REGISTRY := quay.io/immutablue
endif

BASE_IMAGE := quay.io/fedora-ostree-desktops/silverblue
IMAGE_BASE_TAG := immutablue
IMAGE := $(REGISTRY)/$(IMAGE_BASE_TAG)
CURRENT := 45
MANIFEST := $(IMAGE_BASE_TAG)
VARIANT := Silverblue

# ------------------------------------------------------------------------------
# Backend (the operating system underneath Immutablue; see backends/)
# ------------------------------------------------------------------------------
# fedora-bootc is what every image was built on before backends existed.
#
# ARCHLINUX=1 and FREEBSD=1 are shorthands for BACKEND=arch-bootc and
# BACKEND=freebsd-be. (Not ARCH: that name means a CPU architecture to
# plenty of toolchains.) Only 1/true/yes count.
ifneq ($(filter 1 true yes,$(ARCHLINUX)),)
    BACKEND := arch-bootc
endif
ifneq ($(filter 1 true yes,$(FREEBSD)),)
    BACKEND := freebsd-be
endif
ifndef BACKEND
    BACKEND := fedora-bootc
endif

# A backend may set its own defaults (VERSION, base image) before the variant
# logic runs, e.g. arch-bootc's rolling 'arch' version.
-include backends/$(BACKEND)/backend.mk

# ------------------------------------------------------------------------------
# Build Configuration
# ------------------------------------------------------------------------------
ifndef GUI_FLAVOR
    GUI_FLAVOR := silverblue
endif

ifndef BUILD_OPTIONS
    BUILD_OPTIONS := gui,silverblue
endif

# The architecture the image is built for. PLATFORM=<os>/<arch> always wins (the
# backend may have set its own default above); otherwise ASAHI=1 means arm64,
# the only architecture its base images exist for, and anything else is built
# for the architecture of this machine.
ASAHI_ENABLED := $(strip $(filter-out 0 00,$(ASAHI)))
ifndef PLATFORM
    ifneq ($(ASAHI_ENABLED),)
        PLATFORM := linux/arm64
    else
        PLATFORM := $(if $(filter aarch64 arm64,$(shell uname -m)),linux/arm64,linux/amd64)
    endif
endif

# IMAGE_ARCH is that architecture as 'uname -m' prints it inside the image.
# PLATFORM may carry a variant (linux/arm64/v8), so only its second field counts.
PLATFORM_ARCH := $(word 2,$(subst /, ,$(PLATFORM)))
ifneq ($(filter arm64 aarch64,$(PLATFORM_ARCH)),)
    IMAGE_ARCH := aarch64
else ifneq ($(filter amd64 x86_64,$(PLATFORM_ARCH)),)
    IMAGE_ARCH := x86_64
else ifneq ($(PLATFORM_ARCH),)
    IMAGE_ARCH := $(PLATFORM_ARCH)
else
    $(error PLATFORM=$(PLATFORM) is not <os>/<arch>, e.g. linux/arm64)
endif

ifneq ($(ASAHI_ENABLED),)
ifneq ($(IMAGE_ARCH),aarch64)
    $(error ASAHI=1 is aarch64 only, but PLATFORM=$(PLATFORM); drop PLATFORM or use linux/arm64)
endif
endif

# A tag without an architecture is x86_64: every other one is named, so that it
# never overwrites the x86_64 image (45-aarch64, 45-deps-aarch64). ASAHI images
# are the exception, see makefiles/20-variants-logic.mk.
ARCH_TAG_SUFFIX := $(if $(filter x86_64,$(IMAGE_ARCH)),,-$(IMAGE_ARCH))
LATEST_TAG := latest$(ARCH_TAG_SUFFIX)

ifndef VERSION
    VERSION = $(CURRENT)
endif

ifndef TAG
    TAG = $(VERSION)
endif

ifndef SET_AS_LATEST
    SET_AS_LATEST = 0
endif

# ------------------------------------------------------------------------------
# Test Control
# ------------------------------------------------------------------------------
ifndef SKIP_TEST
    SKIP_TEST := 0
endif

ifndef SKIP
    SKIP :=
endif

# ------------------------------------------------------------------------------
# Runtime Options
# ------------------------------------------------------------------------------
ifndef REBOOT
    REBOOT := 0
endif

ifndef LIMA
    LIMA := 0
endif

ifndef CLASSIC_ISO
    CLASSIC_ISO := 0
endif

# LIVE=1: 'make iso' builds a live installer ISO (backends/<b>/make-live-iso.sh)
ifndef LIVE
    LIVE := 0
endif

# ------------------------------------------------------------------------------
# Feature Flags (Defaults)
# ------------------------------------------------------------------------------
ifndef LTS
    LTS := 0
    DO_INSTALL_LTS := false
endif

ifndef KUBERBLUE_DEV
    KUBERBLUE_DEV := 0
endif

ifndef DO_INSTALL_AKMODS
    DO_INSTALL_AKMODS := false
endif

ifndef ZFS
    ZFS := 0
    DO_INSTALL_ZFS := false
endif

# ------------------------------------------------------------------------------
# Distroless Configuration
# ------------------------------------------------------------------------------
IS_DISTROLESS := false
BASE_IMAGE_TAG := $(VERSION)

ifndef BASE_IMAGE_DEVEL
    BASE_IMAGE_DEVEL := registry.fedoraproject.org/fedora:latest
endif

# ------------------------------------------------------------------------------
# Container Images
# ------------------------------------------------------------------------------
BOOTC_IMAGE_BUILDER := quay.io/centos-bootc/bootc-image-builder:latest
SYFT_IMAGE := docker.io/anchore/syft:latest
DEPS_CONTAINER := $(IMAGE):$(VERSION)-deps$(ARCH_TAG_SUFFIX)
DEPS_CONTAINER_DATE := $(IMAGE):$(VERSION)-deps$(ARCH_TAG_SUFFIX)-$(shell date +%Y%m%d)
CYAN_DEPS_CONTAINER := $(IMAGE):$(VERSION)-cyan-deps$(ARCH_TAG_SUFFIX)
CYAN_DEPS_CONTAINER_DATE := $(IMAGE):$(VERSION)-cyan-deps$(ARCH_TAG_SUFFIX)-$(shell date +%Y%m%d)
# The image build mounts cyan-deps even when it is not a CYAN one. There is no
# such image for every architecture, so off x86_64 a build that does not need
# it uses the Containerfile's 'empty' stage.
ifneq ($(ARCH_TAG_SUFFIX),)
ifeq ($(strip $(filter-out 0 00,$(CYAN))),)
    CYAN_DEPS_IMAGE ?= empty
endif
endif
CYAN_DEPS_IMAGE ?= quay.io/immutablue/immutablue:$(VERSION)-cyan-deps$(ARCH_TAG_SUFFIX)
CYAN_KERNEL_VERSION ?=
CYAN_KERNEL_PACKAGE := kernel
CYAN_LTS_VERSION :=

# ------------------------------------------------------------------------------
# Output Directories
# ------------------------------------------------------------------------------
ISO_DIR := ./iso
RAW_DIR := ./raw
AMI_DIR := ./ami
GCE_DIR := ./gce
VHD_DIR := ./vhd
VMDK_DIR := ./vmdk
ANACONDA_ISO_DIR := ./anaconda-iso
QCOW2_DIR := ./images/qcow2/$(TAG)
SBOM_DIR := ./sbom
LIMA_DIR := ./.lima
DISTROLESS_DIR := ./distroless-images

# ------------------------------------------------------------------------------
# S3 Configuration
# ------------------------------------------------------------------------------
S3_HOST := us-east-1.linodeobjects.com
S3_BUCKET := immutablue
S3_COMMON_OPTS := --host=$(S3_HOST) --host-bucket='%(bucket)s.$(S3_HOST)' --acl-public

# ------------------------------------------------------------------------------
# Distroless Image Settings
# ------------------------------------------------------------------------------
DISTROLESS_IMG := $(DISTROLESS_DIR)/bootable-$(TAG).img
DISTROLESS_IMG_SIZE := 50G
DISTROLESS_FILESYSTEM := btrfs
