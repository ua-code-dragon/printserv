# Flashing printserv onto the Orange Pi 3G-IoT-B

The MT6572 cannot boot from the microSD card by itself: its boot ROM always loads
the **preloader** from the internal eMMC, which loads **lk** (little kernel), which
starts the Linux kernel from the eMMC **BOOTIMG** partition. The kernel command line
then decides where the root file system is.

printserv therefore consists of two parts:

| Part | Where | How it is written | How often |
|------|-------|-------------------|-----------|
| preloader, lk, logo, **kernel** (`boot.img`) | eMMC | MediaTek **SP Flash Tool** over USB | once (and after kernel updates) |
| **root file system** (`printserv-sd.img`) | microSD card (whole card, one ext4 file system) | dd / balenaEtcher | for every new image |

Alternative: everything on the eMMC, no SD card ("eMMC boot", section 4).

All files are in `output/release/printserv-1.0/` (created by `scripts/make-release.sh`).

```
printserv-1.0/
  sdcard/printserv-sd.img                 root file system = SD card image
  sp-flash-tool/sd-boot/                  eMMC package for SD card boot (recommended)
      MT6572_Android_scatter.txt          (SYSTEM partition not downloaded)
      preloader_hexing72_cwet_kk.bin  MBR  EBR1  lk.bin  boot.img  logo.bin
  sp-flash-tool/emmc-boot/                eMMC package incl. root file system
      ... + rootfs.img, boot.img with root=/dev/mmcblk0p4
  SHA256SUMS  README.txt  kernel-version.txt  package-list.txt ...
```

---

## 1. Personalise the image (recommended, on the Mac)

The board has no Ethernet port, so the easiest way to get it onto your network is to
put the WiFi credentials into the image before writing it:

```bash
scripts/configure-image.sh \
    --wifi "MyWiFi" --wifi-password "my-wifi-password" --country DE \
    --hostname printserv \
    --admin-password "a-new-admin-password" \
    --ssh-key ~/.ssh/id_ed25519.pub \
    output/release/printserv-1.0/sdcard/printserv-sd.img
```

All options are optional. Use the same command on `sp-flash-tool/emmc-boot/rootfs.img`
for eMMC boot. (The settings can also be changed later on the running device, see
[USER_GUIDE.md](USER_GUIDE.md).)

---

## 2. Write the microSD card (macOS)

Any card ≥ 1 GB. The image (≈ 860 MB) is written to the **whole card** without a partition
table. It contains one ext4 file system with ≈ 560 MB free space, which is plenty for a print
server. The rest of a bigger card stays unused. Growing the file system at first boot is
possible (`FIRSTBOOT_RESIZE=yes` in `/etc/printserv/printserv.conf`), but it is off by default:
on the board, the 3.4 kernel's online resize corrupted the free block counter.

### With balenaEtcher (GUI)
"Flash from file" → `printserv-sd.img` → select the card → "Flash".

### With dd (Terminal)

```bash
diskutil list                       # find the card, e.g. /dev/disk4 (check the size!)
```

```bash
diskutil unmountDisk /dev/disk4
```

```bash
sudo dd if=output/release/printserv-1.0/sdcard/printserv-sd.img of=/dev/rdisk4 bs=4m
```

```bash
diskutil eject /dev/disk4
```

macOS will say the card is "not readable" afterwards; that is expected (ext4). Click
"Ignore".

On Linux: `sudo dd if=printserv-sd.img of=/dev/sdX bs=4M conv=fsync` (whole device
`/dev/sdX`, not `/dev/sdX1`).
On Windows: balenaEtcher or Win32 Disk Imager.

---

## 3. Flash the eMMC with SP Flash Tool (once)

Needed once per board (and again only for a new kernel, section 4a).

### 3.0 Where SP Flash Tool runs

| Computer | Works? |
|----------|--------|
| **Windows PC** (x86-64, Windows 7–11) | **yes – recommended** |
| **Linux PC** (x86-64, e.g. Ubuntu) | yes (vendor Linux version, see 3.3) |
| **Mac** (Apple Silicon or Intel) | **no** – there is no macOS version of SP Flash Tool |
| Windows/Linux VM on an Apple Silicon Mac | no in practice: the MediaTek USB driver is x86-only, and the board's download port is visible for only ~2 seconds, which emulated USB usually misses |
| Windows VM on an Intel Mac (VirtualBox/Parallels with USB passthrough) | sometimes; a real PC is much more reliable |

Without a Windows or Linux PC, see 3.4 (macOS-native tool, experimental).

### 3.1 What gets written

Copy the folder `output/release/printserv-1.0/sp-flash-tool/sd-boot/` (7 files) to the PC.
The scatter file tells SP Flash Tool which file goes where:

| Partition (SP Flash Tool list) | File | eMMC address | Purpose |
|------|------|------|------|
| PRELOADER | `preloader_hexing72_cwet_kk.bin` | boot area | DRAM setup (same code as the factory one) |
| MBR | `MBR` | 0x1400000 | partition table (Linux layout) |
| EBR1 | `EBR1` | 0x1480000 | partition table (Linux layout) |
| UBOOT | `lk.bin` | 0x3120000 | bootloader; boots normally on a power supply (the factory lk starts Android's charging screen) |
| BOOTIMG | `boot.img` | 0x3180000 | **printserv kernel** (root file system = SD card) |
| LOGO | `logo.bin` | 0x3e40000 | boot logo |
| SYSTEM | – (unticked) | 0x4b40000 | not written: the root file system is on the SD card |

NVRAM and all other partitions are not overwritten. Note: "Firmware Upgrade" reformats the
factory Android data partition. printserv's copy of the factory WiFi file (MAC address) can then
no longer be found, and printserv uses a stable MAC derived from the eMMC serial number instead
(USER_GUIDE.md, "WiFi MAC address"). Flashing with mtkclient (3.4) keeps the factory data.
(The factory and printserv layouts are identical up to 0x4b40000. Only the factory Android
system/cache/user data area behind that differs, and it is no longer used.)

### 3.2 Windows, step by step

1. Install the **MediaTek USB VCOM (preloader) driver** ("MediaTek_SP_Driver" / "MTK USB All").
   If Windows refuses it: Device Manager → (the device that appears for 2 s when the board is
   plugged in) → Update driver → Browse my computer → the driver folder.
2. Unzip **SP Flash Tool v5.x** for Windows (v5.1644 or newer v5; MT6572 is not in v6) and start
   `flash_tool.exe` (right-click → Run as administrator).
3. Tab **Download**. "Download-Agent" stays at the default `MTK_AllInOne_DA.bin`.
4. **Scatter-loading File** → **Choose** → `sd-boot\MT6572_Android_scatter.txt`.
5. Check the list: ticked = **PRELOADER, MBR, EBR1, UBOOT, BOOTIMG, LOGO**; SYSTEM unticked.
   Each ticked line must show a file path (all files must be in the same folder as the scatter).
6. Drop-down above the list: **Firmware Upgrade**. On a board that still has the factory Android,
   the partition table changes. "Download Only" then stops with an error about a changed
   partition table (PMT), and Firmware Upgrade keeps NVRAM.
7. Board **completely off**: unplug power and USB, take the SD card out. Set the **USB jumpers
   to the micro-USB position** (1-3 and 2-4, see USER_GUIDE section 1); afterwards set them back
   to 3-5 and 4-6 for the printer.
8. Click **Download** (green arrow). The tool now waits for the board.
9. Connect the board's **micro-USB port** to the PC (no other power supply). Within 1–2 s the status
   bar shows the COM port, then a red bar (download agent), a yellow bar (writing), and finally
   a green circle **"Download OK"**. This takes about 30 s.
10. Unplug USB. Insert the printserv SD card, connect power. See section 5.

Any message other than "Download OK" means nothing (or not everything) was written. Note the
error code and text: they show what went wrong.

* **Nothing happens in step 9**: the driver is missing (Device Manager shows "MediaTek PreLoader
  USB VCOM Port" for ~2 s after plugging in), or the cable is charge-only. Try another cable and a
  USB 2.0 port without a hub.
* **Check after flashing** (serial console `ttyMT0`, 921600 baud, e.g.
  `scripts/tools/serial-console.py log boot.log 120` on the Mac): right after power-on the kernel
  prints `Linux version 3.4.67 (builder@…)`, and after the boot a `printserv login:` prompt appears.
  If it prints `(pmm@pmm) … 2018`, or Android messages such as `[libipod]`, the factory
  firmware is still on the eMMC.
* **Copy a file over the serial console** (no network needed; log in on the console first):
  `scripts/tools/serial-console.py upload LOCALFILE /tmp/NAME` – sends it base64-encoded in
  paced lines, decodes it with python3 on the board and compares the SHA-256 (exit code 0 =
  identical). Then move it into place with `sudo cp`.
* The board cannot be bricked this way: the USB download mode is in the SoC's boot ROM, so a
  failed flash can always be repeated.

### 3.3 Linux x86-64, step by step

1. Get the vendor tool: `WITH_FLASHTOOL=1 scripts/make-release.sh` puts
   `SP_Flash_Tool_v5.1644_Linux/` into the release folder (from the Orange Pi BSP,
   `github.com/orangepi-xunlong/OrangePi3G-iot_external`). Copy it and `sd-boot/` to the PC.
2. `sudo systemctl stop ModemManager` (it would grab the MediaTek serial port).
3. `cd SP_Flash_Tool_v5.1644_Linux && sudo ./flash_tool.sh`
4. Continue with steps 3–10 of 3.2 (same window and buttons). The board shows up in `dmesg` as
   USB id `0e8d:2000`.

### 3.4 Only a Mac available: mtkclient (experimental)

The open-source tool **mtkclient** (github.com/bkerler/mtkclient) talks to the MediaTek boot ROM /
preloader directly and runs on macOS. For SD boot it is enough to replace two adjacent eMMC areas.
Their addresses are the same in the factory layout and the printserv layout:

| eMMC address | Size | Content |
|------|------|------|
| 0x3120000 (UBOOT) | 0x60000 | `lk.bin` – printserv bootloader |
| 0x3180000 (BOOTIMG) | 0x600000 | `boot.img` – printserv kernel |

Preloader, partition table and NVRAM are **not** touched, so the USB download mode keeps working
and the change can be undone.

1. **Install mtkclient yourself** (Homebrew `python@3.11`, `libusb`, `cmake`; mtkclient pinned
   to a fixed revision in `tools/mtkclient` with its own Python environment; macFUSE is not needed):
   ```bash
   scripts/tools/install-mtkclient-macos.sh
   ```
2. **Read-only test + backup** (writes nothing). It reads the eMMC 0x1400000–0x3780000 (partition
   table, NVRAM, UBOOT, BOOTIMG) into `output/board/mtk-<date>/` and checks the signatures
   (`55AA`, `LK` header, `ANDROID!`) at the expected addresses:
   ```bash
   scripts/tools/mtk-flash-sdboot.sh --backup-only
   ```
   When asked, power the board off (no power supply, no USB), press Enter, then plug the
   micro-USB cable from the Mac into the board. The **USB jumpers must be in the micro-USB
   position** (1-3 and 2-4, see USER_GUIDE section 1) – move them back to 3-5 and 4-6 for the
   printer when flashing is done.
3. **Flash** (again backup + check, then asks "Write …? [y/N]", writes lk + boot.img in one
   step, reads it back and compares):
   ```bash
   scripts/tools/mtk-flash-sdboot.sh
   ```
   Each mtkclient step needs a fresh connection: unplug and re-plug the micro-USB cable
   when the script asks.
4. Undo (writes the original lk and kernel back from the backup file):
   ```bash
   scripts/tools/mtk-flash-sdboot.sh --restore output/board/mtk-<date>/emmc-0x1400000-0x3780000.bin
   ```

The factory partition table stays. The kernel only needs the SD card, so this doesn't matter
for SD boot. (For eMMC-only boot, section 4, a Windows/Linux PC with SP Flash Tool is still needed.)

### 3.5 Already running Orange Pi's own Linux SD boot?
If the eMMC already contains Orange Pi's own "Linux on SD card" build (vendor `boot_sd.img`),
the printserv SD card also boots with that kernel, because it uses the same root=/dev/mmcblk1
layout. Printing still works (CUPS talks to the printer through libusb), but we recommend
flashing the printserv kernel. It also has the USB printer class driver enabled and is
the one that was tested.

---

## 4. Alternative: everything on the eMMC (no SD card)

Use `sp-flash-tool/emmc-boot/MT6572_Android_scatter.txt` in step 3.2. Now **SYSTEM**
(rootfs.img, about 0.9 GB) is also checked, so the download takes a few minutes longer. The root
file system lives in the 3.5 GB SYSTEM partition (`/dev/mmcblk0p4`). Remove the SD card, or leave
an empty or unused one inserted.

To return to SD boot, flash the `sd-boot` package again.

---

## 4a. Updating only the kernel (boot.img)

A new kernel does not need a full download. In SP Flash Tool, load the same scatter file
(`sd-boot` or `emmc-boot`), **untick everything except BOOTIMG** (boot.img), keep
**Download Only**, click Download, then connect the board as in 3.2. The SD card is not touched.

## 5. First boot

1. Insert the SD card (SD boot), connect the printer (see "Hardware" in
   [USER_GUIDE.md](USER_GUIDE.md)), and power the board.
2. The first start takes about a minute (SSH host keys, Samba account).
3. The board connects to the configured WiFi network and appears as `printserv`:
   * web interface `http://printserv.local/` (or the IP address shown by your router)
   * `ssh admin@printserv.local`
   * Windows Explorer → Network → PRINTSERV
4. Change the admin password: `ssh admin@printserv.local`, then `passwd`.

### Serial console (troubleshooting)
The debug UART (3.3 V levels!) shows kernel messages and a login prompt:
`921600` baud, 8N1, e.g. `screen /dev/tty.usbserial-XXXX 921600` on the Mac.
