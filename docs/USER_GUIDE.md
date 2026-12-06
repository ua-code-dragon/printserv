# printserv user guide

## 1. Hardware

* **Printer connection**: plug the printer into the board's **full-size USB (Type-A) host
  port**. No OTG adapter is needed.
* **USB jumpers**: the MT6572 has a single USB controller. A 2×3 jumper block on the board
  connects its data lines either to the full-size USB port or to the micro-USB port:

  | Jumpers | USB data lines go to | Use |
  |---------|----------------------|-----|
  | **3-5 and 4-6** | full-size USB port | normal operation: printer |
  | **1-3 and 2-4** | micro-USB port | flashing the eMMC (mtkclient / SP Flash Tool) |

  In the micro-USB position the full-size port sees nothing (`lsusb` shows only
  `1d6b:0002`). Move the jumpers only with the board switched off. The pin numbers are
  from the Orange Pi forum; on the test board, moving both caps from the flashing position
  by one step made the full-size port work.
* **Power**: 5 V (≥ 1 A, more with a bus-powered USB device) through the **micro-USB port**,
  from a USB power supply. A computer works too, but then the board is also connected to
  that computer's USB.
* **WiFi** uses the on-board antenna connector. Attach an antenna for usable range.
* The HP LaserJet 1022 needs **no firmware upload** (unlike the 1018/1020).

## 2. Getting onto the network

The board has WiFi only. Choose one of:

1. **Before flashing** (easiest): `scripts/configure-image.sh --wifi "SSID"
   --wifi-password "password" <image>`, see [FLASHING.md](FLASHING.md).
2. **Serial console** (921600 baud): log in as `admin`, then
   `sudo printserv-wifi set "SSID" "password"`.
3. **Change the network later** over SSH or the serial console:

   | Command | What it does |
   |---------|--------------|
   | `sudo printserv-wifi status` | connection, SSID, IP address |
   | `sudo printserv-wifi scan` | visible networks |
   | `sudo printserv-wifi set "SSID" "password"` | replace the network (WPA/WPA2-PSK) |
   | `sudo printserv-wifi set-open "SSID"` | open network |
   | `sudo printserv-wifi restart` | reconnect |

   The configuration is in `/etc/wpa_supplicant.conf`. You may add several `network={…}`
   blocks there.

The address comes from DHCP. The server announces itself as `printserv.local` (mDNS),
as `PRINTSERV` (NetBIOS, WS-Discovery) and with its host name to the DHCP server.
Tip: give it a fixed address in your router's DHCP settings.

Optional settings in `/etc/printserv/printserv.conf`: `WIFI_MAC`, `NTP_SERVERS`, `ZRAM_SWAP_MB`.

**WiFi MAC address.** The MT6572 WiFi driver reads its MAC address (and the WiFi calibration)
from the file `/data/nvram/APCFG/APRDEB/WIFI` each time WiFi is switched on. Android creates
that file; without it the chip uses a random MAC on every boot. The driver cannot change the
MAC afterwards (`ip link set … address` does not work). printserv prepares the file before
WiFi starts (`mt6572-wifi-nvram ensure`):

1. If the board's factory Android data is still on the eMMC (flashing with mtkclient keeps it),
   its file is copied (WiFi calibration and the factory MAC).
2. Otherwise the MediaTek default file is used.
3. If the file has no valid MAC – **the Orange Pi 3G-IoT-B test board's factory file had none**
   (`00:00:00:00:00:00`, which is why it was random under Android too) – a **stable MAC derived
   from the eMMC serial number** is written into it (`02:…`, the same on every boot, unique per
   board).

The MAC therefore stays the same across reboots, so a fixed address can be reserved in the
router's DHCP settings. After the first boot with this feature the router sees a new MAC and
usually hands out a **new IP address** – look it up in the router or use `printserv.local`.
Commands:

| Command | What it does |
|---------|--------------|
| `sudo mt6572-wifi-nvram show` | MAC in the file, where it came from, current wlan0 address |
| `sudo mt6572-wifi-nvram set-mac 02:12:34:56:78:9a` | choose a MAC yourself |
| `sudo /etc/init.d/mt6572-wifi restart && sudo printserv-wifi restart` | use a new MAC now (or reboot) |

`WIFI_MAC=02:12:34:56:78:9a` in printserv.conf has the same effect as `set-mac` and is
re-applied at every boot.

## 3. Accounts

| Account | Purpose | Default password |
|---------|---------|------------------|
| `admin` | SSH login, `sudo`, web interface, CUPS administration (groups `sudo`, `lpadmin`) | `printserv` |
| `print` | only for Windows clients that refuse anonymous (guest) access | `print` |
| `root`  | locked, use `sudo` | – |

Change passwords:

```bash
passwd                                   # admin password (SSH, sudo, web, CUPS)
```

```bash
sudo smbpasswd print                     # Windows printer account
```

Then set the same value as `SMB_PRINT_PASSWORD` in `/etc/printserv/printserv.conf`, so it
survives a "first boot" reset.

SSH keys: append your public key to `~admin/.ssh/authorized_keys` (or use
`configure-image.sh --ssh-key`).

## 4. Web interface – `http://printserv.local/`

Log in as `admin`. The page shows and does:

* **Printers**: state (idle / printing / stopped), state message, number of jobs,
  device URI, plus buttons:
  * **Print test page**: a page with printer name, date, IP address, gray ramp,
    line widths and a mm ruler
  * **Pause / Resume**: stops or starts the queue
  * **Cancel all**: removes all jobs of this printer
  * **Reset printer**: cancels all jobs, stops the queue, resets the USB device
    (de-authorize/authorize), and enables and accepts the queue again. Use this when
    the printer hangs or after a paper jam.
* **Detect USB printers**: creates queues for newly connected printers (see 6).
* **Restart print service**: restarts CUPS.
* **Print queue**: all pending jobs with owner, size and state, each with **Cancel**.
* **Last finished jobs**, **System** (uptime, load, memory, disk, temperature, WiFi
  signal, IP addresses) and the state of all **services**.
* **Logs**: CUPS error log, system log, Samba log.
* `http://printserv.local/api/status` returns the same data as JSON.

Status page without login: set `WEB_PUBLIC_STATUS=yes` in
`/etc/printserv/printserv.conf` and run `sudo /etc/init.d/printserv-web restart`.
Actions always need a login.

The full **CUPS web interface** is at `http://printserv.local:631/`. Use it to add or
modify printers and drivers. Log in as `admin` there too.

## 5. Clients

### Windows 10 / 11 – shared printer (SMB)
1. Explorer → **Network** → **PRINTSERV** (or type `\\printserv` in the address bar).
   (Discovery uses WS-Discovery. If the computer doesn't appear, use the address bar.)
2. Double-click **HP_LaserJet_1022** (or right-click → Connect).
3. Windows asks for a driver ("the server does not have the correct driver"): click OK
   and choose **HP → HP LaserJet 1022** (click "Windows Update" if the list is short).
   Alternatively install HP's own driver package first.
4. If Windows asks for credentials, enter `print` / `print`, or your changed password,
   and tick "remember".
5. Print a test page from the printer properties.

The Windows HP driver produces the printer's own ZjStream data, which printserv passes
through unchanged. A generic PostScript driver also works (for example "Microsoft PS
Class Driver"); printserv converts PostScript with foo2zjs.

Windows 11 24H2 and newer block guest SMB access and require SMB signing. Both are
supported (account `print`, signing "auto").

### Windows – IPP (alternative)
Settings → Printers & scanners → Add device → "Add manually" → "Select a shared printer
by name": `http://printserv.local:631/printers/HP_LaserJet_1022` → driver
"Microsoft PS Class Driver" (Generic) or the HP LaserJet 1022 driver.

### macOS, Linux, iOS/Android
The printer is announced via DNS-SD/Bonjour ("HP LaserJet 1022 @ printserv") and
appears automatically in the "Add printer" dialogs. Choose "Generic PostScript" as the
driver if asked. Manual URI: `ipp://printserv.local:631/printers/HP_LaserJet_1022`.

## 6. Other printers and drivers

* **Automatic**: when a USB printer is connected, printserv looks for a matching driver
  among the installed ones (foo2zjs covers many HP LaserJet 10xx/P100x/P1505, Samsung, Xerox,
  Minolta and Oki host-based printers; CUPS has generic PCL/ESC/P drivers).
  If one is found, a queue named after the printer is created and shared automatically.
  Check with `sudo printserv-printer-setup --list`, or start it by hand with
  `sudo printserv-printer-setup --auto` (also the "Detect USB printers" button).
  Set `AUTO_ADD_PRINTERS=no` in `/etc/printserv/printserv.conf` to disable it.
* **With a PPD file** (for example from the manufacturer or openprinting.org): CUPS web
  interface → Administration → **Add Printer** → choose the USB printer → "Or Provide a
  PPD File" → upload. Tick "Share This Printer". Samba shares it automatically within
  a minute (queues created by `printserv-printer-setup` immediately).
* **Driver packages** (filters, not only PPDs): add them to the image. For example, Gutenprint
  is available in meta-openembedded: add `gutenprint` to
  `IMAGE_INSTALL` in `yocto/meta-printserv/recipes-core/images/printserv-image.bb`, or
  write a recipe like `recipes-printing/foo2zjs/foo2zjs_20200505.bb`, then rebuild
  ([BUILD_GUIDE.md](BUILD_GUIDE.md)).
* Printers that need firmware (HP LaserJet 1018/1020/P1005…) also need the firmware file
  from HP in `/usr/share/foo2zjs/firmware/` (not included, for license reasons).

## 7. Maintenance

| Task | Command |
|------|---------|
| Service status | `/etc/init.d/cups status`, web page "Services" |
| Restart printing | `sudo /etc/init.d/cups restart` |
| Restart Windows sharing | `sudo /etc/init.d/samba restart; sudo /etc/init.d/wsdd restart` |
| Queues and jobs | `lpstat -t`, `cancel -a`, `lpq` |
| Test page | `printserv-testpage [PRINTER]` |
| Logs | `/var/log/messages`, `/var/log/cups/error_log`, `/var/log/samba/`, `/var/log/printserv-*.log` |
| Version | `cat /etc/printserv-release` |

Logs are kept in RAM (`/var/volatile`) to spare the SD card, and are cleared at reboot.

**Serial console messages**: after boot only kernel errors are shown on the serial console
(`kernel.printk = 4 4 1 7` in `/etc/sysctl.d/90-printserv.conf`); all messages are in `dmesg`.
Show everything on the console: `sudo dmesg -n 8`. MT6572 deep idle (CPU power saving) is
controlled by `DEEP_IDLE=auto|on|off` in `/etc/printserv/printserv.conf`; its debug output
can be switched on with `echo log 1 | sudo tee /sys/power/dpidle_state` (printserv kernel).

**Shutting down**: `sudo poweroff` before removing power protects the SD card.

**Updating**: build a new image and write it to the SD card. This overwrites all
settings, so re-apply them with `configure-image.sh`. Settings are in
`/etc/wpa_supplicant.conf`, `/etc/printserv/printserv.conf`, `/etc/cups/` and `/etc/samba/`.

## 8. Troubleshooting (serial console, 921600 baud)

The parts that could only be tested on the real board are booting, WiFi and the USB
port. If something does not work, connect the serial console (see
[FLASHING.md](FLASHING.md)) and check:

| Symptom | Check |
|---------|-------|
| Console flooded with `[SPM] Deep Idle …`, `deepidle VER …`, `[WDT] suspend/resume` | Debug output of the MT6572 deep idle code of the vendor kernel. The printserv kernel (boot.img from release 1.0, kernel patch `scripts/bsp/patches/0001-…`) does not print it; with an older/unpatched kernel the root file system switches deep idle off at boot (`DEEP_IDLE=auto`). On a running system: `echo 0 \| sudo tee /sys/power/dpidle_state` |
| No output at all on the console | eMMC flashed with the `sd-boot` package? SD card written to the whole device (not a partition)? Baud rate 921600? |
| Kernel waits for the root device | `Waiting for root device /dev/mmcblk1` → SD card missing, not detected, or flashed with the eMMC package; try another card |
| No `wlan0` | `sudo /etc/init.d/mt6572-wifi restart`, then `dmesg \| grep -iE "wmt\|wlan\|wifi"`; firmware is in `/system/etc/firmware` (symlink `/etc/firmware`) |
| WiFi does not connect | `sudo printserv-wifi status`, `sudo printserv-wifi scan`, `grep -i wpa /var/log/messages`; the network must be WPA/WPA2-PSK or open (2.4 GHz) |
| Printer not detected | `lsusb` (should list an HP device, vendor id `03f0`); only `1d6b:0002` → USB jumpers still in the flashing position (section 1); `dmesg \| grep -i usb`; `sudo printserv-printer-setup --list` |
| Jobs stay in the queue | web page → printer state message; `sudo tail /var/log/cups/error_log`; "Reset printer" button |
| Windows does not see the server | type `\\<IP address>` in Explorer; `sudo /etc/init.d/samba status`, `sudo /etc/init.d/wsdd restart` |
| Forgot the admin password | write the image again, or set a new one with `scripts/configure-image.sh --admin-password` on the SD card image |
