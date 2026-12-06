#!/bin/bash
# Assemble the flashable deliverables from the BSP and Yocto build results.
#
#   scripts/make-release.sh
#
# Inputs : output/bsp/            (scripts/build-bsp.sh)
#          output/yocto/images/   (scripts/build-yocto.sh)
# Output : output/release/printserv-<version>/
#            sdcard/printserv-sd.img            -> write to the microSD card (whole card)
#            sp-flash-tool/sd-boot/             -> eMMC: bootloader + kernel that boots the SD card
#            sp-flash-tool/emmc-boot/           -> alternative: everything on the eMMC, no SD card
#            SHA256SUMS
set -euo pipefail
cd "$(dirname "$0")/.."
PROJ=$(pwd)
BSP=output/bsp
IMG=output/yocto/images
VERSION=${VERSION:-1.0}
REL=output/release/printserv-$VERSION

for f in $BSP/boot-sd.img $BSP/boot-emmc.img $BSP/flash/preloader_hexing72_cwet_kk.bin \
         $BSP/flash/lk.bin $BSP/flash/logo.bin $BSP/flash/MBR $BSP/flash/EBR1 \
         $BSP/flash/MT6572_Android_scatter.txt $IMG/printserv-rootfs.ext4; do
    [ -f "$f" ] || { echo "missing $f - run scripts/build-bsp.sh and scripts/build-yocto.sh first"; exit 1; }
done

rm -rf "$REL"
mkdir -p "$REL/sdcard" "$REL/sp-flash-tool/sd-boot" "$REL/sp-flash-tool/emmc-boot"

# --- microSD card image: the ext4 root file system covers the whole card -----------
cp "$IMG/printserv-rootfs.ext4" "$REL/sdcard/printserv-sd.img"

# --- SP Flash Tool packages -------------------------------------------------------------
common() {
    local dst=$1
    cp $BSP/flash/preloader_hexing72_cwet_kk.bin $BSP/flash/lk.bin $BSP/flash/logo.bin \
       $BSP/flash/MBR $BSP/flash/EBR1 "$dst/"
}

# a) SD boot: kernel with root=/dev/mmcblk1, the eMMC SYSTEM partition is not written
common "$REL/sp-flash-tool/sd-boot"
cp $BSP/boot-sd.img "$REL/sp-flash-tool/sd-boot/boot.img"
awk '
    /partition_name: SYSTEM/ { sys = 1 }
    sys && /is_download:/   { sub(/true/, "false"); sys = 0 }
    { print }
' $BSP/flash/MT6572_Android_scatter.txt > "$REL/sp-flash-tool/sd-boot/MT6572_Android_scatter.txt"

# b) eMMC boot: kernel with root=/dev/mmcblk0p4, root file system in the SYSTEM partition
common "$REL/sp-flash-tool/emmc-boot"
cp $BSP/boot-emmc.img "$REL/sp-flash-tool/emmc-boot/boot.img"
cp "$IMG/printserv-rootfs.ext4" "$REL/sp-flash-tool/emmc-boot/rootfs.img"
cp $BSP/flash/MT6572_Android_scatter.txt "$REL/sp-flash-tool/emmc-boot/"

# check: only the SYSTEM entry differs between the two scatter files
changed=$( (diff $BSP/flash/MT6572_Android_scatter.txt "$REL/sp-flash-tool/sd-boot/MT6572_Android_scatter.txt" || true) \
    | grep -c '^>' || true)
[ "$changed" = 1 ] || { echo "scatter patch failed ($changed lines changed)"; exit 1; }

# --- extras ------------------------------------------------------------------------------
cp $BSP/kernel-version.txt $BSP/bsp-source-revisions.txt "$REL/"
[ -f $IMG/yocto-layer-revisions.txt ] && cp $IMG/yocto-layer-revisions.txt "$REL/"
[ -f $IMG/printserv-rootfs.manifest ] && cp $IMG/printserv-rootfs.manifest "$REL/package-list.txt"
cat > "$REL/README.txt" <<'EOF'
printserv – print server image for the Orange Pi 3G-IoT-B

sdcard/printserv-sd.img
    Write it to the WHOLE microSD card (not to a partition), e.g. with
    balenaEtcher or:  sudo dd if=printserv-sd.img of=/dev/rdiskN bs=4m
sp-flash-tool/sd-boot/
    Flash once to the board's eMMC with SP Flash Tool. First install over the factory
    Android: mode "Firmware Upgrade" (partition table changes, NVRAM is kept);
    later updates: "Download Only". Only a green "Download OK" means success.
    Installs preloader, lk, logo and the printserv kernel that uses the SD card.
sp-flash-tool/emmc-boot/
    Alternative without SD card: kernel + root file system on the eMMC.

Serial console: 921600 8N1 (ttyMT0). Default logins: SSH user "admin",
password "printserv" (change it!),
Windows printer account "print" / "print".
Full instructions: docs/FLASHING.md and docs/USER_GUIDE.md in the project.
EOF

# Optional: SP Flash Tool for Linux x86_64 from the Orange Pi BSP (146 MB)
if [ "${WITH_FLASHTOOL:-0}" = 1 ]; then
    docker run --rm -v printserv-bsp:/work:ro -v "$PROJ/$REL":/rel printserv/yocto-builder \
        cp -a /work/external/SP_Flash_Tool_v5.1644_Linux /rel/SP_Flash_Tool_v5.1644_Linux
fi

# --- test results of this root file system (scripts/test-rootfs.sh), if there are any ----
# only a log written after the rootfs was built belongs to it
TESTLOG=$(ls -t output/test/rootfs-tests-*.log 2>/dev/null | head -n 1 || true)
if [ -n "$TESTLOG" ] && [ "$TESTLOG" -nt "$IMG/printserv-rootfs.ext4" ]; then
    cp "$TESTLOG" "$REL/test-results.log"
    echo "test results: $TESTLOG ($(grep -m1 -E '^=== [0-9]+ passed' "$TESTLOG" || echo 'no summary'))"
else
    echo "WARNING: no test log newer than the root file system - run scripts/test-rootfs.sh"
fi

(cd "$REL" && find . -type f ! -name SHA256SUMS ! -path "./SP_Flash_Tool*" | sort \
    | xargs shasum -a 256 > SHA256SUMS)
echo "Release in $REL:"
(cd "$REL" && find . -type f ! -path "./SP_Flash_Tool*" | sort | xargs ls -la)
