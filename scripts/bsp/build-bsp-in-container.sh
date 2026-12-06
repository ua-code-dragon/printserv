#!/bin/bash
# Build the Orange Pi 3G-IoT-B (MT6572) bootloaders and the Linux 3.4.67 kernel.
#
# Runs INSIDE the printserv/kernel-builder container (Ubuntu 14.04, linux/amd64):
#   /work  = Docker volume with the BSP checkouts (kernel, uboot, external, toolchain)
#   /out   = host directory receiving the results (project/output/bsp)
#   /tools = scripts/tools of this project (mkbootimg.py, mtk-mkimage.py)
#
# This replicates the Orange Pi build scripts (OrangePi3G-iot_scripts/lib/compilation.sh,
# build_image.sh) for board "3g-iot-B" == MTK project "hexing72_cwet_kk", non-interactively,
# with two printserv changes:
#   * kernel command line root=/dev/mmcblk1 (whole microSD card = root fs) for SD boot
#     (and a second kernel with root=/dev/mmcblk0p4 for eMMC boot),
#   * CONFIG_USB_PRINTER=y (USB printer class driver, /dev/usb/lp0).
#
# Usage: build-bsp-in-container.sh [all|bootloader|kernel]
set -euo pipefail

STEP=${1:-all}
ROOT=/work
OUT=/out
TOOLSDIR=/tools
BOARD=3g-iot-B
MTK_PROJECT=hexing72_cwet_kk
TOOLS=$ROOT/toolchain/arm-eabi-4.7/bin/arm-eabi-
BUILD=$ROOT/output
OBJ=$BUILD/obj
KOBJ=$OBJ/KERNEL_OBJ
JOBS=${JOBS:-$(nproc)}

# Debug UART = ttyMT0 (MT6572 has only ttyMT0/ttyMT1; the factory kernel and lk use ttyMT0).
# (The Orange Pi kernels had console=ttyMT3, which does not exist; MTK's uart.c rewrites it to
# lk's console port at boot. Stating ttyMT0 here directly matches the getty in the rootfs.)
CMDLINE_BASE="console=ttyMT0,921600n1 rootwait=1 rw vmalloc=500M slub_max_order=0 slub_debug=O"

log() { echo -e "\n=== [$(date '+%H:%M:%S')] $*"; }

mkdir -p "$OUT"

prepare() {
    log "Preparing MTK project output directory ($OBJ)"
    mkdir -p "$OBJ"
    if [ ! -e "$OBJ/.printserv-prepared" ]; then
        # Same as compile_uboot()/compile_kernel() in the Orange Pi scripts:
        cp -rfa "$ROOT/external/$MTK_PROJECT/"* "$OBJ/"
        echo "$MTK_PROJECT" > "$BUILD/project"
        # Board "B" specific overrides inside the shared mediatek tree
        cp "$ROOT/external/project/b/config/common/custom.conf" "$ROOT/external/mediatek/config/common/"
        cp "$ROOT/external/project/b/kernel/drivers/keypad/kpd.c" "$ROOT/external/mediatek/kernel/drivers/keypad/"
        rm -f "$ROOT/external/mediatek/platform/mt6572/kernel/drivers/dispsys/ddp_rdma.c"
        cp "$ROOT/external/project/b/lk/"* "$ROOT/external/mediatek/platform/mt6572/lk/"
        touch "$OBJ/.printserv-prepared"
    fi
    apply_patches
}

apply_patches() {
    # printserv patches for the vendor sources (scripts/bsp/patches, mounted at /bsp/patches)
    local p
    for p in /bsp/patches/*.patch; do
        [ -e "$p" ] || continue
        if patch -p1 -d "$ROOT/external" -R --dry-run -s -f < "$p" >/dev/null 2>&1; then
            echo "patch already applied: $(basename "$p")"
        else
            log "Applying $(basename "$p")"
            patch -p1 -d "$ROOT/external" -f < "$p"
        fi
        # files of external/$MTK_PROJECT/ were copied to $OBJ by prepare (first run only) and
        # are compiled from there: refresh those copies
        local f
        for f in $(sed -n "s|^+++ b/\($MTK_PROJECT/[^[:space:]]*\).*|\1|p" "$p"); do
            cp -v "$ROOT/external/$f" "$OBJ/${f#$MTK_PROJECT/}"
        done
    done
}

emigen() {
    # The preloader Makefile appends $OBJ/EMIGEN/MTK_Loader_Info.tag (EMI/DRAM table that
    # SP Flash Tool's download agent needs) to the binary. The Orange Pi tree ships the
    # compiled custom_emi.c but not this tag, so generate it with MediaTek's emigen from
    # the same 6-part memory list (CUSTGEN copy). Output goes to a temp dir first and is
    # checked against the shipped custom_emi.c, so the preloader code itself is unchanged.
    log "Generating EMI info tag (emigen)"
    local tmp=/tmp/emigen
    rm -rf $tmp; mkdir -p $tmp/PRELOADER_OBJ $tmp/EMIGEN/inc
    (cd "$ROOT/external" && MTK_ROOT_OUT=$tmp perl mediatek/build/tools/emigen/MT6572/emigen.pl \
        $MTK_PROJECT/CUSTGEN/custom/preloader/inc/custom_MemoryDevice.h \
        mediatek/build/tools/emigen/MT6572/MemoryDeviceList_MT6572.xls MT6572 $MTK_PROJECT)
    diff <(grep -v "last modified" "$OBJ/PRELOADER_OBJ/custom_emi.c") \
         <(grep -v "last modified" $tmp/PRELOADER_OBJ/custom_emi.c)
    rm -rf "$OBJ/EMIGEN"; cp -a $tmp/EMIGEN "$OBJ/EMIGEN"
}

build_bootloader() {
    emigen
    log "Building preloader"
    export CROSS_COMPILE=$TOOLS TOOLCHAIN_PREFIX=$TOOLS
    export TOOLCHAIN_PATH=$ROOT/toolchain/arm-linux-androideabi-4.7/bin
    export MTK_PROJECT TARGET_PRODUCT=$MTK_PROJECT
    export PATH=$ROOT/toolchain/arm-eabi-4.7/bin:$ROOT/toolchain/arm-linux-androideabi-4.7/bin:$ROOT/external/make:$PATH
    (cd "$ROOT/uboot/preloader" && ./sh.sh)
    log "Building lk (little kernel)"
    (cd "$ROOT/uboot/lk" && ./sh.sh)

    mkdir -p "$OUT/flash"
    cp -v "$OBJ/PRELOADER_OBJ/bin/preloader_$MTK_PROJECT.bin" "$OUT/flash/"
    cp -v "$OBJ/BOOTLOADER_OBJ/build-$MTK_PROJECT/lk.bin" "$OUT/flash/"
    cp -v "$OBJ/BOOTLOADER_OBJ/build-$MTK_PROJECT/logo.bin" "$OUT/flash/"
}

kconfig_set() { # file option value
    "$ROOT/kernel/scripts/config" --file "$KOBJ/.config" "$@"
}

build_kernel() {
    export PATH=$ROOT/external/make:$PATH
    export TARGET_PRODUCT=$MTK_PROJECT
    local MK="make -C $ROOT/kernel ARCH=arm CROSS_COMPILE=$TOOLS O=$KOBJ"

    log "Configuring kernel (${BOARD}_linux_defconfig + printserv changes)"
    $MK ${BOARD}_linux_defconfig
    kconfig_set --enable USB_PRINTER
    kconfig_set --set-str CMDLINE "$CMDLINE_BASE root=/dev/mmcblk1"
    $MK silentoldconfig
    cp "$KOBJ/.config" "$OUT/kernel-config-printserv"

    for variant in sd emmc; do
        case $variant in
            sd)   rootdev=/dev/mmcblk1 ;;
            emmc) rootdev=/dev/mmcblk0p4 ;;
        esac
        log "Building kernel, variant '$variant' (root=$rootdev)"
        kconfig_set --set-str CMDLINE "$CMDLINE_BASE root=$rootdev"
        $MK silentoldconfig
        $MK -j"$JOBS" zImage
        grep -q "root=$rootdev" "$KOBJ/.config"

        python "$TOOLSDIR/mtk-mkimage.py" "$KOBJ/arch/arm/boot/zImage" KERNEL > "$KOBJ/kernel_${MTK_PROJECT}.bin"
        python "$TOOLSDIR/mkbootimg.py" --kernel "$KOBJ/kernel_${MTK_PROJECT}.bin" \
            --board 2016.07.04 --output "$OUT/boot-$variant.img"
        python "$TOOLSDIR/mkbootimg.py" --info "$OUT/boot-$variant.img"
    done

    # Kernel modules (only the GPU driver is =m; installed for completeness)
    log "Building kernel modules"
    $MK -j"$JOBS" modules || true
    rm -rf "$BUILD/modules"
    $MK modules_install INSTALL_MOD_PATH="$BUILD/modules" || true
    if [ -d "$BUILD/modules/lib/modules" ]; then
        tar -C "$BUILD/modules" -czf "$OUT/kernel-modules.tar.gz" lib/modules
    fi
    cp "$KOBJ/System.map" "$OUT/System.map"
    # (no "strings | grep -m1" pipe here: SIGPIPE + pipefail would abort the script)
    strings "$KOBJ/vmlinux" > "$KOBJ/vmlinux.strings"
    grep -m1 "^Linux version" "$KOBJ/vmlinux.strings" | tee "$OUT/kernel-version.txt"
}

wifi_nvram_default() {
    # MediaTek default WiFi NVRAM file (WIFI_CFG_PARAM_STRUCT, 512 bytes) compiled with the BSP
    # toolchain from the project's CFG_WIFI_Default.h (the header defines MT6628 itself, which
    # selects the variant used by the MT6572); copied to
    # yocto/meta-printserv/recipes-bsp/mt6572-connectivity/files/WIFI.default
    log "Generating the default WiFi NVRAM file"
    local C="$ROOT/external/$MTK_PROJECT/CUSTGEN/custom/cgen" w=/tmp/wifinvram
    mkdir -p $w
    printf '#include "%s/cfgdefault/CFG_WIFI_Default.h"\n' "$C" > $w/wifi_default.c
    printf 'const unsigned int wifi_cfg_size = sizeof(WIFI_CFG_PARAM_STRUCT);\n' >> $w/wifi_default.c
    ${TOOLS}gcc -c -O0 -w -I"$C/cfgfileinc" -I"$C/inc" $w/wifi_default.c -o $w/wifi_default.o
    ${TOOLS}objcopy -O binary --only-section=.data $w/wifi_default.o "$OUT/wifi-nvram-default.bin"
    [ "$(stat -c %s "$OUT/wifi-nvram-default.bin")" = 512 ]
}

copy_flash_files() {
    log "Collecting eMMC flash layout files"
    mkdir -p "$OUT/flash"
    cp -v "$ROOT/external/system/$MTK_PROJECT/MBR" "$ROOT/external/system/$MTK_PROJECT/EBR1" \
          "$ROOT/external/system/$MTK_PROJECT/MT6572_Android_scatter.txt" "$OUT/flash/"
    # Vendor prebuilt kernels (fallback)
    mkdir -p "$OUT/vendor-prebuilt"
    cp -v "$ROOT/external/system/$MTK_PROJECT/boot_sd.img" "$ROOT/external/system/$MTK_PROJECT/boot_emmc.img" \
          "$OUT/vendor-prebuilt/"
    # Record exact source revisions
    for d in kernel uboot external toolchain scripts; do
        echo "$d $(git -C "$ROOT/$d" rev-parse HEAD 2>/dev/null || echo unknown)"
    done > "$OUT/bsp-source-revisions.txt"
}

case "$STEP" in
    all)        prepare; copy_flash_files; build_kernel; build_bootloader; wifi_nvram_default ;;
    wifinvram)  wifi_nvram_default ;;
    bootloader) prepare; build_bootloader ;;
    kernel)     prepare; build_kernel ;;
    flashfiles) copy_flash_files ;;
    *) echo "usage: $0 [all|bootloader|kernel|flashfiles|wifinvram]"; exit 1 ;;
esac
log "Done. Results in $OUT"
