# ==============================================================================
# Immutablue Build System - Variant Processing Logic
# ==============================================================================
# This file processes the variant definitions from 10-variants-data.mk
# and sets the appropriate variables based on which flags are set.
# ==============================================================================

# ------------------------------------------------------------------------------
# Desktop Variant Template
# ------------------------------------------------------------------------------
# Processes each desktop variant from DESKTOP_VARIANTS
# Sets: GUI_FLAVOR, BASE_IMAGE, TAG, BUILD_OPTIONS, VARIANT
# ------------------------------------------------------------------------------
define DESKTOP_VARIANT_TEMPLATE
ifeq ($$(strip $$(filter-out 0 00,$$($(1)))),)
else
    GUI_FLAVOR := $(2)
    BASE_IMAGE := $(3)
    TAG := $$(TAG)$(4)
    BUILD_OPTIONS := $(5)
    VARIANT := $(6)
endif
endef

# Process desktop variants
$(foreach v,$(DESKTOP_VARIANTS),\
	$(eval $(call DESKTOP_VARIANT_TEMPLATE,$(word 1,$(subst |, ,$v)),$(word 2,$(subst |, ,$v)),$(word 3,$(subst |, ,$v)),$(word 4,$(subst |, ,$v)),$(word 5,$(subst |, ,$v)),$(word 6,$(subst |, ,$v)))))

# ------------------------------------------------------------------------------
# Add-on Variant Template
# ------------------------------------------------------------------------------
# Processes each add-on variant from ADDON_VARIANTS
# Appends to: TAG, BUILD_OPTIONS
# ------------------------------------------------------------------------------
define ADDON_VARIANT_TEMPLATE
ifeq ($$(strip $$(filter-out 0 00,$$($(1)))),)
else
    TAG := $$(TAG)$(2)
    BUILD_OPTIONS := $$(BUILD_OPTIONS),$(3)
endif
endef

# Process add-on variants
$(foreach v,$(ADDON_VARIANTS),\
	$(eval $(call ADDON_VARIANT_TEMPLATE,$(word 1,$(subst |, ,$v)),$(word 2,$(subst |, ,$v)),$(word 3,$(subst |, ,$v)))))

# ------------------------------------------------------------------------------
# Special Variants
# ------------------------------------------------------------------------------
# These require unique handling and cannot use the standard templates.
# Order matters: some special variants need to be processed before others.
# ------------------------------------------------------------------------------

# Special bases replace the selected desktop, but retain independent add-ons.
# Convert the CSV to words for filtering, then back to CSV with one delimiter.
BUILD_OPTION_EMPTY :=
BUILD_OPTION_SPACE := $(BUILD_OPTION_EMPTY) $(BUILD_OPTION_EMPTY)
BUILD_OPTION_COMMA := ,
SPECIAL_BUILD_ADDONS := $(subst $(BUILD_OPTION_SPACE),$(BUILD_OPTION_COMMA),$(strip $(filter-out gui silverblue kinoite sericea onyx vauxite lazurite cosmic,$(subst $(BUILD_OPTION_COMMA),$(BUILD_OPTION_SPACE),$(BUILD_OPTIONS)))))
SPECIAL_BUILD_ADDON_SUFFIX := $(if $(SPECIAL_BUILD_ADDONS),$(BUILD_OPTION_COMMA)$(SPECIAL_BUILD_ADDONS))

# NUCLEUS - Minimal server (no GUI)
ifeq ($(strip $(filter-out 0 00,$(NUCLEUS))),)
else
    BASE_IMAGE := quay.io/fedora-ostree-desktops/base-atomic
    TAG := $(TAG)-nucleus
    BUILD_OPTIONS := nucleus$(SPECIAL_BUILD_ADDON_SUFFIX)
    VARIANT := Server
endif

# DISTROLESS - GNOME OS base (no Fedora version tags)
# DISTROLESS=1 and BACKEND=gnomeos are the same build; either selects both.
ifeq ($(BACKEND),gnomeos)
    DISTROLESS := 1
endif
ifeq ($(strip $(filter-out 0 00,$(DISTROLESS))),)
else
    BACKEND := gnomeos
    GUI_FLAVOR := distroless
    BASE_IMAGE := quay.io/gnome_infrastructure/gnome-build-meta
    BASE_IMAGE_TAG := gnomeos-nightly
    BASE_IMAGE_DEVEL := quay.io/gnome_infrastructure/gnome-build-meta:gnomeos-devel-nightly
    TAG := $(TAG)-distroless
    BUILD_OPTIONS := gui,distroless$(SPECIAL_BUILD_ADDON_SUFFIX)
    VARIANT := None
    IS_DISTROLESS := true
endif

# BAZZITE - Steam Deck gaming (only supports GNOME)
ifeq ($(strip $(filter-out 0 00,$(BAZZITE))),)
else
    GUI_FLAVOR := bazzite
    BASE_IMAGE := ghcr.io/ublue-os/bazzite-deck-gnome
    TAG := $(TAG)-bazzite
    BUILD_OPTIONS := gui,bazzite$(SPECIAL_BUILD_ADDON_SUFFIX)
    VARIANT := Bazzite
endif

# ASAHI - Apple Silicon (modifies base image path)
ifeq ($(strip $(filter-out 0 00,$(ASAHI))),)
else
    # NUCLEUS leaves GUI_FLAVOR at its default; its base is base-atomic.
    BASE_IMAGE := quay.io/fedora-asahi-remix-atomic-desktops/$(if $(strip $(filter-out 0 00,$(NUCLEUS))),base-atomic,$(GUI_FLAVOR))
    TAG := $(TAG)-asahi
    BUILD_OPTIONS := $(BUILD_OPTIONS),asahi
    VARIANT := Asahi
endif

# TRUEBLUE - ZFS + LTS (combined variant with special defaults)
ifeq ($(strip $(filter-out 0 00,$(TRUEBLUE))),)
else
    TAG := $(TAG)-trueblue
    BUILD_OPTIONS := $(BUILD_OPTIONS),trueblue,lts,zfs
    DO_INSTALL_LTS := true
    DO_INSTALL_ZFS := true
endif

# BUILD_A_BLUE_WORKSHOP - Special workshop edition
ifeq ($(strip $(filter-out 0 00,$(BUILD_A_BLUE_WORKSHOP))),)
else
    BASE_IMAGE := quay.io/fedora-ostree-desktops/base-atomic
    TAG := $(TAG)-build-a-blue-workshop
    BUILD_OPTIONS := build_a_blue_workshop$(SPECIAL_BUILD_ADDON_SUFFIX)
endif

# ------------------------------------------------------------------------------
# Post-Processing for Feature Flags
# ------------------------------------------------------------------------------
# These handle the standalone flags that modify behavior

# LTS kernel
ifeq ($(strip $(filter-out 0 00,$(LTS))),)
else
    DO_INSTALL_LTS := true
endif

# Cyan NVIDIA kmods must match the kernel the image will boot, including LTS.
ifeq ($(DO_INSTALL_LTS),true)
    CYAN_KERNEL_PACKAGE := kernel-longterm
    CYAN_LTS_VERSION := $(shell yq '.immutablue.lts_version.$(VERSION)' packages.yaml | tr -d '"')
    CYAN_DEPS_CONTAINER := $(IMAGE):$(VERSION)-cyan-deps-lts$(ARCH_TAG_SUFFIX)
    CYAN_DEPS_CONTAINER_DATE := $(IMAGE):$(VERSION)-cyan-deps-lts$(ARCH_TAG_SUFFIX)-$(shell date +%Y%m%d)
    ifneq ($(strip $(filter-out 0 00,$(CYAN))),)
        CYAN_DEPS_IMAGE := $(CYAN_DEPS_CONTAINER)
    endif
else
    CYAN_KERNEL_PACKAGE := kernel
    CYAN_LTS_VERSION :=
endif

# ZFS modules (no tag suffix — installs ZFS on top of any variant without renaming)
ifeq ($(strip $(filter-out 0 00,$(ZFS))),)
else
    DO_INSTALL_ZFS := true
    BUILD_OPTIONS := $(BUILD_OPTIONS),zfs
endif

# ------------------------------------------------------------------------------
# Computed Values
# ------------------------------------------------------------------------------
# These must be computed AFTER all variant processing is complete
# ------------------------------------------------------------------------------
# The architecture goes last (45-nucleus-aarch64). An ASAHI image is only ever
# aarch64 and its tag already says asahi, so it stays 45-asahi.
ifeq ($(ASAHI_ENABLED),)
    TAG := $(TAG)$(ARCH_TAG_SUFFIX)
endif

DATE_TAG := $(TAG)-$(shell date +%Y%m%d)
FULL_TAG := $(IMAGE):$(TAG)

# Update QCOW2_DIR to use computed TAG
QCOW2_DIR := ./images/qcow2/$(TAG)

# Lima instance name uses computed TAG
LIMA_INSTANCE := immutablue-$(TAG)
LIMA_YAML := $(LIMA_DIR)/$(LIMA_INSTANCE).yaml
