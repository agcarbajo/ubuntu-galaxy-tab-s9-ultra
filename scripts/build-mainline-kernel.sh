#!/bin/bash
# Build the mainline kernel, device tree, ath12k modules and the camera V4L2
# bridge module for the SM-X910 from pinned sources.
#
# Derived from scripts/build-mainline-kernel.sh of the postmarketOS gts9uwifi
# port (MIT). Only the source layout and output paths changed: the pinned
# upstream checkout stays pristine and every device source is applied here.
#
# Nothing is flashed and no device is touched.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
base=${UBUNTU_WORKDIR:-/root/ubuntu-gts9u}
kernel_src=${KERNEL_SRC:-$base/linux-mainline}
kernel_tree=${KERNEL_WORKTREE:-$base/build/linux-src-gts9uwifi}
build_dir=${KERNEL_BUILD_DIR:-$base/build/linux-gts9uwifi}
out_dir=${KERNEL_OUT_DIR:-$base/out/kernel-gts9uwifi}
v4l2loopback_commit=9ef83fb9bc88e8f841786753c362ac52c580defc
fingerprint_baseline=5046f92f507d80b13d2e25c53a5d743861ba5a97
# The complete EL721/QTEE path is physically validated for v1.2.0. Keep the
# old variable as an explicit development opt-out, while release builds enable
# the working fingerprint stack without relying on an undocumented shell flag.
enable_fingerprint=${ENABLE_FINGERPRINT_EXPERIMENTAL:-1}
fingerprint_panel=${FINGERPRINT_PANEL_FOD:-$enable_fingerprint}
fingerprint_touch=${FINGERPRINT_TOUCH_FOD:-$enable_fingerprint}
fingerprint_sensor=${FINGERPRINT_EL721:-$enable_fingerprint}
qtee_admin_null_credentials=${QCOMTEE_ADMIN_NULL_CREDENTIALS:-0}
enable_gunyah_cma=${ENABLE_GUNYAH_CMA:-0}

validate_bool() {
	case "$2" in
		0|1) ;;
		*) echo "$1 must be 0 or 1" >&2; exit 1 ;;
	esac
}

validate_bool ENABLE_FINGERPRINT_EXPERIMENTAL "$enable_fingerprint"
validate_bool FINGERPRINT_PANEL_FOD "$fingerprint_panel"
validate_bool FINGERPRINT_TOUCH_FOD "$fingerprint_touch"
validate_bool FINGERPRINT_EL721 "$fingerprint_sensor"
validate_bool QCOMTEE_ADMIN_NULL_CREDENTIALS "$qtee_admin_null_credentials"
validate_bool ENABLE_GUNYAH_CMA "$enable_gunyah_cma"

# Linux 7.2 requires Clang >= 17.  Prefer the versioned LLVM toolchain when it
# is installed (the imported baseline was generated with LLVM 22), while still
# allowing CI/builders that already expose a suitable unversioned clang.
if [ -x /usr/lib/llvm-22/bin/clang ]; then
	export PATH=/usr/lib/llvm-22/bin:$PATH
fi

# The build directory is reused between runs, which is what makes an ordinary
# rebuild quick.  It also makes the resulting image depend on what was in the
# tree beforehand: on 2026-08-04, building v0.11 from sources identical to the
# ones behind the running kernel produced a different boot.img, and this was
# why.  A release that cannot be reproduced from its own tree is not a release.
#
# KERNEL_CLEAN=1 discards both the object directory and the disposable source
# worktree.  Removing only the objects is not enough: apply_unless() makes the
# source tree accumulate every patch ever tested, so an A/B build can otherwise
# claim to omit a patch while still compiling the copy left by an earlier run.
# Slow, so it is opt-in, but it is what a release build and any source-level
# comparison require.
if [ "${KERNEL_CLEAN:-0}" = 1 ] && [ -d "$build_dir" ]; then
	echo "KERNEL_CLEAN=1: discarding $build_dir for a from-scratch build"
	rm -rf -- "$build_dir"
fi
if [ "${KERNEL_CLEAN:-0}" = 1 ] && [ -e "$kernel_tree/.git" ]; then
	echo "KERNEL_CLEAN=1: recreating disposable source worktree from pinned HEAD"
	git -C "$kernel_src" worktree remove --force "$kernel_tree"
	git -C "$kernel_src" worktree prune
fi

dts=$repo/kernel/dts
drv=$repo/kernel/drivers
pat=$repo/kernel/patches
cfg=$repo/kernel/config

test -d "$kernel_src/.git" || {
	echo "missing pinned kernel checkout: $kernel_src" >&2
	echo 'run scripts/fetch-mainline.sh first' >&2
	exit 1
}
test -f "$dts/sm8550-samsung-gts9uwifi.dts"
test -f "$cfg/config-mainline.aarch64"
test -f "$cfg/config-gts9uwifi.fragment"
test -f "$pat/gunyah-host-vm-manager.patch"
test -f "$pat/gunyah-qtvm-auth.patch"
test -f "$pat/gunyah-qcom-runtime-overlay.patch"
test -f "$repo/packaging/v4l2loopback/patches/0001-backward-compatible-client-usage-event.patch"
test -f "$repo/packaging/v4l2loopback/patches/0002-fix-buffer-queue-management.patch"
test -f "$repo/packaging/v4l2loopback/patches/0003-preserve-output-queue-for-capture.patch"
test -f "$repo/kernel/include/linux/samsung_wacom.h"
test -f "$drv/egis_el721.c"
test -f "$drv/qcom_spss.c"
test -f "$drv/qcom_glink_spss.c"
test -f "$drv/spcom.c"
test -f "$drv/spss_utils.c"
test -f "$repo/kernel/include/linux/remoteproc/qcom_spss.h"
test -f "$repo/kernel/include/uapi/linux/spcom.h"
test -f "$repo/kernel/include/uapi/linux/spss_utils.h"

mkdir -p "$(dirname "$kernel_tree")" "$build_dir" "$out_dir"

if [ ! -e "$kernel_tree/.git" ]; then
	git -C "$kernel_src" worktree add --detach "$kernel_tree" HEAD
fi

# ---------------------------------------------------------------------------
# Board device tree
# ---------------------------------------------------------------------------

board_dts=$kernel_tree/arch/arm64/boot/dts/qcom/sm8550-samsung-gts9uwifi.dts
# Keep the exact last physically booted board description for every build.
# Adding the EL721 GPIO description to vendor_boot makes Samsung ABL reset before
# Linux can persist a log.  The restricted EL721 compatibility device is
# therefore created by its driver after boot and does not mutate the DTB.
# Measured on the tablet: ABL bootloops on any DTB whose structure moves,
# whatever the addition is.  Two inert nodes did it, and so did adding them
# with their phandle pinned so nothing else renumbered.  Repacking
# vendor_boot with the untouched tree reproduces the working image to the
# byte -- one cosmetic byte of avbtool version aside -- so the packing is
# faithful and the tree itself is what ABL rejects.  The baseline stays
# pinned until there is a route that does not go through the DTB.
git -C "$repo" show \
	"$fingerprint_baseline:kernel/dts/sm8550-samsung-gts9uwifi.dts" \
	> "$board_dts"

# The board DTS alone is insufficient to pin vendor_boot's DTB: the 7.2.8
# SM8550 include changes two PCIe iommu-map properties. Retain the exact
# booted DTB layout until ABL and PCIe can be tested on the device.
python3 "$repo/scripts/pin-sm8550-pcie-iommu-map.py" \
	"$kernel_tree/arch/arm64/boot/dts/qcom/sm8550.dtsi"

if ! grep -q 'sm8550-samsung-gts9uwifi.dtb' \
	"$kernel_tree/arch/arm64/boot/dts/qcom/Makefile"; then
	patch -d "$kernel_tree" -p1 < "$pat/add-gts9uwifi-dtb.patch"
fi
# ABL's ufdt fork requires /__symbols__ in any DTB destined for vendor_boot.
if ! grep -q '^DTC_FLAGS_sm8550-samsung-gts9uwifi := -@$' \
	"$kernel_tree/arch/arm64/boot/dts/qcom/Makefile"; then
	sed -i '/sm8550-samsung-gts9uwifi\.dtb/a DTC_FLAGS_sm8550-samsung-gts9uwifi := -@' \
		"$kernel_tree/arch/arm64/boot/dts/qcom/Makefile"
fi

# ---------------------------------------------------------------------------
# Hardware patches, each guarded so re-running is idempotent
# ---------------------------------------------------------------------------

# Keep the ABL-facing DTB pinned; Linux adds Galaxy CPU/GPU OPPs before probe.
bash "$repo/scripts/stage-performance-overlay.sh" "$kernel_tree"
bash "$repo/scripts/stage-displayport-audio-overlay.sh" "$kernel_tree"

apply_unless() {
	# apply_unless <marker> <file> <patch>
	local marker=$1 file=$2 patch=$3
	if ! grep -q "$marker" "$kernel_tree/$file"; then
		patch -d "$kernel_tree" -p1 < "$pat/$patch"
	fi
}

apply_unless 'Use a boost-independent frequency reference' \
	drivers/base/arch_topology.c arm-topology-use-boost-frequency-reference.patch

apply_unless 'Recompute the software boost limit' \
	drivers/cpufreq/cpufreq.c cpufreq-recompute-software-boost-limit.patch

# Linux 7.2-rc3 only contains the Gunyah watchdog. Import the host-side
# Resource Manager and VM-manager stack before enabling it below. The source
# snapshot and the small 7.2 API adaptations are recorded in PROVENANCE.md.
if [ ! -f "$kernel_tree/drivers/virt/gunyah/rsc_mgr.c" ]; then
	patch -d "$kernel_tree" -p1 < "$pat/gunyah-host-vm-manager.patch"
fi
if ! grep -q 'GH_VM_ANDROID_SET_AUTH_TYPE' \
	"$kernel_tree/include/uapi/linux/gunyah.h"; then
	git -C "$kernel_tree" apply --recount "$pat/gunyah-qtvm-auth.patch"
fi
if [ ! -f "$kernel_tree/drivers/virt/gunyah/qcom_bootinfo.c" ]; then
	patch -d "$kernel_tree" -p1 < "$pat/gunyah-qcom-runtime-overlay.patch"
fi
apply_unless 'This legacy firmware call is verified only on the SM-X910' \
	drivers/virt/gunyah/qcom_bootinfo.c gunyah-qcom-runtime-overlay-platform-guard.patch
apply_unless 'Never issue a private SMC without a probed SCM provider' \
	drivers/virt/gunyah/gunyah_qcom.c gunyah-qcom-platform-scm-guard.patch
if [ "$enable_gunyah_cma" = 1 ]; then
	if [ ! -f "$kernel_tree/drivers/virt/gunyah/vm_mgr_cma_mem.c" ]; then
		git -C "$kernel_tree" apply --recount "$pat/gunyah-qtvm-cma.patch"
	fi
elif [ -f "$kernel_tree/drivers/virt/gunyah/vm_mgr_cma_mem.c" ]; then
	echo 'CMA experiment remains in this source tree; use a fresh KERNEL_WORKTREE/KERNEL_BUILD_DIR for a default build.' >&2
	exit 1
fi

if [ ! -f "$kernel_tree/drivers/soc/qcom/samsung-gts9uwifi-sec-log.c" ]; then
	patch -d "$kernel_tree" -p1 < "$pat/add-samsung-sec-log-console.patch"
fi
apply_unless 'previous_index, index' \
	drivers/soc/qcom/samsung-gts9uwifi-sec-log.c \
	keep-sec-log-previous-index-current.patch

# ignore-console-null.patch is deliberately NOT applied by default.  The
# postmarketOS v1.71 kernel that was physically validated came from the direct
# build, which never applied it; only the Alpine package did.  It is a
# diagnostic aid that lets tty0/ttyMSM0 survive the `console=null` that ABL can
# append, and it cannot show anything while the DDIC still reads 00 00 00.
# Keep the first Ubuntu kernel byte-comparable to the validated one; set
# APPLY_IGNORE_CONSOLE_NULL=1 only for an explicit diagnostic build.
if [ "${APPLY_IGNORE_CONSOLE_NULL:-0}" = 1 ]; then
	apply_unless 'ignore_console_null' \
		kernel/printk/printk.c ignore-console-null.patch
fi

apply_unless 'Match Samsung SM8550 sequencing' \
	drivers/phy/phy-snps-eusb2.c match-samsung-sm8550-eusb2-phy-init.patch
apply_unless 'static void qmp_ufs_tx_pull_down_ctrl' \
	drivers/phy/qualcomm/phy-qcom-qmp-ufs.c \
	qmp-ufs-reset-serdes-before-power-down-gts9u.patch
bash "$repo/scripts/stage-ufs-resume-experiment.sh" "$kernel_tree"
bash "$repo/scripts/stage-gpu-recovery-experiment.sh" "$kernel_tree"
apply_unless 'Late-created SM-X910 DSP endpoints' \
	drivers/mailbox/qcom-ipcc.c ipcc-reserve-gts9u-runtime-channels.patch
apply_unless 'Mask IPCC DSP traffic during SM-X910 system suspend' \
	drivers/mailbox/qcom-ipcc.c ipcc-mask-summary-during-suspend-gts9u.patch
apply_unless 'Users may open the misc device as soon as it is registered' \
	drivers/misc/fastrpc.c fastrpc-publish-after-session-init.patch
apply_unless 'qcom,early-tx-intent' \
	drivers/rpmsg/qcom_glink_native.c qcom-glink-early-tx-intent.patch
apply_unless 'qcom,early-glink' \
	drivers/remoteproc/qcom_common.c qcom-early-glink-prepare.patch
apply_unless 'qcom,no-auto-boot' \
	drivers/remoteproc/qcom_q6v5_pas.c qcom-pas-opt-out-auto-boot.patch
apply_unless 'qcom,handover-delay-ms' \
	drivers/remoteproc/qcom_q6v5_pas.c qcom-pas-handover-grace.patch
apply_unless 'PTN3222_MAX_INIT_CELLS' \
	drivers/phy/phy-nxp-ptn3222.c configure-nxp-ptn3222-from-dt.patch
apply_unless 'pwrseq_qcom_wcn_program_wlan_pdc' \
	drivers/power/sequencing/pwrseq-qcom-wcn.c \
	wcn7850-pwrseq-cold-reset-aop.patch
apply_unless 'default y if ARCH_QCOM' \
	drivers/pci/pwrctrl/Kconfig build-wcn-pcie-providers-in.patch
apply_unless 'clk_set_rate(qmp->pipe_clks\[0\].clk, ULONG_MAX)' \
	drivers/phy/qualcomm/phy-qcom-qmp-pcie.c unpark-pcie0-pipe-mux.patch
apply_unless 'Match the SM-X910 Samsung kernel at standard mode' \
	drivers/i2c/busses/i2c-qcom-geni.c \
	match-samsung-geni-i2c-100khz-timing.patch
apply_unless "Samsung's SM8550 driver cancels first" \
	drivers/i2c/busses/i2c-qcom-geni.c \
	qcom-geni-cancel-before-abort.patch
apply_unless 'sc8280xp_snd_startup' \
	sound/soc/qcom/sc8280xp.c set-mi2s-codec-dai-format.patch
apply_unless 'ret != -ENODEV && ret != -EPROBE_DEFER' \
	drivers/gpu/drm/msm/dp/dp_display.c \
	msm-dp-allow-unresolved-usbc-bridge.patch
apply_unless 'bridge->of_node = msm_dp_display->pdev->dev.of_node' \
	drivers/gpu/drm/msm/dp/dp_drm.c msm-dp-associate-bridge-of-node.patch
apply_unless 'defer_hpd_until_resume' \
	drivers/gpu/drm/msm/dp/dp_drm.h msm-dp-defer-oob-hpd-until-resume.patch
if ! grep -q 'drm_bridge_connector_should_send_hotplug' \
	"$kernel_tree/drivers/gpu/drm/display/drm_bridge_connector.c"; then
	git -C "$kernel_tree" apply \
		"$pat/drm-bridge-oob-ignore-unchanged-status.patch"
fi
apply_unless 'dpu_crtc_needs_dspp' \
	drivers/gpu/drm/msm/disp/dpu1/dpu_crtc.c \
	msm-dpu-reassign-resources-with-encoder.patch
apply_unless 'dpu_frame_activity_hook' \
	drivers/gpu/drm/msm/disp/dpu1/dpu_encoder.c \
	msm-dpu-frame-activity-hook.patch
apply_unless 'dpu_frame_vrr_hook' \
	drivers/gpu/drm/msm/disp/dpu1/dpu_encoder.c \
	msm-dpu-vrr-hint.patch
apply_unless 'adopt_retained_source_ufp' \
	include/linux/usb/tcpm.h tcpm-adopt-retained-source-ufp-role.patch
apply_unless 'consume_retained_sink_dfp' \
	include/linux/usb/tcpm.h tcpm-use-retained-sink-data-role.patch
apply_unless 'disable_irq_nosync(irq)' \
	drivers/remoteproc/qcom_q6v5.c \
	qcom-q6v5-mask-completed-handover-irq.patch
apply_unless 'soc_marketing_names' \
	arch/arm64/kernel/cpuinfo.c \
	arm64-report-soc-marketing-name.patch
if ! grep -q 'QCOMTEE_SHM_POOL_MAX_SIZE' \
	"$kernel_tree/drivers/tee/qcomtee/shm.c"; then
	git -C "$kernel_tree" apply --recount \
		"$pat/qcomtee-use-tzmem-pool.patch"
fi
# The BAUTH application registers the two non-secure buffers with QTEE itself,
# and that only succeeds when the range is a whole SHM bridge, so large memory
# objects get their own contiguous DMA32 allocation and their own bridge.
if ! grep -q 'qcomtee_bridged_alloc' \
	"$kernel_tree/drivers/tee/qcomtee/shm.c"; then
	git -C "$kernel_tree" apply --recount \
		"$pat/qcomtee-bridge-large-objects.patch"
fi
# Samsung keymaster bootstraps the SPU through a carveout shared exclusively
# by TrustZone and CP_SPSS_SP_SHARED.  Publish that existing reserved-memory
# range as a protected TEE DMA heap so both QTEE and SPCOM retain the same
# physical allocation.
apply_unless 'TEE_DMA_HEAP_SPSS_SHARED' \
	include/linux/tee_core.h qcomtee-add-spss-shared-heap.patch
if [ "$qtee_admin_null_credentials" = 1 ]; then
	# Diagnostic only.  This reproduces Samsung's in-kernel QSEECom client
	# environment for a CAP_SYS_ADMIN process; it is not part of release builds.
	apply_unless 'capable(CAP_SYS_ADMIN)' \
		drivers/tee/qcomtee/call.c qcomtee-allow-admin-null-credentials.patch
fi
# TA discovery and loading live in the userspace QTEE bridge.  Keep the kernel
# transport generic: the old module parameters were diagnostic-only and
# hard-coded the `fingerpr` engine instead of Samsung's EL721 `dualfp` TA.

# Upstream HI847 currently only binds through ACPI and assumes platform power
# resources.  The X910 exposes it through CCI/DT and needs explicit VDDIO,
# module-enable, reset and MCLK sequencing.
if ! grep -q 'Samsung.s module must remain powered' \
	"$kernel_tree/drivers/media/i2c/hi847.c"; then
	git -C "$kernel_tree" apply --recount "$pat/hi847-add-devicetree-power.patch"
fi
apply_unless 'Export the DT rotation and front/back location to libcamera' \
	drivers/media/i2c/hi847.c hi847-libcamera-compliance.patch

# The Goodix patch has two variants: a full one for a pristine tree and an
# upgrade for a tree that already carries the partial Samsung decoder.
goodix=drivers/input/touchscreen/goodix_berlin_core.c
if ! grep -q 'forcing 16-byte Samsung events for firmware PID 6936' \
	"$kernel_tree/$goodix"; then
	if grep -q 'GOODIX_BERLIN_SAMSUNG_EVENT_ID_MASK' "$kernel_tree/$goodix"; then
		patch -d "$kernel_tree" -p1 \
			< "$pat/upgrade-partial-goodix-samsung-events.patch"
	else
		patch -d "$kernel_tree" -p1 \
			< "$pat/support-samsung-goodix-16-byte-events.patch"
	fi
fi
install -m 0644 "$repo/kernel/include/linux/samsung_wacom.h" \
	"$kernel_tree/include/linux/samsung_wacom.h"
apply_unless 'samsung_wacom_should_suppress_touch' \
	drivers/input/touchscreen/goodix_berlin_core.c \
	suppress-goodix-touch-while-spen-hovering.patch
if [ "$fingerprint_touch" = 1 ]; then
	apply_unless 'GOODIX_BERLIN_SPONGE_FOD_RECT' \
		drivers/input/touchscreen/goodix_berlin_core.c \
		support-goodix-samsung-fod.patch
	# Existing incremental trees already contain the older FOD patch.  Clean
	# trees get this behavior from that patch directly; this small upgrade keeps
	# incremental test builds byte-for-byte equivalent at the source level.
	apply_unless 'starts while the finger is down instead of at the later RELEASE' \
		drivers/input/touchscreen/goodix_berlin_core.c \
		synthesize-goodix-fod-press.patch
	apply_unless 'failed to disable FOD mode at suspend' \
		drivers/input/touchscreen/goodix_berlin_core.c \
		cleanup-goodix-fod-on-suspend.patch
	apply_unless 'Keep suppressed contacts until their coordinate RELEASE' \
		drivers/input/touchscreen/goodix_berlin_core.c \
		retain-goodix-fod-contact-until-release.patch
fi

# Xorg only creates a PRIME GPU screen when MODE_GETRESOURCES succeeds.  Keep
# the split GPU/DPU topology, but expose an empty KMS resource list on Adreno.
# GNOME/Wayland does not need the Xorg side, but the empty resource list is
# also what lets the render-only Adreno node coexist with the DPU.
msm_drv=drivers/gpu/drm/msm/msm_drv.c
if sed -n '/static const struct drm_driver msm_gpu_driver/,/^};/p' \
	"$kernel_tree/$msm_drv" | grep -q 'DRIVER_FEATURES_GPU,$'; then
	patch -d "$kernel_tree" -p1 < "$pat/expose-separate-gpu-kms-resources.patch"
elif ! grep -q 'msm_gpu_mode_config_funcs' "$kernel_tree/$msm_drv"; then
	echo 'separate GPU framebuffer hook missing; refusing to build' >&2
	exit 1
fi

# ---------------------------------------------------------------------------
# Out-of-tree drivers, shipped into the pristine tree with their Kconfig and
# Makefile entries, exactly as the reference port does.
# ---------------------------------------------------------------------------

camera_dir=$kernel_tree/drivers/media/i2c
install -m 0644 "$drv/hi1337_gts9u.c" "$camera_dir/hi1337_gts9u.c"
install -m 0644 "$drv/hi1337_gts9u_tables.h" \
	"$camera_dir/hi1337_gts9u_tables.h"
install -m 0644 "$drv/dw9808_vcm.c" "$camera_dir/dw9808_vcm.c"
if ! grep -q 'VIDEO_HI1337_GTS9U' "$camera_dir/Kconfig"; then
	sed -i '/^config VIDEO_HI847/i \
config VIDEO_HI1337_GTS9U\
\ttristate "Hynix HI1337 sensors on Samsung Galaxy Tab S9 Ultra"\
\tdepends on I2C && VIDEO_DEV\
\tselect V4L2_FWNODE\
\thelp\
\t  Four-lane RAW10 HI1337 camera modules used by the SM-X910.\
' "$camera_dir/Kconfig"
fi
grep -q 'hi1337_gts9u.o' "$camera_dir/Makefile" || \
	printf 'obj-$(CONFIG_VIDEO_HI1337_GTS9U) += hi1337_gts9u.o\n' \
		>> "$camera_dir/Makefile"
if ! grep -q 'VIDEO_DW9808_VCM' "$camera_dir/Kconfig"; then
	sed -i '/^config VIDEO_DW9807_VCM/i \
config VIDEO_DW9808_VCM\
\ttristate "Dongwoon DW9808 voice coil lens"\
\tdepends on I2C && VIDEO_DEV\
\tselect MEDIA_CONTROLLER\
\tselect VIDEO_V4L2_SUBDEV_API\
\thelp\
\t  Focus actuator used by the rear HI1337 camera on the SM-X910.\
' "$camera_dir/Kconfig"
fi
grep -q 'dw9808_vcm.o' "$camera_dir/Makefile" || \
	printf 'obj-$(CONFIG_VIDEO_DW9808_VCM) += dw9808_vcm.o\n' \
		>> "$camera_dir/Makefile"

panel_dir=$kernel_tree/drivers/gpu/drm/panel
if [ "$fingerprint_panel" = 1 ]; then
	install -m 0644 "$drv/panel-samsung-ana38407.c" \
		"$panel_dir/panel-samsung-ana38407.c"
	install -m 0644 "$drv/panel-samsung-ana38407-glut.h" \
		"$panel_dir/panel-samsung-ana38407-glut.h"
else
	git -C "$repo" show \
		"$fingerprint_baseline:kernel/drivers/panel-samsung-ana38407.c" \
		> "$panel_dir/panel-samsung-ana38407.c"
fi
if ! grep -q 'DRM_PANEL_SAMSUNG_ANA38407' "$panel_dir/Kconfig"; then
	sed -i '/^endmenu$/i \
config DRM_PANEL_SAMSUNG_ANA38407\
\ttristate "Samsung ANA38407 AMSA46AS02 (gts9u) DSI command-mode panel"\
\tdepends on OF\
\tdepends on DRM_MIPI_DSI\
\tdepends on BACKLIGHT_CLASS_DEVICE\
\thelp\
\t  DSC command-mode DSI panel on the Galaxy Tab S9 Ultra Wi-Fi (SM-X910).\
' "$panel_dir/Kconfig"
fi
grep -q 'panel-samsung-ana38407.o' "$panel_dir/Makefile" || \
	printf 'obj-$(CONFIG_DRM_PANEL_SAMSUNG_ANA38407) += panel-samsung-ana38407.o\n' \
		>> "$panel_dir/Makefile"

supply_dir=$kernel_tree/drivers/power/supply
install -m 0644 "$drv/sm5714_battery.c" "$supply_dir/sm5714_battery.c"
if ! grep -q 'BATTERY_SM5714' "$supply_dir/Kconfig"; then
	sed -i '/^endif # POWER_SUPPLY$/i \
config BATTERY_SM5714\
\ttristate "Silicon Mitus SM5714 charger and fuel gauge"\
\tdepends on I2C\
\tdepends on IIO\
\thelp\
\t  Battery state of charge and charging status on boards that drive the\
\t  SM5714 combo PMIC from the AP, such as the Galaxy Tab S9 Ultra Wi-Fi.\
' "$supply_dir/Kconfig"
fi
grep -q 'sm5714_battery.o' "$supply_dir/Makefile" || \
	printf 'obj-$(CONFIG_BATTERY_SM5714)\t+= sm5714_battery.o\n' \
		>> "$supply_dir/Makefile"

install -m 0644 "$drv/sm5440_direct.c" "$supply_dir/sm5440_direct.c"
if ! grep -q 'CHARGER_SM5440_DIRECT' "$supply_dir/Kconfig"; then
	sed -i '/^endif # POWER_SUPPLY$/i \
config CHARGER_SM5440_DIRECT\
\ttristate "Silicon Mitus SM5440 direct charger for Samsung SM-X910"\
\tdepends on I2C\
\tdepends on BATTERY_SM5714\
\thelp\
\t  Conservative PPS-controlled 2:1 direct charging on the Galaxy Tab S9\
\t  Ultra Wi-Fi, with automatic fallback to the SM5714 switching charger.\
' "$supply_dir/Kconfig"
fi
grep -q 'sm5440_direct.o' "$supply_dir/Makefile" || \
	printf 'obj-$(CONFIG_CHARGER_SM5440_DIRECT)\t+= sm5440_direct.o\n' \
		>> "$supply_dir/Makefile"

tcpm_dir=$kernel_tree/drivers/usb/typec/tcpm
install -m 0644 "$drv/sm5714_usbpd.c" "$tcpm_dir/sm5714_usbpd.c"
if ! grep -q 'TYPEC_SM5714' "$tcpm_dir/Kconfig"; then
	sed -i '/^endif # TYPEC_TCPM$/i \
config TYPEC_SM5714\
\ttristate "Silicon Mitus SM5714 USB Type-C and PD controller"\
\tdepends on I2C\
\tdepends on TYPEC_TCPM\
\tdepends on BATTERY_SM5714\
\thelp\
\t  USB Type-C CC and USB-PD message transport for the SM5714 PDIC.\
' "$tcpm_dir/Kconfig"
fi
grep -q 'sm5714_usbpd.o' "$tcpm_dir/Makefile" || \
	printf 'obj-$(CONFIG_TYPEC_SM5714)\t+= sm5714_usbpd.o\n' \
		>> "$tcpm_dir/Makefile"

mux_dir=$kernel_tree/drivers/usb/typec/mux
install -m 0644 "$drv/ps5169.c" "$mux_dir/ps5169.c"
if ! grep -q 'TYPEC_MUX_PS5169' "$mux_dir/Kconfig"; then
	cat >> "$mux_dir/Kconfig" <<'EOF'

config TYPEC_MUX_PS5169
	tristate "Parade PS5169 Type-C redriver"
	depends on I2C
	depends on TYPEC
	depends on USB_ROLE_SWITCH
	help
	  USB 3.x and DisplayPort lane redriver used by the SM-X910.
EOF
fi
grep -q 'ps5169.o' "$mux_dir/Makefile" || \
	printf 'obj-$(CONFIG_TYPEC_MUX_PS5169)\t+= ps5169.o\n' >> "$mux_dir/Makefile"

keyboard_dir=$kernel_tree/drivers/input/keyboard
install -m 0644 "$drv/samsung_stm32_pogo.c" \
	"$keyboard_dir/samsung_stm32_pogo.c"
if ! grep -q 'KEYBOARD_SAMSUNG_STM32_POGO' "$keyboard_dir/Kconfig"; then
	cat >> "$keyboard_dir/Kconfig" <<'EOF'

config KEYBOARD_SAMSUNG_STM32_POGO
	tristate "Samsung SM-X910 STM32 pogo keyboard"
	depends on I2C
	depends on GPIOLIB
	depends on REGULATOR
	help
	  Mainline-oriented driver for the STM32 controller in Samsung's
	  EF-DX920 Book Cover Keyboard Slim for the Galaxy Tab S9 Ultra.
EOF
fi
grep -q 'samsung_stm32_pogo.o' "$keyboard_dir/Makefile" || \
	printf 'obj-$(CONFIG_KEYBOARD_SAMSUNG_STM32_POGO) += samsung_stm32_pogo.o\n' \
		>> "$keyboard_dir/Makefile"

touch_dir=$kernel_tree/drivers/input/touchscreen
install -m 0644 "$drv/samsung_wacom_w90xx.c" \
	"$touch_dir/samsung_wacom_w90xx.c"
if ! grep -q 'TOUCHSCREEN_SAMSUNG_WACOM_W90XX' "$touch_dir/Kconfig"; then
	cat >> "$touch_dir/Kconfig" <<'EOF'

config TOUCHSCREEN_SAMSUNG_WACOM_W90XX
	tristate "Samsung SM-X910 Wacom W90xx EMR digitiser"
	depends on I2C
	help
	  Driver for the Wacom EMR digitiser behind the S Pen on Samsung's
	  Galaxy Tab S9 Ultra.  Mainline's wacom_i2c cannot drive it: this
	  controller answers big-endian from different offsets, and
	  wacom_w9000 only covers the W9002 and W9007A.
EOF
fi
grep -q 'samsung_wacom_w90xx.o' "$touch_dir/Makefile" || \
	printf 'obj-$(CONFIG_TOUCHSCREEN_SAMSUNG_WACOM_W90XX) += samsung_wacom_w90xx.o\n' \
		>> "$touch_dir/Makefile"

# The EL721 is permanently assigned to TrustZone on the shipping X910.  This
# driver therefore mirrors only Samsung's power/reset ABI and intentionally
# contains no SPI transfer or image-capture path.  Matching will be provided by
# a QTEE-backed libfprint driver once its userspace protocol is bridged.
fingerprint_dir=$kernel_tree/drivers/misc
install -m 0644 "$drv/egis_el721.c" "$fingerprint_dir/egis_el721.c"
if ! grep -q 'FINGERPRINT_EGIS_EL721' "$fingerprint_dir/Kconfig"; then
	cat >> "$fingerprint_dir/Kconfig" <<'EOF'

config FINGERPRINT_EGIS_EL721
	tristate "EgisTec EL721 secure fingerprint power interface"
	depends on OF && GPIOLIB && REGULATOR
	help
	  Power/reset and restricted compatibility interface for the secure
	  EgisTec EL721 optical fingerprint sensor in the Galaxy Tab S9 Ultra.
	  Image capture and matching remain in Qualcomm TrustZone and are never
	  exposed by this driver.
EOF
fi
grep -q 'egis_el721.o' "$fingerprint_dir/Makefile" || \
	printf 'obj-$(CONFIG_FINGERPRINT_EGIS_EL721) += egis_el721.o\n' \
		>> "$fingerprint_dir/Makefile"

# The encrypted fingerprint templates are tied to a credential kept by the
# Samsung K250A secure element.  The shipping DT describes its I2C controller
# as disabled because Samsung ABL rejects enlarged replacement DTBs.  This
# port therefore instantiates the already-present controller at module load
# time and reverts that live-DT change when the module is removed.
snvm_source=$repo/kernel/drivers/snvm
snvm_dir=$fingerprint_dir/snvm
case "$snvm_dir" in
	"$kernel_tree"/drivers/misc/snvm) rm -rf -- "$snvm_dir" ;;
	*) echo "unsafe SNVM driver path: $snvm_dir" >&2; exit 1 ;;
esac
cp -a "$snvm_source" "$snvm_dir"
if ! grep -q 'drivers/misc/snvm/Kconfig' "$fingerprint_dir/Kconfig"; then
	printf '\nsource "drivers/misc/snvm/Kconfig"\n' >> "$fingerprint_dir/Kconfig"
fi
grep -q 'CONFIG_STAR_K250A_LEGO).*snvm/' "$fingerprint_dir/Makefile" || \
	printf 'obj-$(CONFIG_STAR_K250A_LEGO) += snvm/\n' \
		>> "$fingerprint_dir/Makefile"

# HwVault wraps Ubuntu's fingerprint root through Qualcomm's Secure Processing
# Unit.  Mainline has the common remoteproc and GLINK machinery but not the
# SM8550 SPSS transport.  These two GPL Qualcomm drivers are kept as modules:
# the remoteproc half publishes the stock resources dynamically after boot, so
# Samsung ABL still receives the byte-for-byte validated DTB.
spss_header=$kernel_tree/include/linux/remoteproc/qcom_spss.h
spss_rproc_dir=$kernel_tree/drivers/remoteproc
spss_glink_dir=$kernel_tree/drivers/rpmsg
install -m 0644 "$repo/kernel/include/linux/remoteproc/qcom_spss.h" \
	"$spss_header"
install -m 0644 "$drv/qcom_spss.c" "$spss_rproc_dir/qcom_spss.c"
install -m 0644 "$drv/qcom_glink_spss.c" \
	"$spss_glink_dir/qcom_glink_spss.c"
if ! grep -q '^config QCOM_SPSS$' "$spss_rproc_dir/Kconfig"; then
	cat >> "$spss_rproc_dir/Kconfig" <<'EOF'

config QCOM_SPSS
	tristate "Qualcomm Secure Processing SubSystem"
	depends on ARCH_QCOM && REMOTEPROC
	depends on RPMSG_QCOM_GLINK_SPSS
	select QCOM_MDT_LOADER
	help
	  Loads the signed SPSS firmware and exposes its GLINK channels on
	  Qualcomm SM8450/SM8550 devices.
EOF
fi
grep -q 'qcom_spss.o' "$spss_rproc_dir/Makefile" || \
	printf 'obj-$(CONFIG_QCOM_SPSS) += qcom_spss.o\n' \
		>> "$spss_rproc_dir/Makefile"
if ! grep -q '^config RPMSG_QCOM_GLINK_SPSS$' "$spss_glink_dir/Kconfig"; then
	cat >> "$spss_glink_dir/Kconfig" <<'EOF'

config RPMSG_QCOM_GLINK_SPSS
	tristate "Qualcomm GLINK SPSS transport"
	depends on RPMSG_QCOM_GLINK && QCOM_SMEM && MAILBOX
	help
	  GLINK transport for Qualcomm's Secure Processing SubSystem.
EOF
fi
grep -q 'qcom_glink_spss.o' "$spss_glink_dir/Makefile" || \
	printf 'obj-$(CONFIG_RPMSG_QCOM_GLINK_SPSS) += qcom_glink_spss.o\n' \
		>> "$spss_glink_dir/Makefile"

# SPCOM is the userspace-facing channel multiplexer above GLINK SPSS.  Keep it
# in drivers/soc/qcom so it is built against the same in-tree headers and
# symbol versions as the remoteproc transport.
spcom_dir=$kernel_tree/drivers/soc/qcom
install -m 0644 "$repo/kernel/include/uapi/linux/spcom.h" \
	"$kernel_tree/include/uapi/linux/spcom.h"
install -m 0644 "$repo/kernel/include/uapi/linux/spss_utils.h" \
	"$kernel_tree/include/uapi/linux/spss_utils.h"
install -m 0644 "$drv/spcom.c" "$spcom_dir/spcom.c"
install -m 0644 "$drv/spss_utils.c" "$spcom_dir/spss_utils.c"
install -m 0644 "$drv/qcom_sp_hlos_heap.c" "$spcom_dir/qcom_sp_hlos_heap.c"
if ! grep -q '^config QCOM_SPCOM$' "$spcom_dir/Kconfig"; then
	cat >> "$spcom_dir/Kconfig" <<'EOF'

config QCOM_SPCOM
	tristate "Qualcomm Secure Processor communication"
	depends on ARCH_QCOM && QCOM_SPSS
	help
	  Exposes the SPSS GLINK channels and DMA-BUF retention ioctls used by
	  Qualcomm Keymaster and Samsung's fingerprint secure applications.
EOF
fi
grep -q 'CONFIG_QCOM_SPCOM).*spcom.o' "$spcom_dir/Makefile" || \
	printf 'obj-$(CONFIG_QCOM_SPCOM) += spcom.o\n' >> "$spcom_dir/Makefile"
if ! grep -q '^config QCOM_SP_HLOS_HEAP$' "$spcom_dir/Kconfig"; then
	cat >> "$spcom_dir/Kconfig" <<'EOF'

config QCOM_SP_HLOS_HEAP
	tristate "Qualcomm HLOS/SPSS shared DMA-BUF heap"
	depends on ARCH_QCOM && QCOM_SCM && DMABUF_HEAPS && CMA
	help
	  Exposes the contiguous qcom,sp-hlos heap used by SPSS NVM and assigns
	  each allocation to HLOS and CP_SPSS_HLOS_SHARED for its DMA-BUF lifetime.
EOF
fi
grep -q 'CONFIG_QCOM_SP_HLOS_HEAP).*qcom_sp_hlos_heap.o' "$spcom_dir/Makefile" || \
	printf 'obj-$(CONFIG_QCOM_SP_HLOS_HEAP) += qcom_sp_hlos_heap.o\n' \
		>> "$spcom_dir/Makefile"
if ! grep -q '^config QCOM_SPSS_UTILS$' "$spcom_dir/Kconfig"; then
	cat >> "$spcom_dir/Kconfig" <<'EOF'

config QCOM_SPSS_UTILS
	tristate "Qualcomm Secure Processor userspace utilities"
	depends on ARCH_QCOM && QCOM_SPSS
	help
	  Exposes the SPSS boot-event ABI used to coordinate Qualcomm's sec_nvm
	  service and SP daemon across userspace processes.
EOF
fi
grep -q 'CONFIG_QCOM_SPSS_UTILS).*spss_utils.o' "$spcom_dir/Makefile" || \
	printf 'obj-$(CONFIG_QCOM_SPSS_UTILS) += spss_utils.o\n' \
		>> "$spcom_dir/Makefile"

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

cp "$cfg/config-mainline.aarch64" "$build_dir/.config"

# Two fragments, applied in order: the hardware one inherited byte-for-byte
# from the reference port, then the Ubuntu desktop one this port adds.  Keeping
# them separate means the inherited file stays comparable to its origin.
# An array, not a space-separated string: this repository lives under a path
# that contains spaces, and word splitting turned it into nonexistent files.
fragments=("$cfg/config-gts9uwifi.fragment")
[ -f "$cfg/config-ubuntu-desktop.fragment" ] && \
	fragments+=("$cfg/config-ubuntu-desktop.fragment")

apply_fragment() {
	while IFS= read -r setting; do
		case "$setting" in
			CONFIG_*=y)
				symbol=${setting%%=*}
				"$kernel_tree/scripts/config" --file "$build_dir/.config" \
					--enable "${symbol#CONFIG_}" ;;
			CONFIG_*=m)
				symbol=${setting%%=*}
				"$kernel_tree/scripts/config" --file "$build_dir/.config" \
					--module "${symbol#CONFIG_}" ;;
			CONFIG_*=\"*)
				symbol=${setting%%=*}
				value=${setting#*=}
				value=${value#\"}
				value=${value%\"}
				"$kernel_tree/scripts/config" --file "$build_dir/.config" \
					--set-str "${symbol#CONFIG_}" "$value" ;;
			'# CONFIG_'*' is not set')
				symbol=${setting#\# CONFIG_}
				symbol=${symbol% is not set}
				"$kernel_tree/scripts/config" --file "$build_dir/.config" \
					--disable "$symbol" ;;
		esac
	done < "$1"
}

for fragment in "${fragments[@]}"; do
	echo "applying config fragment: ${fragment##*/}"
	apply_fragment "$fragment"
done

if [ "$fingerprint_sensor" = 1 ]; then
	"$kernel_tree/scripts/config" --file "$build_dir/.config" \
		--module QCOMTEE --enable FINGERPRINT_EGIS_EL721 \
		--module STAR_K250A_LEGO \
		--module RPMSG_QCOM_GLINK_SPSS --module QCOM_SPSS \
		--module QCOM_SPSS_UTILS --module QCOM_SPCOM \
		--module QCOM_SP_HLOS_HEAP
else
	"$kernel_tree/scripts/config" --file "$build_dir/.config" \
		--module QCOMTEE --disable FINGERPRINT_EGIS_EL721 \
		--disable STAR_K250A_LEGO --disable QCOM_SPSS \
		--disable QCOM_SPSS_UTILS --disable QCOM_SPCOM \
		--disable QCOM_SP_HLOS_HEAP \
		--disable RPMSG_QCOM_GLINK_SPSS
fi

make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 olddefconfig

# A fragment line naming a symbol that does not exist is dropped silently by
# olddefconfig: that is how the GPU once shipped with no clock controller.
# Assert every requested setting survived.  A =y that a select could only
# satisfy as =m is warned about; anything missing is fatal.
missing=
downgraded=
for fragment in "${fragments[@]}"; do
	while IFS= read -r setting; do
		case "$setting" in
			CONFIG_*=y|CONFIG_*=m)
				symbol=${setting%%=*}
				want=${setting##*=}
				if grep -qxF "$symbol=y" "$build_dir/.config"; then
					:
				elif grep -qxF "$symbol=m" "$build_dir/.config"; then
					[ "$want" = y ] && downgraded="$downgraded $symbol"
				else
					missing="$missing $symbol"
				fi ;;
			CONFIG_*=\"*)
				symbol=${setting%%=*}
				grep -q "^$symbol=" "$build_dir/.config" || \
					missing="$missing $symbol" ;;
		esac
	done < "$fragment"
done
[ -n "$downgraded" ] && \
	echo "warning: fragment asked =y, kconfig could only give =m:$downgraded" >&2
if [ -n "$missing" ]; then
	echo "config fragment symbols unknown or disabled:$missing" >&2
	exit 1
fi

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

# Two reasons to pin the build identity rather than let the kernel pick it up
# from the host:
#
#  - Privacy. Without this the banner embeds the builder's account and machine
#    name (it read "root@PC-ARTURO" during bring-up), and that string ships
#    inside every published boot.img.
#  - Reproducibility. UTS_VERSION carries the build counter and timestamp, and
#    a one-character change there ("#1" vs "#18") shifts the linked image, so
#    two builds of identical sources never match byte for byte.
#
# SOURCE_DATE_EPOCH defaults to the commit date of the pinned kernel, so it is
# a property of the sources rather than of when we happened to build.
export KBUILD_BUILD_USER=${KBUILD_BUILD_USER:-ubuntu}
export KBUILD_BUILD_HOST=${KBUILD_BUILD_HOST:-gts9uwifi}
export SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-$(git -C "$kernel_tree" log -1 --format=%ct)}
export KBUILD_BUILD_TIMESTAMP=${KBUILD_BUILD_TIMESTAMP:-$(
	LC_ALL=C date -u -d "@$SOURCE_DATE_EPOCH" 2>/dev/null
)}
# The build counter lives in .version and increments on every link.
printf '0\n' > "$build_dir/.version"

# kbuild mints certs/signing_key.pem when the file is missing, and also when
# its .signing_key.pem.cmd stamp is missing, because the rule is if_changed.
# That is how the v1.3.0 key was replaced on 2026-10-17: the object directory
# had been pruned down to the key itself, and the next incremental build
# silently minted a new one.  The tablet runs with lockdown in integrity mode,
# so a module signed by any other key is rejected; a lost key means every
# later module change needs a new boot image.  Keep a copy of whatever key is
# present before building and refuse to go on if the build replaced it.
key_before=
if [ -f "$build_dir/certs/signing_key.pem" ]; then
	key_before=$(openssl x509 -in "$build_dir/certs/signing_key.pem" -noout -serial | sed 's/^serial=//')
	retained=$build_dir/certs/retained/$key_before
	if [ ! -f "$retained/signing_key.pem" ]; then
		install -d -m 0700 "$retained"
		install -m 0600 "$build_dir/certs/signing_key.pem" "$retained/signing_key.pem"
	fi
fi
make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 -j"$(nproc)" \
	Image.gz qcom/sm8550-samsung-gts9uwifi.dtb
if [ -n "$key_before" ]; then
	key_after=$(openssl x509 -in "$build_dir/certs/signing_key.pem" -noout -serial | sed 's/^serial=//')
	if [ "$key_after" != "$key_before" ]; then
		install -m 0600 "$build_dir/certs/retained/$key_before/signing_key.pem" \
			"$build_dir/certs/signing_key.pem"
		rm -f "$build_dir/certs/signing_key.x509"
		echo "kbuild replaced the module signing key ($key_before -> $key_after)." >&2
		echo "The previous key is back in $build_dir/certs/signing_key.pem; rerun the build so the image and every module use it. Set KERNEL_CLEAN=1 only when a new key is intended." >&2
		exit 1
	fi
fi

if [ "${BUILD_WIFI_MODULES:-1}" = 1 ]; then
	modules_root=$out_dir/modules-root
	case "$modules_root" in
		"$base"/out/*/modules-root) rm -rf -- "$modules_root" ;;
		*) echo "unsafe modules output path: $modules_root" >&2; exit 1 ;;
	esac

	# An isolated M= build needs the built-in export table under the
	# external-module name, and a clean O= tree lacks scripts/module.lds
	# until modules_prepare.
	module_tree=$kernel_tree/drivers/net/wireless/ath/ath12k
	make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 modules_prepare
	cp "$build_dir/vmlinux.symvers" "$build_dir/Module.symvers"
	make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 -j"$(nproc)" \
		M="$module_tree" modules
	make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
		M="$module_tree" \
		INSTALL_MOD_PATH="$modules_root" INSTALL_MOD_STRIP=1 \
		DEPMOD=true modules_install
	if grep -qx 'CONFIG_QCOMTEE=m' "$build_dir/.config"; then
		qcomtee_tree=$kernel_tree/drivers/tee/qcomtee
		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			-j"$(nproc)" M="$qcomtee_tree" modules
		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			M="$qcomtee_tree" INSTALL_MOD_PATH="$modules_root" \
			INSTALL_MOD_STRIP=1 DEPMOD=true modules_install
	fi
	if grep -qx 'CONFIG_STAR_K250A_LEGO=m' "$build_dir/.config"; then
		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			-j"$(nproc)" M="$snvm_dir" modules
		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			M="$snvm_dir" INSTALL_MOD_PATH="$modules_root" \
			INSTALL_MOD_STRIP=1 DEPMOD=true modules_install
	fi

	release=$(make -s -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
		kernelrelease)
	release_dir=$modules_root/lib/modules/$release
	# Tailscale needs /dev/net/tun for ordinary applications and MagicDNS.
	# CONFIG_TUN=m is not useful unless the signed module is in the image.
	bash "$repo/scripts/build-tailscale-tun.sh" \
		"$kernel_tree" "$build_dir" "$release_dir/updates"
	# The fingerprint provisioning helper mounts Android's EROFS system and
	# vendor images inside super read-only.  CONFIG_EROFS_FS=m needs the
	# signed module in the image for the same reason TUN does.
	bash "$repo/scripts/build-erofs-module.sh" \
		"$kernel_tree" "$build_dir" "$release_dir/updates"
	# Containers need the modular NAT/filter stack too, not just ath12k.
	# Without these modules Waydroid fails before Android starts, with
	# "can't initialize iptables table filter" from waydroid-net.sh.
	bash "$repo/scripts/build-netfilter-modules.sh" \
		"$kernel_tree" "$build_dir" "$release_dir/updates/netfilter"
	if grep -qx 'CONFIG_QCOM_SPSS=m' "$build_dir/.config" &&
	   grep -qx 'CONFIG_RPMSG_QCOM_GLINK_SPSS=m' "$build_dir/.config"; then
		# The fingerprint secure-transport helper also requires the small
		# board-specific IPCC IRQ bridge.  Keep it in the same signed module
		# set as the SPSS remoteproc/glink stack so replacing a kernel release
		# cannot leave fprintd waiting for a module signed by the previous key.
		spss_irq_module_dir=$base/build/spss-irq-module
		case "$spss_irq_module_dir" in
			"$base"/build/spss-irq-module)
				rm -rf -- "$spss_irq_module_dir"
				;;
			*) echo "unsafe SPSS IRQ module path: $spss_irq_module_dir" >&2; exit 1 ;;
		esac
		install -d "$spss_irq_module_dir" "$release_dir/updates"
		install -m 0644 "$repo/kernel/drivers/qcom_spss_irq.c" \
			"$spss_irq_module_dir/"
		install -m 0644 "$repo/kernel/modules/spss-irq/Makefile" \
			"$spss_irq_module_dir/"
		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			-j"$(nproc)" M="$spss_irq_module_dir" modules
		installed=$release_dir/updates/qcom_spss_irq.ko
		install -m 0644 "$spss_irq_module_dir/qcom_spss_irq.ko" "$installed"
		"$build_dir/scripts/sign-file" sha256 \
			"$build_dir/certs/signing_key.pem" \
			"$build_dir/certs/signing_key.x509" "$installed"
		modinfo -F signer "$installed" | grep -q .

		# Build only the two imported objects.  A directory-wide remoteproc
		# modules build also selects unrelated optional PRU modules, whose
		# dependencies are deliberately absent from this tablet kernel.
		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			M="$spss_glink_dir" clean
		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			M="$spss_rproc_dir" clean
		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			-j"$(nproc)" M="$spss_glink_dir" qcom_glink_spss.ko
		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			-j"$(nproc)" M="$spss_rproc_dir" \
			KBUILD_EXTRA_SYMBOLS="$spss_glink_dir/Module.symvers" \
			qcom_spss.ko
		install -d "$release_dir/updates"
		for module in \
			"$spss_glink_dir/qcom_glink_spss.ko" \
			"$spss_rproc_dir/qcom_spss.ko"; do
			installed=$release_dir/updates/${module##*/}
			install -m 0644 "$module" "$installed"
			"$build_dir/scripts/sign-file" sha256 \
				"$build_dir/certs/signing_key.pem" \
				"$build_dir/certs/signing_key.x509" "$installed"
			modinfo -F signer "$installed" | grep -q .
		done

		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			-j"$(nproc)" M="$spcom_dir" spss_utils.ko
		installed=$release_dir/updates/spss_utils.ko
		install -m 0644 "$spcom_dir/spss_utils.ko" "$installed"
		"$build_dir/scripts/sign-file" sha256 \
			"$build_dir/certs/signing_key.pem" \
			"$build_dir/certs/signing_key.x509" "$installed"
		modinfo -F signer "$installed" | grep -q .

		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			-j"$(nproc)" M="$spcom_dir" \
			KBUILD_EXTRA_SYMBOLS="$spss_rproc_dir/Module.symvers" \
			spcom.ko
		installed=$release_dir/updates/spcom.ko
		install -m 0644 "$spcom_dir/spcom.ko" "$installed"
		"$build_dir/scripts/sign-file" sha256 \
			"$build_dir/certs/signing_key.pem" \
			"$build_dir/certs/signing_key.x509" "$installed"
		modinfo -F signer "$installed" | grep -q .

		make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
			-j"$(nproc)" M="$spcom_dir" qcom_sp_hlos_heap.ko
		installed=$release_dir/updates/qcom_sp_hlos_heap.ko
		install -m 0644 "$spcom_dir/qcom_sp_hlos_heap.ko" "$installed"
		"$build_dir/scripts/sign-file" sha256 \
			"$build_dir/certs/signing_key.pem" \
			"$build_dir/certs/signing_key.x509" "$installed"
		modinfo -F signer "$installed" | grep -q .
	fi

	# v4l2loopback is the application-facing half of the camera bridge. Build
	# the exact reviewed revision against this exact kernel, then sign it with
	# the key generated by this kernel build. A DKMS package on the tablet
	# would be unable to reproduce that ABI or signature reliably.
	loopback_tree=$base/build/v4l2loopback-gts9u
	case "$loopback_tree" in
		"$base"/build/v4l2loopback-gts9u) rm -rf -- "$loopback_tree" ;;
		*) echo "unsafe v4l2loopback path: $loopback_tree" >&2; exit 1 ;;
	esac
	git clone --quiet https://github.com/v4l2loopback/v4l2loopback.git \
		"$loopback_tree"
	git -C "$loopback_tree" checkout --quiet "$v4l2loopback_commit"
	git -C "$loopback_tree" apply \
		"$repo/packaging/v4l2loopback/patches/0001-backward-compatible-client-usage-event.patch" \
		"$repo/packaging/v4l2loopback/patches/0002-fix-buffer-queue-management.patch" \
		"$repo/packaging/v4l2loopback/patches/0003-preserve-output-queue-for-capture.patch"
	make -C "$kernel_tree" O="$build_dir" ARCH=arm64 LLVM=1 \
		-j"$(nproc)" M="$loopback_tree" modules
	install -d "$release_dir/updates"
	install -m 0644 "$loopback_tree/v4l2loopback.ko" \
		"$release_dir/updates/v4l2loopback.ko"
	test -f "$build_dir/certs/signing_key.pem"
	test -f "$build_dir/certs/signing_key.x509"
	"$build_dir/scripts/sign-file" sha256 \
		"$build_dir/certs/signing_key.pem" \
		"$build_dir/certs/signing_key.x509" \
		"$release_dir/updates/v4l2loopback.ko"
	modinfo -F signer "$release_dir/updates/v4l2loopback.ko" | grep -q .
	install -m 0644 "$build_dir/modules.builtin" \
		"$release_dir/modules.builtin"
	install -m 0644 "$build_dir/modules.builtin.modinfo" \
		"$release_dir/modules.builtin.modinfo"
	find "$release_dir" -type f -name '*.ko*' -printf '%P\n' \
		| sort > "$release_dir/modules.order"
	depmod -b "$modules_root" "$release"
	mkdir -p "$modules_root/usr/lib"
	mv "$modules_root/lib/modules" "$modules_root/usr/lib/modules"
	rmdir "$modules_root/lib"
	printf '%s\n' "$release" > "$out_dir/kernel.release"
fi

install -m 0644 "$build_dir/arch/arm64/boot/Image.gz" "$out_dir/Image.gz"
install -m 0644 \
	"$build_dir/arch/arm64/boot/dts/qcom/sm8550-samsung-gts9uwifi.dtb" \
	"$out_dir/sm8550-samsung-gts9uwifi.dtb"
# ABL has rejected structural DTB changes before Linux can report them. The
# published v1.2.0 vendor_boot DTB is the last physically booted reference.
printf '%s  %s\n' \
	'613b3bb7729d55d1c60aaeda348a098163b79aed1efbf24cdcc582ff0d58ccc4' \
	"$out_dir/sm8550-samsung-gts9uwifi.dtb" | sha256sum -c -
install -m 0644 "$build_dir/.config" "$out_dir/config"

sha256sum "$out_dir/Image.gz" \
	"$out_dir/sm8550-samsung-gts9uwifi.dtb" \
	"$out_dir/config" > "$out_dir/SHA256SUMS"

cat > "$out_dir/fingerprint.layers" <<EOF
panel_fod=$fingerprint_panel
touch_fod=$fingerprint_touch
el721=$fingerprint_sensor
EOF

cat "$out_dir/SHA256SUMS"
