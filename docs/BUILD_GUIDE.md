# printserv build guide

How the printserv image is built, so every step can be reproduced by hand. The
scripts in `scripts/` run exactly these commands. Results of the original build and
all problems met on the way are recorded in [ACTION_LOG.md](ACTION_LOG.md).

## 0. Overview

```
 Orange Pi BSP (GitHub, Linux 3.4.67, MTK tools)          Yocto 5.0 scarthgap
 ───────────────────────────────────────────────          ─────────────────────────────
 docker: printserv/kernel-builder (Ubuntu 14.04 amd64)   docker: printserv/yocto-builder (Ubuntu 22.04 arm64)
   preloader + EMI tag, lk, logo                            meta-printserv layer
   kernel zImage -> boot-sd.img / boot-emmc.img             bitbake printserv-image -> rootfs.ext4
                 \                                         /
                  scripts/make-release.sh -> output/release/printserv-1.0/
```

Why two parts? MT6572 is only supported by MediaTek's 2013-era Android BSP. Its kernel
(3.4.67) and bootloaders need the vendor's GCC 4.7 and cannot be built by a current
Yocto. The vendor kernel is therefore built separately with the vendor toolchain, and
Yocto builds only the user space (machine `orangepi-3giot-b`, kernel provider
`linux-dummy`, `OLDEST_KERNEL = "3.2.0"` so that glibc still runs on 3.4).

## 1. Host preparation (macOS, Apple Silicon or Intel)

* **Docker Desktop** with Rosetta/x86 emulation enabled (Settings → General → "Use Rosetta for
  x86/amd64 emulation"). Resources: ≥ 4 GB RAM (≥ 12 GB recommended for faster Yocto builds),
  ≥ 100 GB disk.
* Nothing else is needed on the Mac. git, compilers and Python run inside the containers.
  (`configure-image.sh` and `make-release.sh` use only bash, awk and shasum from macOS.)

Two Docker volumes hold the Linux sources and build trees. The Linux kernel tree needs a
case-sensitive file system, and the macOS default is case-insensitive:

```bash
docker volume create printserv-bsp       # BSP sources + kernel/bootloader objects
docker volume create printserv-yocto     # Yocto layers, build dir, downloads, sstate cache
```

Build the two container images:

```bash
docker build -t printserv/kernel-builder docker/kernel-builder
docker build -t printserv/yocto-builder docker/yocto-builder
```

* `kernel-builder`: `ubuntu:14.04`, **linux/amd64** (the vendor GCC 4.7 is an x86-64
  binary; some MTK tools are 32-bit → i386 libraries), with build-essential, bc, perl,
  python2, lzop, u-boot-tools…, user `builder` (uid 1000).
* `yocto-builder`: `ubuntu:22.04`, native arch, the Yocto host packages (gawk, chrpath,
  diffstat, python3, zstd, lz4, file, cpio, …), locale `en_US.UTF-8`, user `builder`.

## 2. Kernel and bootloaders (`scripts/build-bsp.sh`)

### 2.1 Sources
Run in a shell in the native container (`docker run --rm -it -v printserv-bsp:/work
printserv/yocto-builder bash`, after `chown 1000:1000 /work` as root):

| Directory in /work | Repository (github.com/orangepi-xunlong/…) | Revision |
|--------------------|-------------------------------------------|----------|
| `scripts`   | OrangePi3G-iot_scripts   | 66617ee33450e166b18c575fd1d6623523d3ce56 |
| `uboot`     | OrangePi3G-iot_uboot     | 21e1ac591e08f87d0652dc644eb5481ef387f40d |
| `toolchain` | OrangePi3G-iot_toolchain | 58dbb9408e099a273c218e2724553c104588c002 |
| `kernel`    | OrangePi3G-iot_kernel    | 071a5f021455b403a00afa93dfe385909dab0481 |
| `external`  | OrangePi3G-iot_external  | b8a66e9bde91d75a8535dc6342d668efb6ab14ee |

```bash
git clone --depth 1 https://github.com/orangepi-xunlong/OrangePi3G-iot_kernel.git kernel
# ... same for the others (scripts/bsp/fetch-bsp-sources.sh), then check the revision
```

### 2.2 Prepare the MTK project (board B = MTK project `hexing72_cwet_kk`)
In the amd64 container (`docker run --rm -it -v printserv-bsp:/work printserv/kernel-builder bash`):

```bash
cd /work
mkdir -p output/obj
cp -rfa external/hexing72_cwet_kk/* output/obj/
echo hexing72_cwet_kk > output/project
cp external/project/b/config/common/custom.conf external/mediatek/config/common/
cp external/project/b/kernel/drivers/keypad/kpd.c external/mediatek/kernel/drivers/keypad/
rm -f external/mediatek/platform/mt6572/kernel/drivers/dispsys/ddp_rdma.c
cp external/project/b/lk/* external/mediatek/platform/mt6572/lk/
```

(the same as `compile_uboot` / `compile_kernel` for board "3g-iot-B" in
`scripts/lib/compilation.sh` of the Orange Pi scripts).

### 2.3 Kernel
```bash
export PATH=/work/external/make:$PATH TARGET_PRODUCT=hexing72_cwet_kk
MK="make -C /work/kernel ARCH=arm CROSS_COMPILE=/work/toolchain/arm-eabi-4.7/bin/arm-eabi- O=/work/output/obj/KERNEL_OBJ"
$MK 3g-iot-B_linux_defconfig
# printserv changes:
/work/kernel/scripts/config --file /work/output/obj/KERNEL_OBJ/.config --enable USB_PRINTER
/work/kernel/scripts/config --file /work/output/obj/KERNEL_OBJ/.config --set-str CMDLINE \
  "console=ttyMT0,921600n1 rootwait=1 rw vmalloc=500M slub_max_order=0 slub_debug=O root=/dev/mmcblk1"
$MK silentoldconfig
$MK -j8 zImage
```

* The MT6572 kernel ignores the root= / console= coming from lk (`cmdline_filter`), so
  the root device is compiled in via `CONFIG_CMDLINE`:
  * SD card boot: `root=/dev/mmcblk1` (whole card, no partition table)
  * eMMC boot: `root=/dev/mmcblk0p4` (SYSTEM partition; MBR entry 4 at 0x4b40000)
* `CONFIG_USB_PRINTER=y` adds `/dev/usb/lp0`. CUPS itself uses libusb, but the class
  driver is useful for `printserv-printer-setup` and debugging.

Vendor source patches from `scripts/bsp/patches/` are applied to `external/` before the
build (`patch -p1 -d /work/external < …`; `build-bsp-in-container.sh` skips already applied
ones):

* `0001-mt6572-quiet-deep-idle-debug-output.patch` – the vendor deep idle code prints ~15
  debug lines (wake-up reason, timers, GPT registers, `[SPM] Deep Idle/WDT with …` at
  KERN_CRIT, `[WDT] suspend/resume`) on every deep idle exit, several times a second, on
  the UART. They are printed only with `echo log 1 > /sys/power/dpidle_state`.
* `0002-sdcard-no-uhs.patch` – the board customization (`hexing72_cwet_kk/CUSTGEN/custom/kernel/
  core/board.c`) enables UHS-I on the SD slot (1.8 V SDR104, 200 MHz), which gave continuous CRC
  errors on the board; the slot now runs in high-speed mode (3.3 V, 50 MHz). Files under
  `hexing72_cwet_kk/` are compiled from their copies in `output/obj/`, which the script refreshes.

Pack it like the vendor scripts (`mkimage zImage KERNEL` + `mkbootimg`). The vendor tools are
32-bit x86 binaries that do not run under Rosetta, so printserv uses Python versions
that produce byte-identical output (checked against the vendor `boot_sd.img`):

```bash
python /tools/mtk-mkimage.py output/obj/KERNEL_OBJ/arch/arm/boot/zImage KERNEL > kernel.bin
python /tools/mkbootimg.py --kernel kernel.bin --board 2016.07.04 --output boot-sd.img
# (defaults: base 0x10000000, kernel_offset 0x8000, ramdisk_offset 0x01000000,
#  second_offset 0x00f00000, tags_offset 0x100, pagesize 2048, empty cmdline)
python /tools/mkbootimg.py --info boot-sd.img
```

Repeat with `root=/dev/mmcblk0p4` for `boot-emmc.img`.

### 2.4 EMI tag + preloader + lk
The preloader Makefile appends `output/obj/EMIGEN/MTK_Loader_Info.tag` (the DRAM settings table
that SP Flash Tool's download agent reads) to the preloader binary. The Orange Pi tree
does not contain this file, so generate it with MediaTek's emigen from the **CUSTGEN**
copy of the memory list (6 eMMC/DRAM parts – the same list the shipped `custom_emi.c` was
generated from):

```bash
cd /work/external
MTK_ROOT_OUT=/tmp/emigen perl mediatek/build/tools/emigen/MT6572/emigen.pl \
    hexing72_cwet_kk/CUSTGEN/custom/preloader/inc/custom_MemoryDevice.h \
    mediatek/build/tools/emigen/MT6572/MemoryDeviceList_MT6572.xls MT6572 hexing72_cwet_kk
# (mkdir -p /tmp/emigen/PRELOADER_OBJ /tmp/emigen/EMIGEN/inc first)
diff <(grep -v "last modified" /work/output/obj/PRELOADER_OBJ/custom_emi.c) \
     <(grep -v "last modified" /tmp/emigen/PRELOADER_OBJ/custom_emi.c)     # must be empty
cp -a /tmp/emigen/EMIGEN /work/output/obj/EMIGEN
```

Then build like the Orange Pi scripts:

```bash
export CROSS_COMPILE=/work/toolchain/arm-eabi-4.7/bin/arm-eabi- TOOLCHAIN_PREFIX=$CROSS_COMPILE
export TOOLCHAIN_PATH=/work/toolchain/arm-linux-androideabi-4.7/bin
export MTK_PROJECT=hexing72_cwet_kk TARGET_PRODUCT=hexing72_cwet_kk
export PATH=/work/toolchain/arm-eabi-4.7/bin:$TOOLCHAIN_PATH:/work/external/make:$PATH
(cd /work/uboot/preloader && ./sh.sh)
(cd /work/uboot/lk && ./sh.sh)
```

Results:
`output/obj/PRELOADER_OBJ/bin/preloader_hexing72_cwet_kk.bin` (EMI tag + signature at the end),
`output/obj/BOOTLOADER_OBJ/build-hexing72_cwet_kk/{lk.bin,logo.bin}`.
Flash layout files `MBR`, `EBR1` and `MT6572_Android_scatter.txt` come unchanged from
`external/system/hexing72_cwet_kk/`.

`scripts/build-bsp.sh [all|bootloader|kernel|flashfiles]` does all of section 2 and
writes to `output/bsp/`.

## 3. Root file system with Yocto (`scripts/build-yocto.sh`)

### 3.1 Layers (in `/yocto/layers` of the volume)

| Layer | Repository | Branch | Revision |
|-------|-----------|--------|----------|
| bitbake | git.openembedded.org/bitbake | 2.8 | 6b443060ee96a62efb94723c97f22b51c9b20507 |
| openembedded-core | git.openembedded.org/openembedded-core | scarthgap | f8a0c99b3a8130d2ce60ecdec01f0b6c4b79b305 |
| meta-openembedded (meta-oe, meta-python, meta-networking) | git.openembedded.org/meta-openembedded | scarthgap | 96c2c78e13ff1b954715ff3c6d26bddd50a02509 |
| meta-printserv | this project, `yocto/meta-printserv` (bind mount) | | |

(`scripts/yocto/fetch-layers.sh`: `git clone --branch <branch> <url>` + `git checkout <rev>`.)

### 3.2 Build
```bash
docker run --rm -it -v printserv-yocto:/yocto \
    -v "$PWD/yocto/meta-printserv":/yocto/layers/meta-printserv \
    printserv/yocto-builder bash
# inside:
export TEMPLATECONF=/yocto/layers/meta-printserv/conf/templates/default
source /yocto/layers/openembedded-core/oe-init-build-env /yocto/build
bitbake printserv-image
```

The template creates `conf/local.conf` (MACHINE `orangepi-3giot-b`, DISTRO
`printserv`, `rm_work`) and `conf/bblayers.conf`. Settings for parallelism are in
`conf/auto.conf` (the script writes `BB_NUMBER_THREADS = "3"`, `PARALLEL_MAKE = "-j 4"`
for a 4 GB Docker VM). Settings for the appliance can be put into
`output/yocto/printserv-site.conf` (copied to `conf/site.conf`):

```
PRINTSERV_HOSTNAME = "printserv"
PRINTSERV_ADMIN_USER = "admin"
# openssl passwd -6 'password'   – escape every $ as \$
PRINTSERV_ADMIN_PASSWORD_HASH = "\$6\$...\$..."
PRINTSERV_WIFI_SSID = "MyWiFi"
PRINTSERV_WIFI_PSK = "secret"
PRINTSERV_WIFI_COUNTRY = "DE"
```

First build: several hours (about 4000 tasks), about 50 GB in the volume. Later builds
reuse the sstate cache and take minutes.

Result: `/yocto/build/tmp/deploy/images/orangepi-3giot-b/printserv-image-orangepi-3giot-b.rootfs.ext4`
(+ `.tar.gz`, `.manifest`), copied to `output/yocto/images/printserv-rootfs.ext4`.

### 3.3 The layer `meta-printserv`

| File / recipe | Purpose |
|---------------|---------|
| `conf/machine/orangepi-3giot-b.conf` | Cortex-A7 hard-float NEON, `linux-dummy`, serial console ttyMT0 921600, ext4 image **without** the ext4 features the 3.4 kernel cannot mount (`metadata_csum`, `orphan_file`, `64bit`, …) |
| `conf/distro/printserv.conf` | sysvinit + eudev, glibc for kernel ≥ 3.2, PAM, zeroconf, wifi, ipk packages, no X11/systemd/bluetooth, host name |
| `recipes-bsp/mt6572-connectivity` | **WiFi NVRAM**: `mt6572-wifi-nvram` prepares `/data/nvram/APCFG/APRDEB/WIFI` before WiFi starts (factory file from the eMMC's Android data partition, mounted `ro,noload`; else `WIFI.default` + stable MAC from the eMMC CID; `WIFI_MAC` override). `WIFI.default` = `CFG_WIFI_Default.h` compiled with the BSP toolchain (`build-bsp.sh wifinvram`, 512 bytes, MAC at offset 4). Also:  WiFi firmware (`WIFI_RAM_CODE*`, `WMT_SOC.cfg`, ROM patches) + `wmt_loader`, `6620_launcher` from the Orange Pi repo (pinned by sha256), init script that powers up the combo chip and creates `wlan0` |
| `recipes-connectivity/printserv-network` | wpa_supplicant + udhcpc on wlan0, `printserv-wifi` tool, optional WiFi baked into the image |
| `recipes-connectivity/samba` (bbappend) | `smb.conf`: share all CUPS printers, guest + `print` account, SMB2+, no PAM restrictions; own init script that also starts `samba-bgqd` (Samba ≥ 4.16 starts it only on demand, so printers would not be shared after boot); patch: `SO_REUSEPORT` optional (Linux < 3.9 has none, smbd/nmbd panicked) |
| `recipes-connectivity/wsdd` | WS-Discovery daemon so Windows Explorer lists the server under "Network" |
| `recipes-printing/foo2zjs` | foo2zjs driver (HP LaserJet 1022 and many host-based printers), PPDs in `/usr/share/ppd/foo2zjs` |
| `recipes-printing/cups` (bbappend) | `cupsd.conf` (shared printers, remote admin for `lpadmin`, small logs), raw pass-through rule, SysV init script (CUPS 2.4 in scarthgap installs none) |
| `recipes-support/poppler` (bbappend) | Splash renderer without Boost (Boost is optional and its build needs more than 4 GB RAM) |
| `recipes-printing/printserv-manager` | web interface `printserv-web`, `printserv-printer-setup` (default queue, USB auto-detection, udev hotplug), `printserv-testpage` |
| `recipes-core/printserv-base` | `/etc/printserv/printserv.conf`, first boot (Samba account; optional root fs resize, off by default), zram swap, busybox ntpd, sudo rule for group `sudo`, sysctl |
| `recipes-core/base-files`, `busybox` (bbappends) | fstab (noatime), login banner/motd; ntpd + lsusb applets |
| `recipes-core/packagegroups/packagegroup-printserv.bb` | everything the server needs (CUPS, cups-filters, Ghostscript, foo2zjs, a monospace font for text jobs, Samba, wsdd, avahi + dbus, WiFi, sudo, …) |
| `recipes-core/images/printserv-image.bb` | the image: core-boot + `packagegroup-printserv` + Dropbear SSH, users via `extrausers`, 512 MB free space |

## 4. Release (`scripts/make-release.sh`)

```
sdcard/printserv-sd.img                 = printserv-rootfs.ext4
sp-flash-tool/sd-boot/                  preloader, MBR, EBR1, lk.bin, logo.bin,
                                        boot.img (= boot-sd.img), scatter with
                                        SYSTEM "is_download: false"
sp-flash-tool/emmc-boot/                same + boot.img (= boot-emmc.img),
                                        rootfs.img (= printserv-rootfs.ext4), original scatter
SHA256SUMS, versions, package list
test-results.log                        newest output/test log, if newer than the rootfs
```

Run the tests (section 5) before `make-release.sh`, so the release includes their log.

`scripts/configure-image.sh` edits an image with `debugfs` (no mount, no root rights):
WiFi network (PSK stored hashed), host name, admin password (SHA-512 crypt), SSH key,
Samba password.

## 5. Tests (`scripts/test-rootfs.sh`)

```bash
scripts/test-rootfs.sh        # ~10 min; log in output/test/ (make-release.sh copies it)
```

The root file system tarball is imported as a `linux/arm/v7` Docker image and run under
QEMU user emulation (the target binaries themselves, not a rebuild). The USB printer is
replaced by a *capture* CUPS backend on the real `HP_LaserJet_1022` queue (same PPD and
options), which stores the data stream that would go to the printer.

| Area | Checked (result of the final run: 52 passed + 7 SMB client/job checks passed, 1 skipped) |
|------|---------|
| System | console log level, deep idle handling (off with an unpatched kernel, kept with the printserv kernel), users (`admin` in sudo+lpadmin, `print`, root locked), sudo rule, Dropbear + sftp-server, Dropbear starts and listens on port 22, fstab, serial getty ttyMT0 921600, busybox ntpd/lsusb, WiFi firmware + helpers, WiFi NVRAM helper (default file + CID MAC, stable on re-run, factory import, factory file with empty MAC, `WIFI_MAC`, invalid MAC), wpa_supplicant/udhcpc, monospace font, all init scripts in runlevel 5, every Python module used by wsdd and printserv-manager |
| CUPS | config valid, started by the init script, default queue created by `printserv-printer-setup`, shared + default + `retry-job`, survives a CUPS restart |
| Printing | test page: PostScript → Ghostscript → foomatic-rip → `foo2zjs-wrapper -z1 … -p9` (A4) → PJL + ZjStream (`JZJZ`), 1 page; binary driver output (Windows HP driver case) typed `application/octet-stream` and passed **byte-identical**; plain text job rendered |
| Web interface | 401 without login, dashboard + `/api/status`, wrong password refused, cross-site POST refused, test page, cancel one job, cancel all, pause/resume, reset printer, restart CUPS, logs page |
| Samba (server) | `testparm`, first boot creates the `print` account, smbd + nmbd + samba-bgqd running, init script restart/status |
| Samba (client, second container with smbclient, SMB3) | printer listed anonymously, login `print`/`print`, wrong password refused, printing as `print` and as guest; the driver stream arrives at the printer unchanged, the text job is rendered by foo2zjs |
| wsdd | SKIP: QEMU user mode does not implement `setsockopt(IP_MULTICAST_ALL)` (Linux has it since 2.6.31); Python modules and `--help` checked |

Problems found by these tests and fixed in the image (details in ACTION_LOG.md): no CUPS
init script, Samba logins refused by PAM, no font for text jobs, printers not shared by
Samba until a client used spoolss (samba-bgqd), Samba init script without restart.

Also checked:
* `mkbootimg.py` output byte-identical to the vendor boot image; kernel command lines and
  the usblp driver verified in the decompressed kernels of `boot-sd.img` / `boot-emmc.img`.
* ext4 features of the image (only features Linux 3.4 supports), `e2fsck` clean.
* `configure-image.sh` on a test image (`e2fsck` clean, modes/owners correct).

**Limits of the emulator**: QEMU user mode runs the target programs on the *host's* modern
kernel, so it cannot find problems of programs with the old 3.4 kernel. The first boot on the
board found four (all fixed, details in ACTION_LOG.md):

| Problem on the board | Cause | Fix |
|------|------|------|
| SSH "Connection reset" | OpenSSH 9.6 pre-auth child aborts (SIGABRT) before KEXINIT on Linux 3.4 | Dropbear instead of OpenSSH |
| Samba not listening | `setsockopt(SO_REUSEPORT)` → ENOPROTOOPT (Linux < 3.9), fatal in Samba 4.19 | Samba patch |
| SD card CRC errors | UHS-I (1.8 V SDR104, 200 MHz) enabled for the SD slot | kernel patch 0002 (high speed) |
| ext4 free block counter garbage | online resize on 3.4 (+ SD errors) at first boot | no automatic resize, 512 MB free in the image |

Verified on the board so far: lk + kernel boot from eMMC, root fs from the SD card, WiFi (DHCP),
all services start, web interface, SSH (Dropbear), serial login on ttyMT0, no deep idle
messages, stable WiFi MAC (factory NVRAM file imported from the eMMC; its MAC was empty, so the
eMMC CID MAC is used – identical after two reboots).
USB printer on the board (full-size USB port, USB jumpers 3-5/4-6): detected as `usblp0`
(480 Mbit/s), CUPS USB backend finds it, test page printed on paper (CLI and web
interface), web interface: status, cancel job, reset printer (USB re-enumeration) verified.
Not yet tested on the hardware: printing from a real Windows PC over SMB.
