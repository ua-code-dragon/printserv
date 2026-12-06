#!/bin/bash
# Flash the printserv bootloader (lk) and kernel (boot.img) for SD card boot into the
# eMMC of the Orange Pi 3G-IoT-B with mtkclient on macOS (no SP Flash Tool needed).
#
#   scripts/tools/mtk-flash-sdboot.sh --backup-only   1) read-only: backup + offset check
#   scripts/tools/mtk-flash-sdboot.sh                 2) backup, check, write, verify
#   scripts/tools/mtk-flash-sdboot.sh --write FILE    check an existing backup, then write, verify
#   scripts/tools/mtk-flash-sdboot.sh --restore FILE  write back UBOOT+BOOTIMG from a backup
#
# Only two adjacent eMMC areas are written (identical addresses in the factory Android
# layout and in the Orange Pi/printserv layout):
#   UBOOT   0x3120000 (0x060000)  lk.bin
#   BOOTIMG 0x3180000 (0x600000)  boot.img (kernel, root = SD card)
# Addresses: mtkclient's ro/wo offsets in the eMMC user area (legacy DA) are the same as the
# scatter file's "linear" addresses - the user area starts with the 20 MB preloader region.
# Verified on the board: user area 0x0 = preloader (GFH FILE_INFO, EMI tag),
# 0x1400000 = MBR (55AA, extended partition at sector 1024), 0x1480000 = EBR1.
# Preloader, partition table (MBR/EBR1), NVRAM (WiFi MAC/calibration) stay untouched, so the
# USB download mode keeps working and every step can be undone.
#
# Needs mtkclient in tools/mtkclient (scripts/tools/install-mtkclient-macos.sh).
# Each mtkclient step needs a fresh USB connection of the board (the script tells you when).
set -euo pipefail
cd "$(dirname "$0")/../.."
PROJ=$(pwd)
if [ -n "${MTKCLIENT:-}" ]; then MTK_DIR=$MTKCLIENT
elif [ -x "$PROJ/mtkclient/mtk_venv/bin/python" ]; then MTK_DIR=$PROJ/mtkclient
else MTK_DIR=$PROJ/tools/mtkclient; fi
MTKPY=$MTK_DIR/mtk_venv/bin/python
SRC=${SRC:-$PROJ/output/release/printserv-1.0/sp-flash-tool/sd-boot}
OUT=$PROJ/output/board/mtk-$(date +%Y%m%d-%H%M%S)
LOG=$OUT/mtk-flash.log

# eMMC user area byte offsets (= scatter linear addresses)
UBOOT=0x3120000
REGION_LEN=0x660000            # UBOOT (0x60000) + BOOTIMG (0x600000)
BACKUP_START=0x1400000         # MBR ...
BACKUP_LEN=0x2380000           # ... to the end of BOOTIMG (0x3780000)

MODE=flash
case "${1:-}" in
    --backup-only) MODE=backup ;;
    --restore)     MODE=restore; RESTORE_FROM=${2:?backup file}; ;;
    --write)       MODE=write; BACKUP_FILE=${2:?backup file}; ;;
    "")            ;;
    *) sed -n '2,20s/^# \{0,1\}//p' "$0"; exit 1 ;;
esac

[ -x "$MTKPY" ] || { echo "mtkclient not found in $MTK_DIR - run scripts/tools/install-mtkclient-macos.sh"; exit 1; }
mkdir -p "$OUT"
export DYLD_LIBRARY_PATH="$(brew --prefix libusb 2>/dev/null)/lib:${DYLD_LIBRARY_PATH:-}"

say() { echo; echo "=== $*" | tee -a "$LOG"; }

connect() {
    echo
    echo ">>> Board must be OFF: unplug its power supply and the micro-USB cable."
    echo ">>> USB jumpers in the micro-USB position (1-3, 2-4; for the printer later: 3-5, 4-6)."
    echo ">>> The serial adapter may stay connected."
    read -r -p ">>> Press Enter, then plug the micro-USB cable (Mac <-> board) in when mtkclient waits ... " _
}

# On macOS the system CDC-ACM driver claims the preloader's USB serial interface, so the
# libusb path of mtkclient cannot handshake ("Handshake failed after retries"); talk to the
# /dev/cu.usbmodem* port instead. Override with MTK_OPTS="" (libusb) or other mtkclient options.
if [ -z "${MTK_OPTS+x}" ]; then
    if [ "$(uname)" = Darwin ]; then MTK_OPTS="--serialport DETECT"; else MTK_OPTS=""; fi
fi

# DRAM (EMI) settings for the legacy download agent's stage 2: our preloader carries the
# MTK_BLOADER_INFO_v11 table (same 6 DRAM/eMMC records as the factory one, see BUILD_GUIDE 2.4)
PRELOADER=${PRELOADER:-$SRC/preloader_hexing72_cwet_kk.bin}

mtk() { # run mtkclient, log everything
    echo "\$ mtk.py $* --preloader $PRELOADER $MTK_OPTS" >> "$LOG"
    # shellcheck disable=SC2086
    # mtk-run.py: mtk.py with only MediaTek USB ids, so DETECT cannot pick the debug-UART adapter
    MTK_DIR="$MTK_DIR" "$MTKPY" "$PROJ/scripts/tools/mtk-run.py" "$@" --preloader "$PRELOADER" $MTK_OPTS 2>&1 | tee -a "$LOG"
}

check_backup() { # file -> verifies the expected signatures at the expected offsets
    /usr/bin/python3 - "$1" <<'EOF'
import sys
d = open(sys.argv[1], "rb").read()
# backup = eMMC user area 0x1400000..0x3780000 (scatter linear addresses)
base = 0x1400000
def at(addr, n): return d[addr - base: addr - base + n]
ok = True
def chk(name, cond, info):
    global ok
    print("  %-34s %s  %s" % (name, "OK " if cond else "BAD", info))
    ok &= cond
chk("size", len(d) == 0x2380000, "%d bytes" % len(d))
chk("MBR @0x1400000: 55AA", at(0x1400000 + 510, 2) == b"\x55\xaa", at(0x1400000 + 510, 2).hex())
chk("EBR1 @0x1480000: 55AA", at(0x1480000 + 510, 2) == b"\x55\xaa", at(0x1480000 + 510, 2).hex())
chk("UBOOT @0x3120000: MTK header 'LK'", at(0x3120000, 4) == b"\x88\x16\x88\x58" and at(0x3120000 + 8, 2) == b"LK",
    at(0x3120000, 12).hex())
chk("BOOTIMG @0x3180000: ANDROID!", at(0x3180000, 8) == b"ANDROID!", repr(at(0x3180000, 8)))
mbr = at(0x1400000, 512)
parts = []
for i in range(4):
    e = mbr[446 + 16 * i: 462 + 16 * i]
    if e[4]:
        parts.append("type 0x%02x start %d size %d" % (e[4], int.from_bytes(e[8:12], "little"), int.from_bytes(e[12:16], "little")))
print("  MBR entries: " + "; ".join(parts))
sys.exit(0 if ok else 1)
EOF
}

backup() {
    say "1) Read-only backup of the eMMC ${BACKUP_START}+${BACKUP_LEN} (partition table, NVRAM, UBOOT, BOOTIMG)"
    connect
    mtk ro $BACKUP_START $BACKUP_LEN "$OUT/emmc-0x1400000-0x3780000.bin" --parttype user
    say "Checking the backup (proves that the offsets address the eMMC user area as expected)"
    if ! check_backup "$OUT/emmc-0x1400000-0x3780000.bin" | tee -a "$LOG"; then
        echo "Backup check FAILED - nothing was written. Send $LOG to the developer."; exit 1
    fi
    shasum -a 256 "$OUT/emmc-0x1400000-0x3780000.bin" | tee -a "$LOG"
    echo "Backup: $OUT/emmc-0x1400000-0x3780000.bin  (keep it!)"
}

make_region() { # lk.bin padded to 0x60000 + boot.img padded to 0x600000
    /usr/bin/python3 - "$1" "$2" "$3" <<'EOF'
import sys
lk = open(sys.argv[1], "rb").read(); boot = open(sys.argv[2], "rb").read()
assert lk[:4] == b"\x88\x16\x88\x58" and lk[8:10] == b"LK", "lk.bin: no MTK LK header"
assert boot[:8] == b"ANDROID!", "boot.img: no Android boot image"
assert len(lk) <= 0x60000 and len(boot) <= 0x600000
open(sys.argv[3], "wb").write(lk.ljust(0x60000, b"\0") + boot.ljust(0x600000, b"\0"))
print("  region image: lk %d + boot.img %d bytes -> %d bytes" % (len(lk), len(boot), 0x660000))
EOF
}

write_and_verify() { # region file
    say "2) Writing UBOOT + BOOTIMG at ${UBOOT}, length ${REGION_LEN}"
    connect
    mtk wo $UBOOT $REGION_LEN "$1" --parttype user
    say "3) Verify: reading the region back"
    connect
    mtk ro $UBOOT $REGION_LEN "$OUT/verify-uboot-bootimg.bin" --parttype user
    if cmp "$1" "$OUT/verify-uboot-bootimg.bin"; then
        say "VERIFIED: eMMC UBOOT+BOOTIMG = $(basename "$1")"
    else
        say "VERIFY FAILED - run again, or restore with: $0 --restore <backup file>"; exit 1
    fi
}

case $MODE in
    backup)
        backup ;;
    flash)
        backup
        say "Building the region image from $SRC"
        make_region "$SRC/lk.bin" "$SRC/boot.img" "$OUT/printserv-uboot-bootimg.bin" | tee -a "$LOG"
        echo; read -r -p ">>> Backup OK. Write the printserv lk + kernel now? [y/N] " yn
        [ "$yn" = y ] || { echo "Nothing written."; exit 0; }
        write_and_verify "$OUT/printserv-uboot-bootimg.bin"
        echo
        echo "Done. Unplug USB, insert the printserv SD card, connect the power supply."
        echo "Serial console: Linux version 3.4.67 (builder@...) and 'printserv login:'." ;;
    write)
        say "Checking the existing backup $BACKUP_FILE"
        if ! check_backup "$BACKUP_FILE" | tee -a "$LOG"; then
            echo "Backup check FAILED - nothing written."; exit 1
        fi
        say "Building the region image from $SRC"
        make_region "$SRC/lk.bin" "$SRC/boot.img" "$OUT/printserv-uboot-bootimg.bin" | tee -a "$LOG"
        echo; read -r -p ">>> Write the printserv lk + kernel now? [y/N] " yn
        [ "$yn" = y ] || { echo "Nothing written."; exit 0; }
        write_and_verify "$OUT/printserv-uboot-bootimg.bin"
        echo
        echo "Done. Unplug USB, insert the printserv SD card, connect the power supply."
        echo "Serial console: Linux version 3.4.67 (builder@...) and 'printserv login:'." ;;
    restore)
        say "Restore UBOOT+BOOTIMG from $RESTORE_FROM"
        check_backup "$RESTORE_FROM" | tee -a "$LOG"
        /usr/bin/python3 -c "import sys; d=open(sys.argv[1],'rb').read(); open(sys.argv[2],'wb').write(d[0x1D20000:0x1D20000+0x660000])" \
            "$RESTORE_FROM" "$OUT/restore-uboot-bootimg.bin"
        write_and_verify "$OUT/restore-uboot-bootimg.bin" ;;
esac
echo "Log: $LOG"
