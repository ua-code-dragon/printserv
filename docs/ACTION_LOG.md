# printserv – action log

Chronological log of every action taken while building the printserv distribution.
Times are local (host clock). Newest entries at the bottom.

## 2026-12-04

### 14:40 – Project start
- Goal: a minimal Linux distribution that turns the board into a WiFi print server (USB printer
  HP LaserJet 1022, Windows sharing, SSH, web interface, SD card image).
- Target: Orange Pi 3G-IoT-B (MediaTek MT6572, 2x Cortex-A7, 512 MB DDR2, 4 GB eMMC,
  on-board MT6572 "CONSYS" WiFi/BT/GPS/FM combo, 1x USB2.0 (OTG controller), microSD).

### 14:41 – Host inspection
- Host: macOS 26.7, Apple M4 (arm64), 10 cores, 24 GB RAM, ~127 GB free disk.
- Docker Desktop 29.8.2 installed but not running; Homebrew, git, python3 present.
- No qemu / podman / colima on the host (not needed – everything runs in Docker).

### 14:42 – Research: board support package (BSP)
- MT6572 has **no Yocto BSP layer** and only very basic mainline support
  (UART/timer; no MMC/USB/WiFi in a released kernel). The only usable kernel is the
  vendor (MediaTek/Orange Pi) Android-derived **Linux 3.4.67**.
- Orange Pi publishes the BSP on GitHub (`orangepi-xunlong` organisation):
  - `OrangePi3G-iot_kernel`     – Linux 3.4.67 + MediaTek drivers, defconfig `3g-iot-B_linux_defconfig`
  - `OrangePi3G-iot_bootloader` – MediaTek `preloader` + `lk` (Little Kernel) bootloader
  - `OrangePi3G-iot_toolchain`  – prebuilt `arm-eabi-4.7` / `arm-linux-androideabi-4.7` (x86_64 Linux hosts)
  - `OrangePi3G-iot_external`   – MTK project config `hexing72_cwet_kk` (= board "3G-IoT-B"),
    `mkbootimg`, MTK `mkimage`, WiFi firmware, `wmt_loader` + `6620_launcher`, SP Flash Tool (Linux),
    eMMC scatter file and prebuilt `boot_sd.img` / `boot_emmc.img`
  - `OrangePi3G-iot_scripts`    – Orange Pi build scripts (read to learn the exact build commands)
- Findings from the scripts / prebuilt images:
  - Boot chain: BootROM → `preloader` → `lk` → `boot.img` (Android format, kernel only, no ramdisk).
    All of these live on the **eMMC** and are written with MediaTek SP Flash Tool. The SoC boot ROM
    cannot boot from microSD.
  - Kernel `zImage` is xz-compressed, wrapped with MTK `mkimage … KERNEL` (512-byte header), then
    `mkbootimg --kernel … --board 2016.07.04` (base 0x10000000, kernel @0x10008000, tags @0x10000100, page 2048).
  - The built-in kernel command line decides where the root fs is:
    - `boot_emmc.img`: `console=tty0 console=ttyMT3,921600n1 root=/dev/mmcblk0p4 rootwait=1 rw vmalloc=500M …`
    - `boot_sd.img`  : `console=tty0 console=ttyMT3,921600n1 root=/dev/mmcblk1 rootwait=1 rw vmalloc=500M …`
    → in SD-card mode the **whole microSD card is one ext4 filesystem** (no partition table).
  - Serial console: `ttyMT3`, **921600 baud** 8N1.
  - WiFi bring-up (vendor `rc.local`): `wmt_loader`; `mknod /dev/wmtWifi c 153 0`;
    `mknod /dev/stpwmt c 190 0`; `6620_launcher -p /system/etc/firmware &`; `echo 1 > /dev/wmtWifi`.
  - Kernel config has USB host via MTK OTG controller (`CONFIG_USB_MTK_HDRC_HCD=y`, `CONFIG_USB_MTK_OTG=y`)
    but `CONFIG_USB_PRINTER` is off (not required: CUPS talks to USB printers through libusb).
- Yocto: the `poky` repository stops at 5.2 "walnascar"; newer releases are composed from
  bitbake + openembedded-core + meta-openembedded directly. Chosen release: **5.0 "scarthgap" (LTS)**,
  the best-tested LTS whose glibc still supports a Linux 3.2+ kernel.

### 14:45 – Docker
- Started Docker Desktop (`open -a Docker`). Docker VM: 10 CPUs, **3.8 GB RAM**, 128 GB virtual disk.
- Verified amd64 emulation works (`docker run --platform linux/amd64 alpine uname -m` → `x86_64`).
- Note: 3.8 GB RAM is enough for the kernel build but too small for a parallel Yocto build
  (user will be asked to raise it to ≥ 12 GB).

### 14:47 – Project skeleton
- Created `docs/`, `docker/kernel-builder`, `docker/yocto-builder`, `scripts/`, `yocto/`, `output/`.

### 14:50 – Build containers
- `docker/kernel-builder/Dockerfile`: Ubuntu 14.04 **linux/amd64** (the vendor toolchain gcc 4.7
  is an x86_64 binary; runs under Rosetta). Built as `printserv/kernel-builder`.
- `docker/yocto-builder/Dockerfile`: Ubuntu 22.04 **native arm64** with the Yocto host packages.
  Built as `printserv/yocto-builder`.
- Sources live in Docker **volumes** (`printserv-bsp`, `printserv-yocto`), not in the macOS
  project folder: the Linux kernel tree needs a case-sensitive filesystem.

### 14:55 – BSP sources
- `scripts/bsp/fetch-bsp-sources.sh` clones the 5 Orange Pi repositories (depth 1) and pins the
  revisions listed in `output/bsp/bsp-source-revisions.txt`.
- First attempt in an amd64 `alpine` container was very slow (emulated git) → stopped it and
  cloned with the native arm64 `printserv/yocto-builder` container instead.
- Volume was owned by root → `chown 1000:1000 /work` with a throw-away container.

### 15:00 – Host tools replacing vendor i386 binaries
- Vendor `mkbootimg` / `mkimage` are 32-bit x86 binaries that do not run under Rosetta.
  Wrote `scripts/tools/mkbootimg.py` and `scripts/tools/mtk-mkimage.py` (Python 2/3).
- Verified: unpacking the vendor `boot_sd.img` and re-packing it with `mkbootimg.py` gives a
  **byte-identical** file.

### 15:05 – Yocto layer `meta-printserv` (written while the kernel builds)
- Machine `orangepi-3giot-b` (Cortex-A7 NEON/VFPv4 hard-float, kernel built outside Yocto →
  `linux-dummy`, `OLDEST_KERNEL = "3.2.0"` so glibc keeps support for the 3.4 vendor kernel).
- Distro `printserv` (sysvinit + eudev, ipk packages, PAM, zeroconf, wifi).
- Recipes: `foo2zjs` (HP LaserJet 1022 driver, Debian source 20200505), `mt6572-connectivity`
  (WiFi firmware + `wmt_loader` + `6620_launcher` from the Orange Pi repo, pinned by sha256),
  `wsdd` 0.9 (Windows network discovery), `printserv-network` (wpa_supplicant + udhcpc,
  `printserv-wifi` helper), CUPS/Samba configuration appends, `printserv-manager`
  (web interface, printer auto-setup, test page).

### 15:14 – Kernel build (`scripts/build-bsp.sh all`)
- First run failed: `docker run --platform linux/amd64 printserv/kernel-builder` tries to pull from
  Docker Hub (“pull access denied”) for a local image → removed `--platform` (Docker still runs
  the amd64 image, with a warning).
- Changes to the vendor config `3g-iot-B_linux_defconfig`: `CONFIG_USB_PRINTER=y`,
  `CONFIG_CMDLINE` with `root=/dev/mmcblk1` (SD) or `root=/dev/mmcblk0p4` (eMMC).
- Kernel 3.4.67 built (~5 min per variant); `boot-sd.img`, `boot-emmc.img` written.
- The run stopped before the bootloaders: `strings vmlinux | grep -m1` under `set -o pipefail`
  ends with SIGPIPE → fixed (write `strings` output to a file first).
- Checked the kernel config for what the user space needs: devtmpfs, inotify, signalfd, epoll,
  ext4 + ACL, cfg80211 + wireless extensions, MTK combo WiFi, MTK OTG USB host, zram – all on.

### 15:24 – Bootloaders (`scripts/build-bsp.sh bootloader`)
- lk and logo built without problems.
- Preloader: post-link step failed because `output/obj/EMIGEN/MTK_Loader_Info.tag` is missing
  (the Orange Pi tree ships the compiled EMI table but not this tag). SP Flash Tool needs the tag
  (DRAM settings for its download agent), so it must not be skipped.
- MediaTek's `emigen.pl` with the project's `custom_MemoryDevice.h` produced only 2 DRAM/eMMC
  records, the vendor's compiled `custom_emi.c` has 6 (several eMMC chips were used on the boards).
  The CUSTGEN copy of `custom_MemoryDevice.h` lists all 6 parts; generating from it gives a
  `custom_emi.c` identical to the shipped one → use it. Added step `emigen()` to
  `scripts/bsp/build-bsp-in-container.sh` (generates in a temp dir, verifies with `diff`).
- Result: `preloader_hexing72_cwet_kk.bin` (101868 bytes, EMI tag at offset 100452 followed by the
  PBP signature), `lk.bin`, `logo.bin` in `output/bsp/flash/`.

### 15:27 – Yocto layer completed
- `printserv-manager`: `printserv-printer-setup` (default HP LaserJet 1022 queue from the foo2zjs
  PPD, USB auto-detection with `lpinfo --device-id` / `--make-and-model`, udev hotplug rule),
  `printserv-testpage`, init scripts for the web interface (S90) and queue setup (S82).
- `printserv-base`: `/etc/printserv/printserv.conf`, first-boot script (resize2fs of the root
  device, Samba password of the `print` account), zram swap, busybox ntpd, sysctl,
  sudo rule `%sudo ALL=(ALL:ALL) ALL`.
- bbappends: base-files (fstab with noatime, motd, login banner), busybox (ntpd, lsusb).
- `packagegroup-printserv`, image `printserv-image` (OpenSSH, `extrausers`: `admin` in groups
  sudo+lpadmin with the password hash from local.conf, system user `print`).
- Machine: `EXTRA_IMAGECMD:ext4` disables `metadata_csum`, `metadata_csum_seed`, `orphan_file`,
  `64bit` – e2fsprogs 1.47 enables some of them by default and the 3.4 kernel cannot mount
  such a file system read-write.
- Samba: `netbios name` removed (follows the host name), `cups options = raw` removed – CUPS
  auto-detects the data: driver output (ZjStream) passes through via the raw rule, PostScript
  from generic Windows drivers is converted with foo2zjs. `/var/spool/samba` mode 1777.
- WiFi init: optional fixed MAC (`WIFI_MAC`), short DHCP wait when no network is configured.

### 15:31 – Yocto build scripts
- `scripts/yocto/fetch-layers.sh` (pinned revisions), `scripts/yocto/build-in-container.sh`,
  host wrapper `scripts/build-yocto.sh` (layer bind-mounted, results to `output/yocto/images`).
- Dry run `bitbake -n printserv-image`:
  - `wireless-tools` no longer exists in oe-core → removed (wpa_supplicant + iw are enough).
  - `python3-typing` does not exist (typing is in python3-core) → fixed the RDEPENDS of wsdd;
    checked every imported module of wsdd / printserv-manager against
    `python3-manifest.json` and added `python3-crypt`, `-html`, `-io`, `-math`.
  - Then: 4049 tasks, no errors.
- Docker VM has 3.9 GB RAM (host 24 GB): build started with `BB_NUMBER_THREADS=3`,
  `PARALLEL_MAKE=-j4` (memory use observed ~2.2 GB + 0.4 GB swap, CPU ~800 %).

### 15:35 – Release, configuration and test tooling (while Yocto builds)
- Verified with the vendor MBR: eMMC partition 4 starts at 0x1400000 + 0x3740000 = 0x4b40000
  = SYSTEM → `root=/dev/mmcblk0p4` is right for the eMMC variant.
- `scripts/make-release.sh`: SD card image + two SP Flash Tool packages (SD boot: scatter with
  `SYSTEM is_download: false`; eMMC boot: original scatter + rootfs.img). Optional copy of the
  vendor's SP Flash Tool for Linux (`WITH_FLASHTOOL=1`).
- `scripts/configure-image.sh` + `scripts/tools/configure-image.py` (debugfs, no mount):
  WiFi (hashed PSK), host name, admin password, SSH key, Samba password. Tested on a scratch
  ext4 image: files, modes and owners correct, `e2fsck -fn` clean.
  (macOS bash 3.2: empty array + `set -u` → guarded.)
- `scripts/test-rootfs.sh` + `scripts/test/rootfs-tests.sh`: run the rootfs in an ARMv7
  container (checked: `docker run --platform linux/arm/v7` works through QEMU).
- Documentation: `README.md`, `docs/FLASHING.md`, `docs/USER_GUIDE.md`, `docs/BUILD_GUIDE.md`.

### 15:50 – Kernel check, build restart
- Decompressed the kernels inside `boot-sd.img` / `boot-emmc.img` (xz payload after the MTK
  header): built-in command lines end in `root=/dev/mmcblk1` / `root=/dev/mmcblk0p4`, the
  `usblp` driver is present, size matches the vendor kernels (11.98 vs 12.00 MB).
- Two fixes that have to be in before Samba/CUPS are compiled (rm_work would force a full
  recompile later), so the running build was interrupted (Ctrl-C to bitbake; finished tasks
  stay in the sstate cache) and restarted:
  - `USE_VT = "0"` in the machine config – no getty on the non-existent tty1.
  - `dbus` added to the image – avahi-daemon (and CUPS' DNS-SD announcements) need the
    system bus.

### 16:10 – Yocto build: boost killed by the OOM killer
- The build stopped after 2389 of 4049 tasks: `boost` do_compile, `cc1plus: Killed signal`
  (out of memory in the 3.9 GB Docker VM while compiling Boost.Log).
- Boost is only needed by poppler's Splash renderer (`-DENABLE_BOOST=ON`), where it is optional.
  Added `recipes-support/poppler/poppler_%.bbappend`: Splash stays on (cups-filters renders PDF
  jobs with it), Boost off. Dry run: no boost tasks any more (3979 tasks, 2330 already done).
- Build resumed with the same settings.

### 16:29 – Image built
- All 3979 tasks done (~17 min after the restart). Image: `printserv-rootfs.ext4` 461 MB
  (incl. 128 MB free), `printserv-rootfs.tar.gz` 101 MB, 351 packages.
- The copy step failed: without poky's `TCLIBCAPPEND = ""` the build dir is `tmp-glibc`
  → `build-in-container.sh` now finds `tmp*/deploy/images/...`.
- Warnings cleaned up: wsdd now fetched with git (tag v0.9 = e9325b5c…) instead of a GitHub
  archive; vendor WiFi helpers: `INSANE_SKIP += "32bit-time"` (prebuilt 2016 binaries; this
  QA check reads the recipe-level variable, not `INSANE_SKIP:${PN}`). Rebuild: no warnings.
- Checks of the image (debugfs, no mount):
  - ext4 features: `has_journal ext_attr resize_inode dir_index filetype extent flex_bg
    sparse_super large_file huge_file dir_nlink extra_isize` – all supported by Linux 3.4.
  - inittab: only `ttyrun ttyMT3 … start_getty 921600 ttyMT3` (no tty1 getty).
  - Boot order rc5.d: networking, dbus, firstboot, zram, mt6572-wifi, printserv-network, sshd,
    samba, syslog, avahi, ntpd, printserv-printers, wsdd, printserv-web.
  - **CUPS had no start script**: CUPS 2.4 in scarthgap installs no SysV init script (only the
    volatiles file). Added `cups.init` to the cups bbappend (S19, before Samba). Rebuilding.

### 16:40 – First test run in the ARMv7 container (32 passed, 6 failed)
Findings, each checked in an interactive test container:
- **Test setup errors** (not image bugs): a `file:` device URI takes a special path in cupsd and
  is not representative; `/var/volatile/tmp` was created 0755 by the test (on the device it is
  1777 on tmpfs) → Ghostscript (running as `lp`) could not create its temp file. Under QEMU
  binfmt `argv[0]` of every process is `/usr/bin/qemu-arm`, so `pidof` finds nothing.
  BusyBox `grep -c` does not count matches in binary data.
  → Test reworked: the real `HP_LaserJet_1022` queue gets a *capture* CUPS backend instead of
  the USB device (same PPD/options), processes are found via `/proc/*/comm`.
- Verified manually: test page → `universal` → Ghostscript → `foomatic-rip` →
  `foo2zjs-wrapper -z1 … -p9` (A4) → 94 KB PJL + ZjStream (`JZJZ`), 1 page, ~3 s.
  A binary ZjStream sent with `lp` is typed `application/octet-stream` and reaches the
  backend byte-identical (= the Windows HP driver case).
- **Image bug 1 – SMB logins impossible**: `obey pam restrictions = yes` but there is no
  `/etc/pam.d/samba` → PAM service `other` = `pam_deny` → `NT_STATUS_LOGON_FAILURE` for every
  user. Fixed: `obey pam restrictions = no` (Samba checks its own password database).
  Verified with smbclient (SMB3) from a second container: login as `print`, guest printing.
- **Image bug 2 – plain text jobs printed nothing**: `cfFilterTextToPDF: No usable font` – the
  image had no TrueType font (Ghostscript's built-in URW fonts cover PostScript/PDF only).
  Fixed: `ttf-dejavu-sans-mono` + `fontconfig-utils` in the image.
- wsdd: `setsockopt(IP_MULTICAST_ALL)` → ENOPROTOOPT is a QEMU user-mode limitation
  (Linux supports the option since 2.6.31) → reported as SKIP in the emulator.
- Image rebuilt (3998 tasks, 59 re-run).
- New test layout: `scripts/test-rootfs.sh` starts the rootfs container on its own Docker
  network, runs `scripts/test/rootfs-tests.sh` inside, then `scripts/test/smb-client-test.sh`
  (Ubuntu + smbclient, like a Windows client) in a second container, then checks that the
  SMB job reached the printer backend unchanged.

### 17:08 – Release assembled
- `scripts/make-release.sh` → `output/release/printserv-1.0/`. The scatter check failed first:
  `diff` returns 1 when files differ and `set -o pipefail` turned that into a failure → fixed.
  The SD-boot scatter differs from the vendor one in exactly one line (SYSTEM `is_download: false`).

### 17:10 – Second test run (39 passed, 3 failed, 1 skipped + SMB client tests failed)
- "restart print service" (web) broke CUPS in the emulator: my first `cups.init` found cupsd
  with `start-stop-daemon -x` / `pidof`, which match `/usr/bin/qemu-arm` under QEMU → the old
  cupsd was not stopped, a second one was started, the queue was gone, so Samba had no printer
  to share (all SMB client failures). On real hardware these tools work, but the script now uses
  cupsd's own PID file (`/var/run/cups/cupsd.pid`) – works everywhere. Checked in the CUPS
  2.4.11 source: `cupsdStopServer()` → `cupsdCleanDirty()` saves printers.conf on SIGTERM;
  verified: queue survives a restart, `ErrorPolicy retry-job` stored.
- Renderer/A4 and raw-type checks failed only because the image logs at `warn` (the checks read
  info/debug lines). Manually verified both again (`-p9` = A4, `application/octet-stream`,
  byte-identical). The test now switches CUPS to `LogLevel debug`.
- Final SMB check now looks only at jobs that arrived during the SMB client test and also
  expects the guest text job to be rendered by foo2zjs.
- Image rebuilt with the new `cups.init`.

### 17:20 – Third test run: rootfs 42/42 (+1 skip), but Samba shared no printer
- `smbclient -L` from the client container listed only `print$` and `IPC$`; printing gave
  `NT_STATUS_BAD_NETWORK_NAME`. Reproduced: after `samba start` only smbd and nmbd run.
- Samba 4.19 source: `samba-bgqd` (reads the printer list from CUPS into printer_list.tdb and
  tells smbd) is started only by `rpcd_spoolss`, i.e. on demand when a client uses the spoolss
  RPC service. So after boot no printer is shared until something triggers spoolss (that is why
  a second listing in an earlier manual test suddenly showed the printers).
- The upstream SysV script also cannot restart (no `restart`) and its `killproc` uses
  `ps -e`, which busybox ps does not support.
- Fix: own `samba.init` (start/stop/restart/reload/status via the PID files in /run) that also
  starts `samba-bgqd` (it guards itself with a PID file, a later on-demand start backs off);
  runlevels 2–5 after CUPS. `printcap cache time = 60`. `printserv-printer-setup` sends
  SIGHUP to samba-bgqd after creating a queue, so a new printer is shared immediately.
- Image rebuilt; test extended (samba-bgqd running, `samba restart` + `status`).

### 17:30 – Final test run: all passed
- `scripts/test-rootfs.sh` (log copied to the release as `test-results.log`):
  rootfs container 43 passed, 0 failed, 1 skipped (wsdd multicast under QEMU);
  SMB client container (smbclient 4.15, SMB3): printer listed anonymously, login print/print,
  wrong password refused, printing as `print` and as guest – 5/5; the driver stream arrived at
  the printer backend byte-identical, the guest text job was rendered by foo2zjs.
- `scripts/make-release.sh` re-run with the final image (`output/release/printserv-1.0/`).
  Final SD image checked again: ext4 features OK, `e2fsck -fn` clean, boot order
  networking → dbus → firstboot → zram → WiFi → network → sshd → cups (S19) → samba (S20)
  → syslog → avahi → ntpd → printer setup → wsdd → web.
- Docs updated: BUILD_GUIDE (layer table, test section with results), USER_GUIDE
  (troubleshooting for the first start on the hardware), README (test script).

### Not verified (needs the hardware)
- Booting the built kernel/bootloaders (built from the vendor sources the same way as the
  Orange Pi scripts; command lines and drivers checked in the binaries).
- WiFi chip bring-up with the vendor firmware/helpers, the USB OTG host port, printing on paper.

### 18:50 – First boot on the board: console flooded with deep idle messages
- Report from the hardware (serial console): the kernel boots, but after boot the UART shows
  every few 10–300 ms: `[SPM] Deep Idle with cpu_pdn=1 …`, `[WDT] suspend/resume(1)`,
  `[SPM] WDT with cpu_pdn=0 …`, `deepidle VER = v16-24 …`, `PCM_EVENT_REG_STA …`,
  `CPU WAKE UP BY: GPT`, `timer_left=…`, a GPT register dump.
- Source (vendor tree `external/mediatek/platform/mt6572/kernel`):
  `core/mt_idle.c` `dpidle_handler()` prints the wake-up result, timers and registers after
  every deep idle (`#if 1` debug code, plain printk = level 4); `core/mt_spm_pcm.c`
  `spm_init_pcm()` prints "<scenario> with cpu_pdn=…" with `spm_crit2` (KERN_CRIT) for the
  deep idle and SPM-WDT scenarios; `drivers/wdt/mtk_wdt.c` prints `[WDT] suspend/resume`.
  Console: `CONFIG_DEFAULT_MESSAGE_LOGLEVEL=4`, console log level 7 → all of it goes to the
  UART, synchronously from the idle path. Runtime control exists: `/sys/power/dpidle_state`.
- Fix 1 – kernel: `scripts/bsp/patches/0001-mt6572-quiet-deep-idle-debug-output.patch`
  (new flag `dpidle_log`, default 0; `echo log 1 > /sys/power/dpidle_state` turns the output
  on; `cat` shows `dpidle_log=`). `build-bsp-in-container.sh` applies `scripts/bsp/patches/*`
  in `prepare()` (skips already applied patches). Kernel rebuilt (#6); checked in the
  decompressed kernels: patch strings present, command lines unchanged, usblp present.
  Deep idle (power saving) stays enabled with this kernel.
- Fix 2 – root file system (also helps with an unpatched kernel): `kernel.printk = 4 4 1 7`
  (console shows only errors, everything stays in dmesg); `printserv-sysctl` (rcS S30)
  handles `DEEP_IDLE=auto|on|off` from printserv.conf – auto: keep deep idle if the kernel
  shows `dpidle_log=`, otherwise switch it off. Tested with fake dpidle_state files.
- Immediate workaround on a running board: `echo 0 | sudo tee /sys/power/dpidle_state`,
  `sudo dmesg -n 4`.
- Docs: FLASHING 4a (update only boot.img with SP Flash Tool), USER_GUIDE (console, deep
  idle, troubleshooting row), BUILD_GUIDE (vendor patches).
- Test run: rootfs 46 passed (3 new: console log level, deep idle off/kept), 1 skipped (wsdd
  under QEMU); SMB client and job checks all passed.
- Release refreshed (`output/release/printserv-1.0/`): boot.img with kernel #6 in both SP Flash
  Tool packages, new SD image (`e2fsck` clean). To update a board already flashed with release
  1.0: flash only BOOTIMG (FLASHING.md 4a) and write the new SD card image.

### 19:30 – Board console still flooded; direct access to the serial console
- User: console still flooded; access granted to `/dev/cu.usbserial-B001XJCJ`, 921600 baud.
- New tool `scripts/tools/serial-console.py` (Python stdlib, macOS IOSSIOSPEED ioctl for 921600;
  `read`, `send`, `log`, `--quiet` hides the deep idle lines). No software installed.
- Checked in the vendor source first: MTK printk honours the console log level
  (`msg_log_level < console_loglevel`), `/sys/power/dpidle_state` is registered, `CONFIG_LBDAF=y`
  (ext4 huge_file is fine).
- On the board (uptime 248 s): deep idle lines still printed → not the patched kernel #6 (which
  cannot print them by default). Enter → no login prompt. Other output shows process
  `126:ipod` / `[libipod]` (MediaTek Android IPO / power-off-charging daemon) → the board runs
  the **factory Android** system from the eMMC, i.e. the printserv boot.img is not in BOOTIMG.
- Capturing the boot log from the next power-on (lk + kernel version, boot mode) to
  `output/board/boot-*.log`.

### 19:35 – Boot log captured after a power cycle (output/board/boot-20261204-193234.log)
- lk loads BOOTIMG, then: `Linux version 3.4.67 (pmm@pmm) (gcc version 4.7) #1 … Tue Jun 26
  2018` = **factory kernel**; command line `console=ttyMT0,921600n1 root=/dev/ram …
  lcm=1-st7701_fwvga_dsi_vdo_boe` (Android with ramdisk); `boot_mode=8` (MediaTek
  power-off-charging mode → `ipod` daemon). eMMC partitions: p4 = 1 GB at sector 113152,
  p5–p7 follow = factory Android layout, not the Orange Pi MBR/EBR1 (p4 = 3.5 GB).
  → **The eMMC was never written**: neither partition table nor boot.img.
- Cause: with a different partition layout SP Flash Tool's "Download Only" refuses to write
  (PMT changed). My FLASHING.md said "Download Only" → wrong for the first install. Fixed:
  first install = **Firmware Upgrade** (backs up/restores NVRAM, rewrites the partition table);
  later updates = Download Only; check for the green "Download OK" and for
  `Linux version … (builder@…)` on the console.
- Second finding: MT6572 has only **2 UARTs** (`UART_NR 2` → ttyMT0, ttyMT1); lk and the
  factory kernel use ttyMT0 = the debug UART. The getty on ttyMT3 points to a non-existent port:
  after flashing there would have been no login prompt on the serial console. (The kernel
  console itself would have worked: `adjust_kernel_cmd_line_setting_for_console()` in MTK's
  uart.c rewrites `console=ttyMT3` from CONFIG_CMDLINE to lk's console port ttyMT0.)
  (The MT6572 kernel ignores console=/root= from lk – `cmdline_filter()` in mt_devs.c – so
  the built-in CONFIG_CMDLINE decides.) Fixed: `console=ttyMT0,921600n1` (console=tty0
  dropped, no VT), `SERIAL_CONSOLES = "921600;ttyMT0"`.
- Boot mode: Orange Pi's lk (= the printserv lk) sets NORMAL_BOOT when a charger/power supply
  is detected (`mt_kernel_power_off_charging.c`); the factory lk boots power-off-charging mode.
- Kernel and root file system rebuilt.
- Kernel #8 checked (decompressed): `console=ttyMT0,921600n1 rootwait=1 rw … root=/dev/mmcblk1`
  (emmc variant: `root=/dev/mmcblk0p4`), quiet deep idle patch present. Rootfs inittab:
  `ttyrun ttyMT0 /bin/start_getty 921600 ttyMT0 vt102`.
- Test run: rootfs 46 passed (incl. getty on ttyMT0), 1 skipped; SMB client/job checks passed.
- Release refreshed: kernel #8 (console ttyMT0, quiet deep idle) in both SP Flash Tool
  packages, SD image with the ttyMT0 getty; release README.txt now says "Firmware Upgrade"
  for the first install.
- Next on the board: SP Flash Tool, `sp-flash-tool/sd-boot/` scatter, mode **Firmware
  Upgrade**, wait for "Download OK"; write the new SD image; power on and check the console
  for `Linux version 3.4.67 (builder@…) #8` and the `printserv login:` prompt.

### 20:00 – After "Flashed, powered on": still the factory Android
- Console at 8–79 s uptime: `ipod` / `[libipod] show charging animation` – factory Android in
  power-off-charging mode, no reboot within 60 s (`output/board/boot-20261204-200015.log`).
  → BOOTIMG still holds the factory kernel; the flash did not take effect.
- Capturing a fresh power-on (5 min) to read the kernel version and partition table again;
  asked the user for the SP Flash Tool result (mode, message, "Download OK").

### 20:10 – User asked how to flash with SP Flash Tool on macOS
- SP Flash Tool has no macOS version (Windows and Linux x86-64 only); on Apple Silicon even
  VMs are impractical (x86-only MediaTek USB driver, ~2 s download window).
- Checked mtkclient (open source, runs on macOS): lists MT6572 (legacy DA); macOS install needs
  Homebrew Python ≥ 3.10, libusb, macFUSE, capstone from source; README says nothing about
  MBR/EBR partition tables or preloader writes → documented as experimental only.
- Compared the factory eMMC layout (lk `[PART]` lines in the boot log) with the printserv
  scatter: identical up to 0x4B40000 (PRELOADER, MBR, EBR1, NVRAM, UBOOT 0x3120000,
  BOOTIMG 0x3180000, LOGO 0x3E40000, EXPDB); only the factory ANDSYSIMG/CACHE/USER area differs
  (unused for SD boot). → For SD boot only UBOOT (lk) and BOOTIMG (kernel) must change.
- Captures at 20:00–20:06: still the factory Android (no power cycle in the window).
- FLASHING.md section 3 rewritten: where the tool runs, table of file → partition → address,
  numbered Windows steps, Linux steps, macOS option (experimental), checks after flashing.

### 20:25 – Flashing from macOS with mtkclient (prepared)
- User: only a Mac available → mtkclient. Source of mtkclient checked (pinned main
  f591dcffa906…, 2026-11-25): `wo/ro <offset> <length> <file>` (byte offsets; numbers parsed
  decimal-first → always `0x…`), `--parttype user` given explicitly, legacy DA write pads to
  512 bytes, no built-in verify → read back with `ro`; macFUSE only for the `fs` feature.
- `scripts/tools/install-mtkclient-macos.sh` (for the user to run: brew python@3.11 libusb cmake,
  clone into tools/mtkclient, venv, requirements).
- `scripts/tools/mtk-flash-sdboot.sh`: `--backup-only` (read-only: eMMC 0x1400000–0x3780000 →
  backup + signature check MBR/EBR1 55AA, UBOOT `LK` header, BOOTIMG `ANDROID!`), default
  (backup, check, confirmation, one `wo` of lk.bin+boot.img padded to 0x660000 at 0x3120000,
  read back + cmp), `--restore BACKUP`. Only UBOOT+BOOTIMG are written: same addresses in the
  factory and the printserv layout, preloader/partition table/NVRAM untouched.
- Checked: release lk.bin has the MTK part header (magic 0x58881688, name LK) that the
  preloader expects; offline test with a synthetic backup: correct backup accepted, damaged one
  rejected, restore slice == region image.
- FLASHING.md 3.4 rewritten for this procedure.

### 20:15 – mtkclient: first read-only attempts
- User's install: `~/repo/printserv/mtkclient` (rev f591dcf, Python 3.15 venv `mtk_venv`) – the
  flash script now prefers this path. Local source checked: MT6572 = `damode LEGACY`; DA entries
  for hwcode 0x6572 in `MTK_DA_V5.bin` and `MTK_AllInOne_DA_mt6590.bin`; legacy
  `partitiontype_and_size()`: parttype None/"user" → eMMC user area.
- **Address fix**: mtkclient `ro/wo` take byte offsets in the eMMC user area; scatter addresses are
  "linear" (they include the 0x1400000 preloader region). Proof: factory kernel `mmcblk0p4` starts at
  sector 113152 = 0x3740000 = linear 0x4B40000 − 0x1400000; "MBR logical address is 0".
  → UBOOT = 0x1D20000, BOOTIMG = 0x1D80000, backup = 0x0 + 0x2380000.
- Attempt 1 (libusb): preloader seen, "Handshake failed after retries" (macOS CDC-ACM driver owns
  the preloader's serial interface); the board then booted Android – nothing read or written.
- Attempt 2 (`--serialport DETECT`): mtkclient picked the **FTDI debug-UART adapter**
  (0x403:0x6001 is in its default id table) – stopped immediately, nothing sent to the eMMC.
- Fix: `scripts/tools/mtk-run.py` runs mtk.py with only MediaTek ids (0x0E8D) in the table
  (in memory; mtkclient unchanged); tested: DETECT now ignores the debug adapter.
  Flash script: `MTK_OPTS` (default `--serialport DETECT` on macOS).
- User question: the SD card may stay inserted (mtkclient only accesses the eMMC).
- Attempt 3 (filtered DETECT): `Detected 0xe8d:0x2000 device at: /dev/cu.usbmodem1200`,
  "Handshake successful", then "Sync error" (echo of GET_HW_CODE 0xFD failed twice) – nothing
  read or written. Serial path in mtkclient: no flush of stale input after the handshake (the
  libusb path has one), single-byte replies read with a 20 ms timeout.
  → `mtk-run.py` also patches (in memory, serial mode only): flush + log stale bytes after the
  handshake, echo timeout 0.5 s. Attempt 4 started.
- Attempt 4: mtkclient attached to the leftover `/dev/cu.usbmodem1200` of attempt 3; when the
  board was unplugged it kept it "connected" and spun at 100 % CPU without detecting the next
  connection. → wrapper closes a vanished port and detects again.
- Attempt 5: preloader port detected, then gone before a handshake. The UART log of the preloader
  (recorded in parallel) shows why: `[TOOL] Enumeration(End): OK 513ms`, then five rounds
  `[TOOL] sync time …` / `[USBDL] start cmd handshake timeout (300ms)` / `ignore N bytes garbage
  data` until ~1.95 s, then boot. Preloader source (`src/core/handshake_usb.c` usb_listen,
  `download.c` usbdl_check_start_command): while DTR is set it sends "READY" every 20 ms; the
  first 0xA0 only enters the download handler (no answer); then A0 0A 50 05, each answered with
  the inverse, a wrong byte with byte+1 (restart), 300 ms timeout. mtkclient's serial handshake
  reads stale "READY" bytes as answers and gets out of step.
  → wrapper: own handshake for serial mode (0xA0, flush READY, A0 0A 50 05 with checked answers,
  retries); tested against a simulated preloader on a pty (synced on the first attempt, also
  with a late partial READY). Attempt 6 started.
- Attempt 6: own handshake ran inside the preloader window but failed with
  `_reset_input_buffer_org() missing 1 required positional argument` – mtkclient's seriallib
  replaces pyserial's `device._reset_input_buffer` with an unbound function. Fixed (flush with
  `termios.tcflush` + drain `in_waiting`); the pty simulation now applies mtkclient's patch too
  and reproduces the board error with the old code; the new handshake syncs. Attempt 7 started.
- Attempt 7: **handshake OK** – target config read: SBC/SLA/DAA disabled ("Device is
  unprotected", preloader mode), legacy DA stage 1 uploaded from MTK_AllInOne_DA_mt6590.bin,
  "Got loader sync", NAND/eMMC info read; then "Didn't receive Stage2 dram info". mtkclient has
  no MT6572 branch in `set_stage2_config()` and the serial read gives up after 0.25 s.
  The DA then answers 0 (no DRAM config) or 0xBC3 + DRAM id (needs EMI settings from a preloader
  file). → wrapper: serial reads without explicit timeout wait up to 2 s; flash script passes
  `--preloader` = our preloader (mtkclient's parser extracts EMI v11, 1008 bytes, the 6 records
  with the factory eMMC ids). Checked: for ro/wo the preloader file is only read into memory
  (it is sent to RAM only by the `plstage` command). Attempt 8 started.
- Attempt 8: **first successful eMMC read.** DA stage 2 connected (DRAM 512 MB; eMMC user area
  0xE9000000, boot1/boot2 1 MB, CID 4a5330301501004e… = Samsung "NJS00M", one of the 6 EMI
  records), 36 MB read at ~2 MB/s. The backup check **rejected** it: offset 0 is not the MBR.
  Signature search in the dump: 0x0 = preloader (GFH FILE_INFO at 0x808, MTK_BLOADER_INFO at
  0x19064), 0x1400000 = MBR (extended partition at sector 1024), 0x1480000 = EBR1. → mtkclient's
  user-area offsets (legacy DA) **are the scatter linear addresses** (the user area starts with
  the 20 MB preloader region; the kernel's partition sectors are relative to the MBR). My
  "linear − 0x1400000" change was wrong; reverted to UBOOT 0x3120000, backup 0x1400000 +
  0x2380000. The check did its job – nothing was written. The dump is kept as an extra backup
  (`emmc-linear-0x0-0x2380000-preloader-mbr-nvram.bin`, preloader region + MBR/EBR1 + NVRAM).
- Attempt 9: **backup verified** (`output/board/mtk-20261204-204322/emmc-0x1400000-0x3780000.bin`,
  sha256 47907e44…): MBR 55AA (factory entries, p4 = 2097152 sectors), EBR1 55AA, UBOOT = factory
  lk with MTK `LK` header, size 0x4234C = 271180 bytes (as lk printed in the boot log), BOOTIMG =
  factory `ANDROID!` image. Addresses confirmed on the hardware.
- Flash script: new `--write BACKUP` mode (re-checks an existing backup, builds the lk+boot.img
  region image, asks, writes, reads back and compares) – saves one connection cycle.
- Waiting for the user's go-ahead before the first write.
- 20:46 **Write done** (user's go-ahead): `wo 0x3120000 0x660000` = printserv lk.bin (padded to
  0x60000) + boot.img (padded to 0x600000), after a re-check of the backup. Preloader, MBR/EBR1,
  NVRAM untouched. Verify (read back + cmp) waiting for the next connection.
- 20:46 **Verified**: read back 0x3120000 + 0x660000 → identical to the written image (sha256
  900bb1f0…, = the region image built and checked offline). Flash via mtkclient on macOS
  complete. Next: boot test with the printserv SD card (serial console recorded).

### 20:47 – First printserv boot on the hardware
- Console (`output/board/printserv-boot-20261204-204714.log`; the first seconds partly in the
  previous recorder's file – two recorders briefly read the port at the same time):
  our lk loads BOOTIMG (`Magic: ANDROID`, kernel 0x39ad90, no ramdisk) →
  `Linux version 3.4.67 (builder@f44d6b980149) … #7` (SD variant) with
  `console=ttyMT0,921600n1 rootwait=1 rw … root=/dev/mmcblk1` → root fs from the SD card →
  `INIT: Entering runlevel: 5` → firstboot (resize, SMB account `print`) → zram → **WiFi:
  `mt6572-wifi: wlan0 is up`, DHCP lease 192.168.0.203** → sshd (host keys generated) → cupsd →
  Samba → syslog → avahi → ntpd → print queues → wsdd → printserv-web → login banner →
  **`printserv login:`** on ttyMT0. **No deep idle messages** (0 lines).
- **Problem: SD card errors.** msdc1 logs CRC errors and re-tuning continuously (`XXX CMD<25>
  Error<-5>`, `TUNE WRITE`, `sfreq 200000000`), still at 67 s; 320+ lines. Cause: the board's
  compiled kernel customization (`output/obj/CUSTGEN/custom/kernel/core/board.c`, copy of
  `external/hexing72_cwet_kk/CUSTGEN/...`) sets `MSDC_SDCARD_FLAG = … MSDC_HIGHSPEED |
  MSDC_UHS1 | MSDC_DDR` → UHS-I cards are switched to 1.8 V SDR104 (200 MHz).
  Fix: `scripts/bsp/patches/0002-sdcard-no-uhs.patch` (SD slot: high speed only, 3.3 V,
  50 MHz); `apply_patches` now also refreshes the copies in `output/obj` of patched files under
  `hexing72_cwet_kk/`. Kernel rebuilt.
- Remote checks from the Mac (ping, ports) failed: macOS showed a pop-up (presumably the
  "Local Network" permission for this app) – waiting for the user.
- Serial login with the default `admin` password: "Login incorrect" (the user probably set an
  own password with configure-image) – one attempt only, no guessing.

### 20:55 – Diagnosis on the running board (serial login with the user's password)
- Web interface works (user). Ports: 22, 80, 631 listening; **445/139 not** (Samba down);
  wsdd 3702/udp + 5357/tcp and avahi 5353/udp OK.
- **SSH "Connection reset"**: kernel log `sig 6 to [sshd]` for every connection. Debug sshd on
  port 2222 (`sshd -ddd`) + local `ssh`: the pre-auth child dies after `list_hostkey_types`,
  before "SSH2_MSG_KEXINIT sent" (= arc4random_buf for the KEXINIT cookie / packet padding).
  Ruled out with temporary changes (tmpfs, gone after reboot): `/dev/random` + `/dev/urandom`
  in the chroot (with /run remounted `dev` – it is `nodev`), `/proc` in the chroot (glibc
  closefrom fallback), syscall numbering (kernel table ends at 377 → 384 getrandom = ENOSYS).
  glibc 2.39 source read: arc4random falls back to /dev/random poll + /dev/urandom; closefrom
  aborts without /proc. The abort message is not visible (child stderr), the exact cause is not
  determined. **Decision: Dropbear instead of OpenSSH** (`ssh-server-dropbear`, no privsep
  chroot, /dev/urandom fallback) + `openssh-sftp-server` for scp/sftp.
- **Samba**: `log.smbd`: `smbd_open_one_socket: open_socket_in failed: Protocol not available`
  ×4 → `PANIC: open_sockets_smbd() failed`. Samba 4.19 `source3/lib/util_sock.c`
  `open_socket_in()` treats a failing `setsockopt(SO_REUSEPORT)` as fatal; SO_REUSEPORT exists
  since Linux 3.9 (ENOPROTOOPT on 3.4). nmbd uses the same function. Patch
  `recipes-connectivity/samba/files/0001-open_socket_in-SO_REUSEPORT-is-optional.patch`.
  (The QEMU container tests could not see this: QEMU user mode uses the host's modern kernel.)
- **Root file system**: `stat -f /`: 14 308 843 blocks total but 472 460 487 763 free (garbage in
  the upper 32 bits) after the first-boot **online resize** (450 MB → 14.6 GB, 1 KiB blocks, on
  kernel 3.4, during the SD UHS errors). → no automatic online resize any more; image with 512 MB
  free space and 4 KiB blocks instead; the SD card has to be rewritten anyway.

### 21:10 – Fixes built and tested
- Kernel #10 (SD variant #9) with `0002-sdcard-no-uhs.patch`; `board.o` recompiled from the
  refreshed `output/obj/CUSTGEN` copy.
- Image: Dropbear (`ssh-server-dropbear`) + `openssh-sftp-server`; Samba patch
  `0001-open_socket_in-SO_REUSEPORT-is-optional.patch` (applied in do_patch); ext4 with
  `-b 4096 -i 8192`, `IMAGE_ROOTFS_EXTRA_SPACE = 512 MB` → 864 MB image, 565 MB free, e2fsck clean;
  first-boot resize only with `FIRSTBOOT_RESIZE=yes` (default no).
- Tests: rootfs 47 passed (new: Dropbear running + host key + port 22), 1 skipped (wsdd/QEMU);
  SMB client + job checks passed.
- Release refreshed (boot.img sha256 9152757e…, printserv-sd.img 51f37d4f…).
- Docs: README (Dropbear), FLASHING (image size, no auto-resize), BUILD_GUIDE (patch 0002,
  Samba patch, table of the four problems found on the hardware, emulator limits).
- 21:27 Second flash via mtkclient (`--write` with the factory backup): lk (unchanged) +
  kernel #10/SD variant with the no-UHS SD patch written to 0x3120000, read back, **verified**
  identical. Next: user writes the new SD image (configure-image with own WiFi/password),
  boot recorded on the serial console.

### 21:31 – Boot with kernel #10 + new SD image: the fixes work on the hardware
- Console: `Linux version 3.4.67 … #9` (SD variant), **0 msdc1 errors** (before: 500+),
  `deep idle: on (quiet kernel)`, no debug flood, `root filesystem not resized`, WiFi up, DHCP
  192.168.0.61, `Starting Dropbear SSH server` (RSA key generated), cupsd, Samba, avahi, ntpd,
  wsdd, printserv-web, `printserv login:`.
- On the board: TCP 22 (Dropbear), 80, 139 + 445 (**smbd**), 631, 5357; UDP 137/138 (**nmbd**),
  3702, 5353. `log.smbd`: no PANIC. Dropbear banner `SSH-2.0-dropbear_2022.83` on 127.0.0.1:22.
  Root fs 781 MB, 520 MB available, block counters sane.
- New finding: the WiFi MAC changes on every boot (00:08:22:34:ee:fb → 00:08:22:02:94:fb), hence
  a different DHCP address – the MTK driver has no NVRAM daemon (Android) providing the MAC.
- 21:40 User: **SSH works** from the Mac (`ssh admin@192.168.0.61`, Dropbear).
- WiFi MAC test started (temporary MAC on wlan0) and **stopped at the user's request** ("wifi is ok
  and mac too, do not test"). Nothing changed: the `sudo` for the test failed (3 attempts – the
  password typed over the serial line was evidently garbled), MAC still 00:08:22:02:94:fb.
  MAC handling stays as is; a fixed MAC can be set with `WIFI_MAC=` in printserv.conf.

### 21:45 – WiFi MAC address: driver source analysed, fix implemented
- User: the MAC must be fixed after all.
- Driver source (`kernel/drivers/conn_soc/drv_wlan/mt_wifi`): `glLoadNvram()` reads
  `/data/nvram/APCFG/APRDEB/WIFI` (WIFI_CFG_PARAM_STRUCT; first checks that the file has
  `sizeof` bytes, then the MAC at offset 4, country code, TX power calibration). The file is
  created on Android by MediaTek's nvram daemon; without it `fgNvramAvailable = FALSE` and the
  firmware's random MAC is used. `set_mac_address` was removed from the driver
  ("Remove set_mac_address routine …") → `ip link set address` (my old `WIFI_MAC` code in
  printserv-network) cannot work – removed.
- Implementation:
  - `mt6572-wifi-nvram` (python3, in mt6572-connectivity), called by `mt6572-wifi` before WiFi
    power-on: 1) factory file from the eMMC's Android data partition (mmcblk0p6/5/7, mounted
    `ro,noload` – no journal replay, nothing written), 2) else `WIFI.default` + stable locally
    administered MAC from the eMMC CID (sha256, `02:…`), 3) `WIFI_MAC` in printserv.conf;
    `show`, `set-mac`.
  - `WIFI.default`: the BSP's `CFG_WIFI_Default.h` (it defines MT6628 itself → that variant;
    struct identical to the driver's `CFG_Wifi_File.h`) compiled with the BSP ARM gcc 4.7,
    `.data` extracted: 512 bytes = sizeof, MAC at offset 4. New BSP step
    `build-bsp.sh wifinvram`, output byte-identical to the layer file.
  - Tests in the ARM container (test paths): default + CID MAC, stable on re-run, factory import
    unchanged, WIFI_MAC override, invalid MAC rejected.
- Not yet checked on the board (serial adapter unplugged, network blocked for this app):
  whether the factory file exists on this board's eMMC, and the MAC after two reboots.
- Docs: USER_GUIDE ("WiFi MAC address"), FLASHING (Firmware Upgrade reformats the factory data
  → CID MAC), BUILD_GUIDE (layer table), printserv.conf comment.

### 21:55 – WiFi MAC fix: tests green, release rebuilt
- Test "factory file imported unchanged" failed: BusyBox `dd` in the image has no `conv=`
  option (usage message, exit 1), so the test never wrote its MAC into the fake factory file;
  the helper then correctly replaced the all-zero MAC with the CID MAC. Test now writes the
  bytes with python3. Full run: 51 passed, 0 failed, 1 skipped (wsdd/QEMU); SMB client and
  SMB job checks passed (`output/test/rootfs-tests-20261204-215313.log`).
- `make-release.sh` now copies the newest test log into the release as `test-results.log`
  (only if it is newer than the root file system; otherwise a warning).
- Release rebuilt (`output/release/printserv-1.0/`). Checked in the SD image with debugfs:
  `/usr/sbin/mt6572-wifi-nvram`, `/usr/share/mt6572-wifi/WIFI.default` (512 bytes), and the
  `ensure` call in `/etc/init.d/mt6572-wifi`. Kernel unchanged (#10) → no eMMC flashing needed.
- The previous release image, already configured by the user (21:28), was moved to
  `output/release/printserv-sd-configured-2128-previous.img` instead of being deleted.
- Still open: check on the board (factory NVRAM file on the eMMC or CID MAC; same MAC after two
  reboots).

### 22:08 – WiFi MAC fix checked on the board (serial console)
- Serial login: the password given earlier and the image default were refused (the user had set
  a new one); after 3 failed attempts I stopped and asked – the user gave the current password.
  sudo over the serial line works reliably when the password is read into a shell variable
  (`read -rs PW`) and piped into `sudo -S` (no typed-ahead input at a prompt).
- Before: image built 19:07 UTC (without the fix), no `/data/nvram`, MAC random on every boot
  (00:08:22:02:94:fb before, 00:08:22:5a:8c:fb now).
- Factory data, read-only (`mount -o ro,noload`): mmcblk0p6 = Android /data with
  `nvram/APCFG/APRDEB/` (BT_Addr, GPS, OMADM_USB, WIFI 514 bytes, WIFI_CUSTOM 6 bytes);
  mmcblk0p5 ext4 without nvram, mmcblk0p7 not ext4. **The factory WIFI file has MAC
  00:00:00:00:00:00** (header identical to WIFI.default; 2 extra bytes `aa74` at the end = NVRAM
  checksum). Driver source checked: plain reads at fixed offsets (`nvram_read`), only needs
  ≥ 512 bytes, no checksum check → 514-byte file with a changed MAC is fine.
- New `serial-console.py upload LOCAL REMOTE` (base64 lines into `cat`, paced 15 ms/line,
  decoded with python3 on the board, SHA-256 compared). Uploaded and installed on the running
  system (`cp`; the image has no `install`): `/usr/sbin/mt6572-wifi-nvram`,
  `/usr/share/mt6572-wifi/WIFI.default`, `/etc/init.d/mt6572-wifi` – hashes = release files.
- Reboot 1 (`output/board/boot-macfix-1-221845.log`): "imported factory file (/dev/mmcblk0p6):
  MAC 00:00:00:00:00:00" → "MAC 02:1a:b2:fe:8d:06 (eMMC CID)"; wlan0 HWaddr 02:1A:B2:FE:8D:06,
  DHCP → **192.168.0.166** (new MAC → new lease).
- Reboot 2 (`output/board/boot-macfix-2-222200.log`): no helper messages (file kept), wlan0
  02:1a:b2:fe:8d:06, IP 192.168.0.166 again. **Fix verified.** Logged out of the console.
- Note: `admin`'s PATH has no /usr/sbin → `mt6572-wifi-nvram` only via `sudo` (as documented).
- New test: factory file with empty MAC, 514 bytes → CID MAC, size and other bytes kept.
  USER_GUIDE (empty factory MAC, new IP after the first boot), BUILD_GUIDE, FLASHING (upload).

### 22:45 – USB printer test on the board: no device on the OTG port (in progress)
- Printer connected by the user. Board: only the root hub (`lsusb` 1d6b:0002), no /dev/usb/lp0.
  CUPS queue `HP_LaserJet_1022` (usb://HP/LaserJet%201022) exists, is the default.
- Kernel: CONFIG_USB_MTK_HDRC_HCD, USB_MTK_OTG, USB_PRINTER, USB_STORAGE all built in.
- Board state (read-only): `/sys/class/switch/otg_state` = 1 (host), GPIO129 (IDDIG, mode 4)
  DIN 0 = ID grounded, GPIO60 (DRVVBUS) DOUT 1, PHY not in UART mode (`usb_port_mode` 0x2,
  `portmode` 0), musb DevCtl 0x19 (session, VBUS bits forced by the driver, no FS/LS device),
  Frame counter static (no SOF) → the controller sees no device pull-up at all.
  Battery driver `ADC_Charger_Voltage` 5118 mV (charger input; `usb/online` 0 because the
  battery driver ignores the charger in host mode – my first "no 5 V" reading was wrong).
- Boot logs: preloader/lk and kernel detect "Standard USB Host" (VBUS from outside, D+/D- open)
  together with "otg cable is exist" at power-on.
- User replugged printer cable and OTG adapter, then tried a USB flash drive: no change at all
  (read-only watcher `/tmp/usbwatch.sh`, 1 s interval; otg_state never left 1).
- MUSB debug output (DBG → xlog) is not stored in the Android log buffers on this kernel.
- Open: physical setup (how VBUS reaches the port, how the board is powered).
- 22:59: user: the board had been powered from the laptop over micro-USB while the flash drive
  / printer was in the full-size USB port; micro-USB moved to a power supply, board rebooted –
  flash drive still not detected. In host mode the battery driver reports "Cable out" and a
  constant `ADC_Charger_Voltage` (5118 mV) regardless of the port → no usable VBUS indication.
- Hardware: the board has 1x USB 2.0 host port (Type-A) + 1x micro-USB (power 5 V); the MT6572
  has one USB controller. Lead (Orange Pi forum thread "3G-iot jumper settings", only as a web
  search summary – the forum refused the connection): a jumper block switches the USB data lines
  between micro-USB (1-3, 2-4: download/OTG, needed for mtkclient) and the Type-A port (3-5, 4-6).
  Asked the user to check the jumpers.

### 23:03 – USB host port works (jumpers), printer tested on paper and via the web interface
- User moved the USB jumpers (2×3 block) from the micro-USB position to the full-size port
  position; board powered from a USB power supply over micro-USB.
- Flash drive in the full-size port: `8564:1000` JetFlash, `sda` (30 GB), 16 MB read in ~1 s
  (read-only, no files opened). → the earlier "no device" was the jumper position.
- Printer: `usb 1-1: New USB device found, idVendor=03f0, idProduct=2c17`, "HP LaserJet 1022",
  `usblp0` (480 Mbit/s), `/dev/usb/lp0`. CUPS backend: `usb://HP/LaserJet%201022?serial=…`;
  the queue `HP_LaserJet_1022` (URI without serial) matches. "disconnect by usbfs" = CUPS USB
  backend scanning (re-attaches immediately).
- Test pages: job 1 from the web interface's "Print test page" (printserv-web, root, 21:06) and
  job 2 `printserv-testpage` from the console (21:06:49) – both "completed successfully" after
  ~9 s; the user confirmed: **test page OK on paper**.
- Web interface against the real printer (python test on the board, localhost, Basic auth, held
  jobs → no paper): `/api/status` shows printer idle + USB printer 03f0:2c17 480 Mbit/s; held job
  cancelled via `action=cancel`; `action=reset`: cancel all ok, USB re-enumerate ok, queue
  enabled ok (4.3 s), printer back (`lsusb`, lp0), queue idle/enabled.
- Board cleaned up (/tmp test files removed), logged out. The board still runs the 19:07 image
  plus the three MAC-fix files from 22:18.
- Docs: USER_GUIDE section 1 (full-size USB port, jumper table, power over micro-USB) and
  troubleshooting row; FLASHING (jumpers to the micro-USB position for SP Flash Tool / mtkclient
  and back); `mtk-flash-sdboot.sh` prompt; BUILD_GUIDE hardware status.
- Still untested on the hardware: printing from a real Windows PC over SMB.

## 2026-12-06

### Repository preparation for GitHub
- `.gitignore`: build results (`output/`, incl. eMMC backups with the board's NVRAM data),
  locally installed tools (`mtkclient/`, `tools/`), Yocto build/layer directories, images and
  dumps (`*.img`, `*.ext4`, `*.tar.gz`, `emmc-*.bin`), local assistant/task files
  (`CLAUDE.md`, `.claude/`, `task.md`), Python/editor/OS clutter.
- README rewritten for a public project (features, hardware incl. USB jumpers, boot flow,
  tested status, getting started, building, limitations/security, third-party components).
- `rootfs-tests.sh`: the board's real eMMC CID replaced by a made-up value (WiFi NVRAM tests:
  5/5 passed in the ARM container).
- Checked with a throw-away git index: 81 files, ~0.5 MB (`.gitignore`, README, docker/, docs/,
  scripts/, yocto/); no passwords or e-mail addresses in them.
