# printserv – a tiny network print server for the Orange Pi 3G-IoT-B

printserv is a minimal Linux distribution that turns an **Orange Pi 3G-IoT-B**
(MediaTek MT6572, 512 MB RAM) into a WiFi print server for USB printers. It was built
for an **HP LaserJet 1022** (a host-based printer that only speaks HP's ZjStream), but any
printer with a CUPS driver can be added.

Windows PCs see the printer as an ordinary shared printer. macOS, Linux and phones find
it through IPP and DNS-SD (Bonjour). A small web interface shows the
printer state and lets you remove jobs, reset the printer and print a test page.

The user space is built with **Yocto 5.0 "scarthgap"**. The kernel is the vendor's
Android-derived **Linux 3.4.67** (the only kernel that supports this SoC's eMMC, USB and
WiFi), built separately with the vendor toolchain.

## Features

| Area | What printserv provides |
|------|-------------------------|
| Printing | CUPS 2.4 + cups-filters 2.0 + Ghostscript; **foo2zjs** driver for HP LaserJet 1022 and other host-based printers (models that need a firmware upload, such as the LaserJet 1018/1020, also need HP's firmware file, which is not included); a queue is created automatically when a supported USB printer is plugged in; raw pass-through for jobs that were already rendered by a Windows driver |
| Windows | Samba 4.19 printer share (`\\PRINTSERV\HP_LaserJet_1022`, guest access or a `print` account); **wsdd**, so the server shows up under "Network" in Explorer |
| Other clients | IPP on port 631, announced with Avahi (DNS-SD/mDNS, `printserv.local`) |
| Web interface | `http://printserv.local/` (port 80): printer and job status, cancel one or all jobs, pause/resume, **reset printer** (cancel jobs + USB re-enumeration), test page, restart CUPS, logs; plus the CUPS web interface on port 631 |
| Network | WiFi client (wpa_supplicant + DHCP), `printserv-wifi` tool to change networks; stable WiFi MAC address (see below) |
| Administration | **Dropbear SSH** + sftp-server; user `admin` with `sudo` and CUPS admin rights; root locked; serial console on the debug UART |
| System | sysvinit, BusyBox, zram swap, NTP time sync, quiet console, read-mostly friendly settings (`noatime`) |
| Imaging | `configure-image.sh` writes WiFi credentials, host name, passwords and an SSH key into the image file before it is flashed – no first-boot setup needed |

## Hardware

| Item | Notes |
|------|-------|
| Board | Orange Pi 3G-IoT-B: MT6572 (2× Cortex-A7), 512 MB RAM, 4 GB eMMC, microSD slot, WiFi, one full-size USB host port, one micro-USB port |
| Power | 5 V through the **micro-USB** port (≥ 1 A, more with a bus-powered USB device) |
| Printer | full-size **USB host port** |
| USB jumpers | the SoC has one USB controller; a 2×3 jumper block routes it to the full-size port (**3-5 + 4-6**, normal operation) or to the micro-USB port (**1-3 + 2-4**, only for flashing the eMMC) |
| Storage | eMMC: bootloaders + kernel (flashed once); microSD: root file system |
| Console | debug UART, 921600 baud 8N1, 3.3 V (`ttyMT0`) |
| WiFi antenna | attach one to the on-board connector for usable range |

### Boot flow

```
BootROM → preloader → lk (Little Kernel) → boot.img (Linux 3.4.67)   … all on the eMMC
                                              └─ root file system: ext4 on the microSD card
```

The eMMC is written once (preloader, lk, logo, kernel). The microSD card holds the
complete Yocto root file system and can be re-written at any time. A variant with
everything on the eMMC (no SD card) is also produced.

## Status

Tested on real hardware:

* boot from eMMC with the root file system on the SD card; WiFi with DHCP; all services start
* SSH (Dropbear), serial console login, web interface
* HP LaserJet 1022 on the USB host port: detected, queue created, **test page printed on paper**
  (from the console and from the web interface); cancel job and reset printer from the web interface
* stable WiFi MAC address across reboots
* flashing the eMMC from macOS with mtkclient (backup, write, verify)

Tested in an ARMv7 emulator (`scripts/test-rootfs.sh`, 52 checks + 7 SMB client checks):
CUPS, the foo2zjs filter chain, the web interface, Samba printing from an SMB client,
system configuration.

Not yet tested on real hardware: printing from a Windows PC over the network share.

## Getting started

You need a build of the release package (see [Building](#building)), a microSD card
(≥ 2 GB), a USB power supply and a computer to flash the eMMC once.

1. **Personalise the image** with your WiFi network and passwords:
   ```bash
   scripts/configure-image.sh --wifi "MyWiFi" --wifi-password "secret" \
       --admin-password "NewPass" --ssh-key ~/.ssh/id_ed25519.pub \
       output/release/printserv-1.0/sdcard/printserv-sd.img
   ```
2. **Write the image** to the microSD card (balenaEtcher or `dd`).
3. **Flash the eMMC once** – set the USB jumpers to the micro-USB position (1-3 + 2-4), then
   use SP Flash Tool (Windows, Linux) or mtkclient (macOS, Linux):
   ```bash
   scripts/tools/install-mtkclient-macos.sh      # once, installs mtkclient into tools/
   scripts/tools/mtk-flash-sdboot.sh             # backup, check, write, verify
   ```
4. **Set the jumpers back** to the full-size USB port (3-5 + 4-6), insert the SD card, connect
   the printer and power the board through the micro-USB port.
5. Open `http://printserv.local/` (or the IP address shown by your router) and log in as
   `admin`. On Windows, open `\\printserv` in Explorer and connect to the printer.

Step-by-step instructions for every tool and troubleshooting: [docs/FLASHING.md](docs/FLASHING.md)
and [docs/USER_GUIDE.md](docs/USER_GUIDE.md).

## Default access

| What | Value |
|------|-------|
| Host name | `printserv` (`printserv.local` via mDNS) |
| SSH / sudo / web login | `admin` / `printserv` – **change it** (`configure-image.sh --admin-password` or `passwd`) |
| Windows printer account | `print` / `print` (only needed when Windows refuses guest access) |
| Web interface | `http://printserv.local/` |
| CUPS | `http://printserv.local:631/` |
| Serial console | 921600 baud 8N1 (`ttyMT0`) |

### WiFi MAC address

The MT6572 WiFi driver takes its MAC address from an NVRAM file that Android normally
creates; without it the address is random on every boot. printserv creates this file
before WiFi starts: it imports the board's factory file from the eMMC (read-only), and if
that has no valid address it uses a stable, locally administered address derived from the
eMMC serial number. A fixed address can be set with `WIFI_MAC=` in
`/etc/printserv/printserv.conf` or `sudo mt6572-wifi-nvram set-mac …`.

## Building

Build host: **macOS** (Apple Silicon or Intel) with **Docker Desktop** (x86/amd64
emulation enabled, ≥ 100 GB disk). Everything runs in two containers, so nothing else is
installed on the host. A Linux host with Docker should work as well, but has not been tested.

```bash
scripts/build-bsp.sh           # ~10 min: fetch the Orange Pi BSP, build kernel + bootloaders  -> output/bsp
scripts/build-yocto.sh         # hours on the first run: root file system                    -> output/yocto
scripts/test-rootfs.sh         # ~10 min: tests in an ARMv7 container + SMB client test       -> output/test
scripts/make-release.sh        # SD card image + flash packages + checksums + test log      -> output/release
```

| Container | Base | Builds |
|-----------|------|--------|
| `printserv/kernel-builder` | Ubuntu 14.04 amd64 | vendor kernel 3.4.67, preloader, lk, logo with the vendor GCC 4.7 |
| `printserv/yocto-builder`  | Ubuntu 22.04 (native arch) | Yocto scarthgap: layer `meta-printserv`, image `printserv-image` |

The sources and build trees live in the Docker volumes `printserv-bsp` and
`printserv-yocto` (the kernel tree needs a case-sensitive file system). Every step is
also described for manual reproduction in [docs/BUILD_GUIDE.md](docs/BUILD_GUIDE.md).

Release package (`output/release/printserv-1.0/`):

```
sdcard/printserv-sd.img       root file system image for the microSD card (~860 MB)
sp-flash-tool/sd-boot/        eMMC: bootloaders + kernel that mounts the SD card (scatter file)
sp-flash-tool/emmc-boot/      alternative: everything on the eMMC, no SD card
SHA256SUMS, test-results.log, package list, source revisions
```

## Project layout

```
docker/kernel-builder/     container for the vendor kernel and bootloaders
docker/yocto-builder/      container for the Yocto build and image tools
scripts/build-bsp.sh       fetch the Orange Pi BSP sources, build kernel + bootloaders
scripts/bsp/               BSP build steps; patches/ = kernel patches applied to the vendor tree
scripts/build-yocto.sh     build the root file system with Yocto
scripts/yocto/             Yocto build steps (layer fetch, build in the container)
scripts/make-release.sh    assemble the SD card image and the flash packages
scripts/configure-image.sh set WiFi / host name / passwords / SSH key in an image (no mount)
scripts/test-rootfs.sh     run the root file system tests (scripts/test/)
scripts/tools/             mtkclient flashing (macOS), serial console helper, image tools
yocto/meta-printserv/      the Yocto layer: machine, distro, recipes, image
docs/                      user guide, flashing guide, build guide, development log
```

## Documentation

* [docs/USER_GUIDE.md](docs/USER_GUIDE.md) – hardware, WiFi, accounts, web interface, Windows and other clients, adding printers, maintenance, troubleshooting
* [docs/FLASHING.md](docs/FLASHING.md) – personalising and writing the SD card, flashing the eMMC (SP Flash Tool, mtkclient), first boot
* [docs/BUILD_GUIDE.md](docs/BUILD_GUIDE.md) – how everything is built, step by step, and what the tests cover
* [docs/ACTION_LOG.md](docs/ACTION_LOG.md) – development log: every step, problem and fix while bringing the system up on the board

## Limitations and security notes

* The kernel is a 2013-era vendor kernel (Linux 3.4.67) without upstream security fixes.
  Use printserv only in a trusted local network and do not expose it to the internet.
* Change the default passwords before connecting the board to your network.
* Some current software needs workarounds on this kernel: OpenSSH 9.6 aborts during the
  key exchange (Dropbear is used instead), Samba needs a patch (`SO_REUSEPORT` is missing
  before Linux 3.9), online ext4 resizing is unreliable (the image ships with 512 MB free
  space instead of growing at first boot), and UHS-I SD modes are disabled (CRC errors).
  Details in [docs/BUILD_GUIDE.md](docs/BUILD_GUIDE.md).
* The emulator tests cannot catch problems caused by the old kernel – only the board can.

## Third-party components

This repository contains only printserv's own scripts, Yocto layer, patches and
documentation. The build fetches everything else from its original sources:
the Orange Pi 3G-IoT BSP (vendor kernel, bootloaders, toolchain, MediaTek tools) from
the `orangepi-xunlong` GitHub organisation, the Yocto/OpenEmbedded layers, and the
MediaTek WiFi firmware and helper binaries (from the Orange Pi repository, pinned by
SHA-256). These components keep their own licenses; the MediaTek firmware and binaries
are proprietary and are not redistributed here. mtkclient is installed separately by
`scripts/tools/install-mtkclient-macos.sh`.
