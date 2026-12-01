# ==============================================================================
# Immutablue Build System - Image Generation Targets
# ==============================================================================
# This file generates bootc images (ISO, Raw, AMI, GCE, VHD, VMDK, QCOW2)
# using bootc-image-builder with unified patterns.
# ==============================================================================

# ------------------------------------------------------------------------------
# Guard Target for Distroless
# ------------------------------------------------------------------------------
_check_not_distroless:
ifeq ($(DISTROLESS),1)
	@echo "ERROR: This target is not supported for distroless builds."
	@echo "bootc-image-builder requires dnf which GNOME OS does not have."
	@echo ""
	@echo "For distroless, use the container image directly with:"
	@echo "  podman run -it $(IMAGE):$(TAG)"
	@exit 1
endif

# ------------------------------------------------------------------------------
# ISO Generation
# ------------------------------------------------------------------------------
# A backend that bootc-image-builder cannot handle (arch-bootc, freebsd-be)
# ships its own backends/<b>/make-iso.sh <image> <output.iso>; ISO_AUTOINSTALL
# bakes an unattended install to that disk into the ISO (tests only). On
# freebsd-be ISO_AUTOINSTALL may name several disks ("vtbd0 vtbd1"), and
# ISO_AUTOINSTALL_LAYOUT / _SWAP / _PASSPHRASE / _USER (with _USER_PASSWORD) /
# _DISPLAY_MANAGER choose the layout, swap, GELI encryption, first user and
# login screen of that install.
#
# LIVE=1 builds a live installer ISO instead, as Bazzite's: the image boots
# as a live desktop with Anaconda, which installs the image carried on the
# ISO (backends/<b>/make-live-iso.sh). arch-bootc and freebsd-be ISOs are
# live systems already, so LIVE=1 changes nothing there.
# LIVE_NAME="<name>" brands the live ISO (volume label, boot menu, Anaconda,
# the ZFS installer); it defaults to Immutablue.
# An ISO with ISO_AUTOINSTALL wipes a disk at boot without asking: never name
# it like the installer people download.
LIVE_ISO_NAME = immutablue-$(TAG)-live$(if $(ISO_AUTOINSTALL),.autoinstall-test).iso

iso: _check_not_distroless
ifeq ($(LIVE)$(wildcard backends/$(BACKEND)/make-live-iso.sh),1backends/$(BACKEND)/make-live-iso.sh)
	@if echo "$(BUILD_OPTIONS)" | grep -qw nucleus; then \
		echo "ERROR: LIVE=1 needs a desktop image; $(TAG) has none (use 'make iso')"; \
		exit 1; \
	fi
	@mkdir -p $(ISO_DIR)
	bash backends/$(BACKEND)/make-live-iso.sh $(if $(ISO_AUTOINSTALL),--autoinstall "$(ISO_AUTOINSTALL)") \
		$(if $(ISO_AUTOINSTALL_LAYOUT),--autoinstall-layout $(ISO_AUTOINSTALL_LAYOUT)) \
		$(if $(ISO_AUTOINSTALL_PASSPHRASE),--autoinstall-passphrase "$(ISO_AUTOINSTALL_PASSPHRASE)") \
		$(if $(LIVE_NAME),--name "$(LIVE_NAME)") \
		$(IMAGE):$(TAG) $(ISO_DIR)/$(LIVE_ISO_NAME)
	cd $(ISO_DIR) && sha256sum $(LIVE_ISO_NAME) > $(LIVE_ISO_NAME).CHECKSUM
	@echo "Live ISO built: $(ISO_DIR)/$(LIVE_ISO_NAME)"
else ifneq ($(wildcard backends/$(BACKEND)/make-iso.sh),)
	@mkdir -p $(ISO_DIR)
	bash backends/$(BACKEND)/make-iso.sh $(if $(ISO_AUTOINSTALL),--autoinstall "$(ISO_AUTOINSTALL)") \
		$(if $(ISO_AUTOINSTALL_LAYOUT),--autoinstall-layout $(ISO_AUTOINSTALL_LAYOUT)) \
		$(if $(ISO_AUTOINSTALL_SWAP),--autoinstall-swap $(ISO_AUTOINSTALL_SWAP)) \
		$(if $(ISO_AUTOINSTALL_PASSPHRASE),--autoinstall-passphrase "$(ISO_AUTOINSTALL_PASSPHRASE)") \
		$(if $(ISO_AUTOINSTALL_USER),--autoinstall-user "$(ISO_AUTOINSTALL_USER)" --autoinstall-user-password "$(ISO_AUTOINSTALL_USER_PASSWORD)") \
		$(if $(ISO_AUTOINSTALL_DISPLAY_MANAGER),--autoinstall-display-manager $(ISO_AUTOINSTALL_DISPLAY_MANAGER)) \
		$(IMAGE):$(TAG) $(ISO_DIR)/immutablue-$(TAG).iso
	cd $(ISO_DIR) && sha256sum immutablue-$(TAG).iso > immutablue-$(TAG).iso.CHECKSUM
	@echo "ISO built: $(ISO_DIR)/immutablue-$(TAG).iso"
else ifeq ($(CLASSIC_ISO),1)
	@echo "Building classic ISO using build-container-installer..."
	$(MAKE) _iso_classic
else
	@echo "Building ISO using bootc-image-builder..."
	$(MAKE) _iso_bootc
endif

iso-config:
	@./scripts/generate-image-config.sh iso $(ISO_DIR)/config-$(TAG).toml

# ------------------------------------------------------------------------------
# Kickstart Override Resolution — _iso_bootc and anaconda-iso targets
# ------------------------------------------------------------------------------
# These targets resolve the Anaconda kickstart configuration using a cascading
# priority chain. The first match wins; remaining levels are skipped.
#
#   Priority 1 — iso/config-<TAG>.toml
#     Full bootc-image-builder config override. Highest priority. If this file
#     exists the entire config (including kickstart) is taken from it directly.
#     Example: iso/config-43-kuberblue-nucleus.toml
#
#   Priority 2 — iso/kickstart-<TAG>.ks
#     Per-tag custom kickstart in the iso/ directory. Not checked into the repo
#     by default — create it to customize a specific tag's install behaviour.
#     Example: iso/kickstart-43-kuberblue-nucleus.ks
#
#   Priority 3 — kickstart/<TAG>.ks
#     Variant-level kickstart checked into the repo's kickstart/ directory.
#     Useful when a variant always needs a specific kickstart regardless of
#     where the build is run.
#     Example: kickstart/43-kuberblue-nucleus.ks
#
#   Priority 4 — kickstart/kuberblue-default.ks (kuberblue builds only)
#     Auto-selected when BUILD_OPTIONS contains "kuberblue" and no higher-
#     priority override is found. Provides a fully automated unattended install
#     suitable for kuberblue cluster nodes.
#
#     ISO_SSH_KEY=<public key file> adds that key for the kuberblue user. The
#     accounts are locked, so without a key the build stops: nobody could log
#     in. ISO_SSH_KEY=none builds it anyway (e.g. keys come from cloud-init).
#
#   Priority 5 — Interactive firstboot (all other builds)
#     GNOME Initial Setup is enabled on first boot. No kickstart is embedded.
#     Recommended for end-user distributed ISOs.
# ------------------------------------------------------------------------------
_iso_bootc:
	@echo "Building bootc ISO for $(IMAGE):$(TAG)..."
	@mkdir -p $(ISO_DIR)/.build-$(TAG)
	@if [ -f "$(ISO_DIR)/config-$(TAG).toml" ]; then \
		echo "Using existing config: $(ISO_DIR)/config-$(TAG).toml"; \
		cp $(ISO_DIR)/config-$(TAG).toml $(ISO_DIR)/.build-$(TAG)/config.toml; \
	elif [ -f "$(ISO_DIR)/kickstart-$(TAG).ks" ]; then \
		echo "Using custom kickstart: $(ISO_DIR)/kickstart-$(TAG).ks"; \
		./scripts/generate-image-config.sh iso $(ISO_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive --kickstart $(ISO_DIR)/kickstart-$(TAG).ks; \
	elif [ -f "kickstart/$(TAG).ks" ]; then \
		echo "Using variant kickstart: kickstart/$(TAG).ks"; \
		./scripts/generate-image-config.sh iso $(ISO_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive --kickstart kickstart/$(TAG).ks; \
	elif echo "$(BUILD_OPTIONS)" | grep -qw "kuberblue"; then \
		echo "Kuberblue detected - using default kuberblue kickstart"; \
		./scripts/kuberblue-kickstart.sh kickstart/kuberblue-default.ks "$(ISO_SSH_KEY)" > $(ISO_DIR)/.build-$(TAG)/kuberblue.ks || exit 1; \
		./scripts/generate-image-config.sh iso $(ISO_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive --kickstart $(ISO_DIR)/.build-$(TAG)/kuberblue.ks; \
	else \
		echo "No user config found - enabling interactive first-boot setup"; \
		./scripts/generate-image-config.sh iso $(ISO_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive; \
	fi
	sudo podman pull $(IMAGE):$(TAG)
	sudo podman run \
		--rm -it --privileged \
		--security-opt label=type:unconfined_t \
		-v $(ISO_DIR)/.build-$(TAG):/output:z \
		-v /var/lib/containers/storage:/var/lib/containers/storage \
		-v $(ISO_DIR)/.build-$(TAG)/config.toml:/config.toml:ro \
		-v $(CURDIR)/build/osbuild-patches/org.osbuild.grub2.iso:/usr/lib/osbuild/stages/org.osbuild.grub2.iso:ro \
		-v $(CURDIR)/build/osbuild-patches/org.osbuild.grub2.iso.legacy:/usr/lib/osbuild/stages/org.osbuild.grub2.iso.legacy:ro \
		-v $(CURDIR)/build/osbuild-patches/org.osbuild.isolinux:/usr/lib/osbuild/stages/org.osbuild.isolinux:ro \
		$(BOOTC_IMAGE_BUILDER) \
		--type iso --rootfs btrfs --config /config.toml \
		$(IMAGE):$(TAG)
	sudo chown -R $$(id -u):$$(id -g) $(ISO_DIR)/.build-$(TAG)
	mv $(ISO_DIR)/.build-$(TAG)/bootiso/install.iso $(ISO_DIR)/immutablue-$(TAG).iso
	rm -rf $(ISO_DIR)/.build-$(TAG)
	sha256sum $(ISO_DIR)/immutablue-$(TAG).iso > "$(ISO_DIR)/immutablue-$(TAG).iso.CHECKSUM"
	@echo ""
	@echo "ISO built: $(ISO_DIR)/immutablue-$(TAG).iso"

# Flatpak remote used when bundling refs into the classic ISO. Matches the
# remote that flatpak_config() adds on the installed system, so an ISO install
# and a post-install `immutablue install` pull from the same place.
FLATPAK_REMOTE_NAME ?= flathub
FLATPAK_REMOTE_URL  ?= https://flathub.org/repo/flathub.flatpakrepo

# The classic (build-container-installer) ISO path is the only one that can
# bundle flatpaks into the installation media; bootc-image-builder cannot.
#
# flatpak_refs/flatpaks has always been declared as a prerequisite here, so the
# file was regenerated on every classic ISO build -- and then never passed to
# the installer, which meant every classic ISO shipped with zero flatpaks
# despite the machinery being wired up. FLATPAK_REMOTE_REFS_DIR closes that:
# the installer cats every file in the given directory and collects the refs.
_iso_classic: flatpak_refs/flatpaks
	@echo "Building classic ISO for $(IMAGE):$(TAG)..."
	mkdir -p $(ISO_DIR)
	sudo podman run \
		--name immutablue-build --rm --privileged \
		--volume $(ISO_DIR):/build-container-installer/build \
		--volume $(CURDIR)/flatpak_refs:/flatpak_refs:ro \
		ghcr.io/jasonn3/build-container-installer:latest \
		VERSION=$(VERSION) \
		IMAGE_NAME=$(IMAGE_BASE_TAG) \
		IMAGE_TAG=$(TAG) \
		IMAGE_REPO=$(REGISTRY) \
		IMAGE_SIGNED=false \
		VARIANT=$(VARIANT) \
		FLATPAK_REMOTE_NAME=$(FLATPAK_REMOTE_NAME) \
		FLATPAK_REMOTE_URL=$(FLATPAK_REMOTE_URL) \
		FLATPAK_REMOTE_REFS_DIR=/flatpak_refs \
		ISO_NAME="build/immutablue-$(TAG).iso"
	@echo ""
	@echo "Classic ISO built: $(ISO_DIR)/immutablue-$(TAG).iso"

# ------------------------------------------------------------------------------
# Raw Disk Image Generation
# ------------------------------------------------------------------------------
raw-config:
	@./scripts/generate-image-config.sh raw $(RAW_DIR)/config-$(TAG).toml

raw: _check_not_distroless
	@echo "Building raw disk image for $(IMAGE):$(TAG)..."
	@mkdir -p $(RAW_DIR)/.build-$(TAG)
	@if [ -f "$(RAW_DIR)/config-$(TAG).toml" ]; then \
		cp $(RAW_DIR)/config-$(TAG).toml $(RAW_DIR)/.build-$(TAG)/config.toml; \
	else \
		./scripts/generate-image-config.sh raw $(RAW_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive; \
	fi
	sudo podman pull $(IMAGE):$(TAG)
	sudo podman run \
		--rm -it --privileged \
		--security-opt label=type:unconfined_t \
		-v $(RAW_DIR)/.build-$(TAG):/output:z \
		-v /var/lib/containers/storage:/var/lib/containers/storage \
		-v $(RAW_DIR)/.build-$(TAG)/config.toml:/config.toml:ro \
		$(BOOTC_IMAGE_BUILDER) \
		--type raw --rootfs btrfs --config /config.toml \
		$(IMAGE):$(TAG)
	sudo chown -R $$(id -u):$$(id -g) $(RAW_DIR)/.build-$(TAG)
	@echo "Compressing with zstd..."
	zstd -T4 -5 $(RAW_DIR)/.build-$(TAG)/image/disk.raw -o $(RAW_DIR)/immutablue-$(TAG).img.zst
	rm -rf $(RAW_DIR)/.build-$(TAG)
	@echo ""
	@echo "Raw image built: $(RAW_DIR)/immutablue-$(TAG).img.zst"
	@echo "To extract: zstd -d $(RAW_DIR)/immutablue-$(TAG).img.zst -o immutablue-$(TAG).img"

# ------------------------------------------------------------------------------
# AMI (Amazon Machine Image) Generation
# ------------------------------------------------------------------------------
ami-config:
	@./scripts/generate-image-config.sh ami $(AMI_DIR)/config-$(TAG).toml

ami: _check_not_distroless
	@echo "Building AMI for $(IMAGE):$(TAG)..."
	@mkdir -p $(AMI_DIR)/.build-$(TAG)
	@if [ -f "$(AMI_DIR)/config-$(TAG).toml" ]; then \
		cp $(AMI_DIR)/config-$(TAG).toml $(AMI_DIR)/.build-$(TAG)/config.toml; \
	else \
		./scripts/generate-image-config.sh ami $(AMI_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive; \
	fi
	sudo podman pull $(IMAGE):$(TAG)
	sudo podman run \
		--rm -it --privileged \
		--security-opt label=type:unconfined_t \
		-v $(AMI_DIR)/.build-$(TAG):/output:z \
		-v /var/lib/containers/storage:/var/lib/containers/storage \
		-v $(AMI_DIR)/.build-$(TAG)/config.toml:/config.toml:ro \
		$(BOOTC_IMAGE_BUILDER) \
		--type ami --rootfs btrfs --config /config.toml \
		$(IMAGE):$(TAG)
	sudo chown -R $$(id -u):$$(id -g) $(AMI_DIR)/.build-$(TAG)
	mv $(AMI_DIR)/.build-$(TAG)/image/disk.raw $(AMI_DIR)/immutablue-$(TAG).ami.raw
	rm -rf $(AMI_DIR)/.build-$(TAG)
	@echo ""
	@echo "AMI built: $(AMI_DIR)/immutablue-$(TAG).ami.raw"
	@echo "Upload to AWS with: aws ec2 import-image"

# ------------------------------------------------------------------------------
# GCE (Google Compute Engine) Image Generation
# ------------------------------------------------------------------------------
gce-config:
	@./scripts/generate-image-config.sh gce $(GCE_DIR)/config-$(TAG).toml

gce: _check_not_distroless
	@echo "Building GCE image for $(IMAGE):$(TAG)..."
	@mkdir -p $(GCE_DIR)/.build-$(TAG)
	@if [ -f "$(GCE_DIR)/config-$(TAG).toml" ]; then \
		cp $(GCE_DIR)/config-$(TAG).toml $(GCE_DIR)/.build-$(TAG)/config.toml; \
	else \
		./scripts/generate-image-config.sh gce $(GCE_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive; \
	fi
	sudo podman pull $(IMAGE):$(TAG)
	sudo podman run \
		--rm -it --privileged \
		--security-opt label=type:unconfined_t \
		-v $(GCE_DIR)/.build-$(TAG):/output:z \
		-v /var/lib/containers/storage:/var/lib/containers/storage \
		-v $(GCE_DIR)/.build-$(TAG)/config.toml:/config.toml:ro \
		$(BOOTC_IMAGE_BUILDER) \
		--type gce --rootfs btrfs --config /config.toml \
		$(IMAGE):$(TAG)
	sudo chown -R $$(id -u):$$(id -g) $(GCE_DIR)/.build-$(TAG)
	mv $(GCE_DIR)/.build-$(TAG)/image/disk.tar.gz $(GCE_DIR)/immutablue-$(TAG).gce.tar.gz
	rm -rf $(GCE_DIR)/.build-$(TAG)
	@echo ""
	@echo "GCE image built: $(GCE_DIR)/immutablue-$(TAG).gce.tar.gz"
	@echo "Upload to GCS with: gsutil cp $(GCE_DIR)/immutablue-$(TAG).gce.tar.gz gs://your-bucket/"

# ------------------------------------------------------------------------------
# VHD (Virtual Hard Disk) Image Generation
# ------------------------------------------------------------------------------
vhd-config:
	@./scripts/generate-image-config.sh vhd $(VHD_DIR)/config-$(TAG).toml

vhd: _check_not_distroless
	@echo "Building VHD image for $(IMAGE):$(TAG)..."
	@mkdir -p $(VHD_DIR)/.build-$(TAG)
	@if [ -f "$(VHD_DIR)/config-$(TAG).toml" ]; then \
		cp $(VHD_DIR)/config-$(TAG).toml $(VHD_DIR)/.build-$(TAG)/config.toml; \
	else \
		./scripts/generate-image-config.sh vhd $(VHD_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive; \
	fi
	sudo podman pull $(IMAGE):$(TAG)
	sudo podman run \
		--rm -it --privileged \
		--security-opt label=type:unconfined_t \
		-v $(VHD_DIR)/.build-$(TAG):/output:z \
		-v /var/lib/containers/storage:/var/lib/containers/storage \
		-v $(VHD_DIR)/.build-$(TAG)/config.toml:/config.toml:ro \
		$(BOOTC_IMAGE_BUILDER) \
		--type vhd --rootfs btrfs --config /config.toml \
		$(IMAGE):$(TAG)
	sudo chown -R $$(id -u):$$(id -g) $(VHD_DIR)/.build-$(TAG)
	mv $(VHD_DIR)/.build-$(TAG)/image/disk.vhd $(VHD_DIR)/immutablue-$(TAG).vhd
	rm -rf $(VHD_DIR)/.build-$(TAG)
	@echo ""
	@echo "VHD image built: $(VHD_DIR)/immutablue-$(TAG).vhd"
	@echo "Use with Azure, Hyper-V, or Virtual PC"

# ------------------------------------------------------------------------------
# VMDK (VMware Disk) Image Generation
# ------------------------------------------------------------------------------
vmdk-config:
	@./scripts/generate-image-config.sh vmdk $(VMDK_DIR)/config-$(TAG).toml

vmdk: _check_not_distroless
	@echo "Building VMDK image for $(IMAGE):$(TAG)..."
	@mkdir -p $(VMDK_DIR)/.build-$(TAG)
	@if [ -f "$(VMDK_DIR)/config-$(TAG).toml" ]; then \
		cp $(VMDK_DIR)/config-$(TAG).toml $(VMDK_DIR)/.build-$(TAG)/config.toml; \
	else \
		./scripts/generate-image-config.sh vmdk $(VMDK_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive; \
	fi
	sudo podman pull $(IMAGE):$(TAG)
	sudo podman run \
		--rm -it --privileged \
		--security-opt label=type:unconfined_t \
		-v $(VMDK_DIR)/.build-$(TAG):/output:z \
		-v /var/lib/containers/storage:/var/lib/containers/storage \
		-v $(VMDK_DIR)/.build-$(TAG)/config.toml:/config.toml:ro \
		$(BOOTC_IMAGE_BUILDER) \
		--type vmdk --rootfs btrfs --config /config.toml \
		$(IMAGE):$(TAG)
	sudo chown -R $$(id -u):$$(id -g) $(VMDK_DIR)/.build-$(TAG)
	mv $(VMDK_DIR)/.build-$(TAG)/image/disk.vmdk $(VMDK_DIR)/immutablue-$(TAG).vmdk
	rm -rf $(VMDK_DIR)/.build-$(TAG)
	@echo ""
	@echo "VMDK image built: $(VMDK_DIR)/immutablue-$(TAG).vmdk"
	@echo "Use with VMware vSphere, Workstation, or Fusion"

# ------------------------------------------------------------------------------
# Anaconda ISO Generation
# ------------------------------------------------------------------------------
anaconda-iso-config:
	@./scripts/generate-image-config.sh anaconda-iso $(ANACONDA_ISO_DIR)/config-$(TAG).toml

anaconda-iso:
	@echo "Building Anaconda ISO for $(IMAGE):$(TAG)..."
	@mkdir -p $(ANACONDA_ISO_DIR)/.build-$(TAG)
	@if [ -f "$(ANACONDA_ISO_DIR)/config-$(TAG).toml" ]; then \
		cp $(ANACONDA_ISO_DIR)/config-$(TAG).toml $(ANACONDA_ISO_DIR)/.build-$(TAG)/config.toml; \
	elif [ -f "$(ANACONDA_ISO_DIR)/kickstart-$(TAG).ks" ]; then \
		echo "Using custom kickstart: $(ANACONDA_ISO_DIR)/kickstart-$(TAG).ks"; \
		./scripts/generate-image-config.sh anaconda-iso $(ANACONDA_ISO_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive --kickstart $(ANACONDA_ISO_DIR)/kickstart-$(TAG).ks; \
	elif [ -f "kickstart/$(TAG).ks" ]; then \
		echo "Using variant kickstart: kickstart/$(TAG).ks"; \
		./scripts/generate-image-config.sh anaconda-iso $(ANACONDA_ISO_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive --kickstart kickstart/$(TAG).ks; \
	elif echo "$(BUILD_OPTIONS)" | grep -qw "kuberblue"; then \
		echo "Kuberblue detected - using default kuberblue kickstart"; \
		./scripts/kuberblue-kickstart.sh kickstart/kuberblue-default.ks "$(ISO_SSH_KEY)" > $(ANACONDA_ISO_DIR)/.build-$(TAG)/kuberblue.ks || exit 1; \
		./scripts/generate-image-config.sh anaconda-iso $(ANACONDA_ISO_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive --kickstart $(ANACONDA_ISO_DIR)/.build-$(TAG)/kuberblue.ks; \
	else \
		echo "No user config found - enabling interactive first-boot setup"; \
		./scripts/generate-image-config.sh anaconda-iso $(ANACONDA_ISO_DIR)/.build-$(TAG)/config.toml --no-user --non-interactive; \
	fi
	sudo podman pull $(IMAGE):$(TAG)
	sudo podman run \
		--rm -it --privileged \
		--security-opt label=type:unconfined_t \
		-v $(ANACONDA_ISO_DIR)/.build-$(TAG):/output:z \
		-v /var/lib/containers/storage:/var/lib/containers/storage \
		-v $(ANACONDA_ISO_DIR)/.build-$(TAG)/config.toml:/config.toml:ro \
		$(BOOTC_IMAGE_BUILDER) \
		--type anaconda-iso --rootfs btrfs --config /config.toml \
		$(IMAGE):$(TAG)
	sudo chown -R $$(id -u):$$(id -g) $(ANACONDA_ISO_DIR)/.build-$(TAG)
	mv $(ANACONDA_ISO_DIR)/.build-$(TAG)/bootiso/install.iso $(ANACONDA_ISO_DIR)/immutablue-$(TAG)-anaconda.iso
	rm -rf $(ANACONDA_ISO_DIR)/.build-$(TAG)
	@echo ""
	@echo "Anaconda ISO built: $(ANACONDA_ISO_DIR)/immutablue-$(TAG)-anaconda.iso"
	@echo "This ISO auto-installs to the first disk found"

# ------------------------------------------------------------------------------
# Run Targets (QEMU Testing)
# ------------------------------------------------------------------------------
run_iso:
	@if [ ! -f "$(ISO_DIR)/immutablue-$(TAG).iso" ]; then \
		echo "Error: No ISO found. Run 'make iso' first."; \
		exit 1; \
	fi
	@echo "Booting ISO: $(ISO_DIR)/immutablue-$(TAG).iso"
	@echo "Web console: http://localhost:8006"
	$(call CONTAINERIZED_QEMU_TEMPLATE,$(CURDIR)/$(ISO_DIR)/immutablue-$(TAG).iso)

run_iso_qemu:
	@if [ ! -f "$(ISO_DIR)/immutablue-$(TAG).iso" ]; then \
		echo "Error: No ISO found. Run 'make iso' first."; \
		exit 1; \
	fi
	@if [ ! -f "$(ISO_DIR)/.install-disk.qcow2" ]; then \
		echo "Creating installation target disk..."; \
		qemu-img create -f qcow2 $(ISO_DIR)/.install-disk.qcow2 64G; \
	fi
	@echo "Booting ISO: $(ISO_DIR)/immutablue-$(TAG).iso"
	@echo "SSH: ssh -p 2222 <user>@localhost (after install)"
	@echo "Exit: Ctrl-A X"
	sudo qemu-system-x86_64 \
		-enable-kvm -m 4G -smp 4 -cpu host \
		-cdrom $(ISO_DIR)/immutablue-$(TAG).iso \
		-drive file=$(ISO_DIR)/.install-disk.qcow2,format=qcow2,if=virtio \
		-boot d \
		-nic user,hostfwd=tcp::2222-:22 \
		-nographic -serial mon:stdio

run_raw:
	@if [ ! -f "$(RAW_DIR)/immutablue-$(TAG).img.zst" ]; then \
		echo "Error: No raw image found. Run 'make raw' first."; \
		exit 1; \
	fi
	@echo "Extracting compressed image..."
	zstd -d $(RAW_DIR)/immutablue-$(TAG).img.zst -o $(RAW_DIR)/.run-tmp.img -f
	@echo "Booting raw image..."
	@echo "Web console: http://localhost:8006"
	$(call CONTAINERIZED_QEMU_TEMPLATE,$(CURDIR)/$(RAW_DIR)/.run-tmp.img)
	@rm -f $(RAW_DIR)/.run-tmp.img

run_raw_qemu:
	@if [ ! -f "$(RAW_DIR)/immutablue-$(TAG).img.zst" ]; then \
		echo "Error: No raw image found. Run 'make raw' first."; \
		exit 1; \
	fi
	@echo "Extracting compressed image..."
	zstd -d $(RAW_DIR)/immutablue-$(TAG).img.zst -o $(RAW_DIR)/.run-tmp.img -f
	@echo "Booting raw image..."
	@echo "SSH: ssh -p 2222 immutablue@localhost (if configured)"
	@echo "Exit: Ctrl-A X"
	sudo qemu-system-x86_64 \
		-enable-kvm -m 4G -smp 4 -cpu host \
		-drive file=$(RAW_DIR)/.run-tmp.img,format=raw \
		-boot c \
		-nic user,hostfwd=tcp::2222-:22 \
		-nographic -serial mon:stdio
	@rm -f $(RAW_DIR)/.run-tmp.img

# ------------------------------------------------------------------------------
# Push Targets (S3 Upload)
# ------------------------------------------------------------------------------
push_iso:
	@if [ ! -f "$(ISO_DIR)/immutablue-$(TAG).iso" ]; then \
		echo "Error: No ISO found. Run 'make iso' first."; \
		exit 1; \
	fi
	@echo "Pushing ISO..."
	@cd $(ISO_DIR) && sha256sum immutablue-$(TAG).iso > immutablue-$(TAG).iso-CHECKSUM
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(ISO_DIR)/immutablue-$(TAG).iso s3://$(S3_BUCKET)/immutablue-$(TAG).iso
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(ISO_DIR)/immutablue-$(TAG).iso-CHECKSUM s3://$(S3_BUCKET)/immutablue-$(TAG).iso-CHECKSUM

push_raw:
	@if [ ! -f "$(RAW_DIR)/immutablue-$(TAG).img.zst" ]; then \
		echo "Error: No raw image found. Run 'make raw' first."; \
		exit 1; \
	fi
	@echo "Pushing raw image..."
	@cd $(RAW_DIR) && sha256sum immutablue-$(TAG).img.zst > immutablue-$(TAG).img.zst-CHECKSUM
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(RAW_DIR)/immutablue-$(TAG).img.zst s3://$(S3_BUCKET)/immutablue-$(TAG).img.zst
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(RAW_DIR)/immutablue-$(TAG).img.zst-CHECKSUM s3://$(S3_BUCKET)/immutablue-$(TAG).img.zst-CHECKSUM

push_ami:
	@if [ ! -f "$(AMI_DIR)/immutablue-$(TAG).ami.raw" ]; then \
		echo "Error: No AMI found. Run 'make ami' first."; \
		exit 1; \
	fi
	@echo "Pushing AMI..."
	@cd $(AMI_DIR) && sha256sum immutablue-$(TAG).ami.raw > immutablue-$(TAG).ami.raw-CHECKSUM
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(AMI_DIR)/immutablue-$(TAG).ami.raw s3://$(S3_BUCKET)/immutablue-$(TAG).ami.raw
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(AMI_DIR)/immutablue-$(TAG).ami.raw-CHECKSUM s3://$(S3_BUCKET)/immutablue-$(TAG).ami.raw-CHECKSUM

push_gce:
	@if [ ! -f "$(GCE_DIR)/immutablue-$(TAG).gce.tar.gz" ]; then \
		echo "Error: No GCE image found. Run 'make gce' first."; \
		exit 1; \
	fi
	@echo "Pushing GCE image..."
	@cd $(GCE_DIR) && sha256sum immutablue-$(TAG).gce.tar.gz > immutablue-$(TAG).gce.tar.gz-CHECKSUM
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(GCE_DIR)/immutablue-$(TAG).gce.tar.gz s3://$(S3_BUCKET)/immutablue-$(TAG).gce.tar.gz
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(GCE_DIR)/immutablue-$(TAG).gce.tar.gz-CHECKSUM s3://$(S3_BUCKET)/immutablue-$(TAG).gce.tar.gz-CHECKSUM

push_vhd:
	@if [ ! -f "$(VHD_DIR)/immutablue-$(TAG).vhd" ]; then \
		echo "Error: No VHD image found. Run 'make vhd' first."; \
		exit 1; \
	fi
	@echo "Pushing VHD image..."
	@cd $(VHD_DIR) && sha256sum immutablue-$(TAG).vhd > immutablue-$(TAG).vhd-CHECKSUM
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(VHD_DIR)/immutablue-$(TAG).vhd s3://$(S3_BUCKET)/immutablue-$(TAG).vhd
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(VHD_DIR)/immutablue-$(TAG).vhd-CHECKSUM s3://$(S3_BUCKET)/immutablue-$(TAG).vhd-CHECKSUM

push_vmdk:
	@if [ ! -f "$(VMDK_DIR)/immutablue-$(TAG).vmdk" ]; then \
		echo "Error: No VMDK image found. Run 'make vmdk' first."; \
		exit 1; \
	fi
	@echo "Pushing VMDK image..."
	@cd $(VMDK_DIR) && sha256sum immutablue-$(TAG).vmdk > immutablue-$(TAG).vmdk-CHECKSUM
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(VMDK_DIR)/immutablue-$(TAG).vmdk s3://$(S3_BUCKET)/immutablue-$(TAG).vmdk
	s3cmd $(S3_COMMON_OPTS) --access_key=$(S3_ACCESS_KEY) --secret_key=$(S3_SECRET_KEY) \
		put $(VMDK_DIR)/immutablue-$(TAG).vmdk-CHECKSUM s3://$(S3_BUCKET)/immutablue-$(TAG).vmdk-CHECKSUM
