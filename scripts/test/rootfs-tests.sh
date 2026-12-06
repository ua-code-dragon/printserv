#!/bin/sh
# printserv root file system tests – runs INSIDE the imported rootfs container
# (linux/arm/v7, QEMU user emulation), started by scripts/test-rootfs.sh.
#   /tests  this directory (read-only)    /work  shared scratch directory (read-write)
# The printer itself is replaced by a "capture" CUPS backend that stores the data
# stream that would go to the USB printer in /work/capture/job<N>.out.
# Exit code = number of failures.
FAIL=0; PASS=0; SKIP=0
ok()   { PASS=$((PASS+1)); echo "PASS: $*"; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL: $*"; }
skip() { SKIP=$((SKIP+1)); echo "SKIP: $*"; }
check() { desc=$1; shift; if "$@" >/tmp/check.out 2>&1; then ok "$desc"; else bad "$desc"; sed 's/^/      /' /tmp/check.out | tail -n 15; fi; }
# under QEMU binfmt argv[0] is qemu-arm, so pidof does not work - use /proc/*/comm
running() { for p in /proc/[0-9]*; do [ "$(cat $p/comm 2>/dev/null)" = "$1" ] && return 0; done; return 1; }
wait_idle() { # printer timeout
    i=0; while [ -n "$(lpstat -o "$1" 2>/dev/null)" ] && [ $i -lt "$2" ]; do sleep 2; i=$((i+2)); done
    [ -z "$(lpstat -o "$1" 2>/dev/null)" ]
}
last_capture() { ls -t /work/capture/job*.out 2>/dev/null | head -n 1; }
echo "=== printserv rootfs tests on $(uname -m), $(cat /etc/printserv-release)"

# --- environment like at boot (tmpfs /var/volatile, populate-volatile) -------------------
mkdir -p -m 1777 /var/volatile/tmp; mkdir -p /var/volatile/log /run/lock
/etc/init.d/populate-volatile.sh start >/dev/null 2>&1
mkdir -p /work/capture; chmod 0777 /work/capture

# --- base system --------------------------------------------------------------------------
check "glibc runs"                     sh -c '/lib/libc.so.6 | grep -qi "GNU C Library"'
check "hostname file"                  grep -qx printserv /etc/hostname
check "user admin in groups sudo,lpadmin" sh -c 'id admin | grep -q "(sudo)" && id admin | grep -q "(lpadmin)"'
check "user print exists"              id print
check "root locked"                    sh -c 'grep -q "^root:[*!]" /etc/shadow'
check "sudo rule for group sudo"       sh -c 'sudo -l -U admin | grep -q "(ALL : ALL) ALL"'
check "dropbear SSH server + sftp-server" sh -c 'test -x /usr/sbin/dropbear && test -x /usr/libexec/sftp-server && test -x /etc/init.d/dropbear'
check "fstab noatime"                  grep -q noatime /etc/fstab
check "serial console getty (ttyMT0, 921600)" grep -q "ttyMT0.*921600" /etc/inittab
check "busybox ntpd + lsusb applets"   sh -c 'busybox --list | grep -qx ntpd && busybox --list | grep -qx lsusb'
check "WiFi firmware installed"        sh -c 'ls /system/etc/firmware/WIFI_RAM_CODE_SOC /etc/firmware/WMT_SOC.cfg'
check "WiFi helper binaries"           sh -c 'test -x /usr/sbin/wmt_loader && test -x /usr/sbin/6620_launcher'
# WiFi NVRAM file (MAC address): helper with test paths
NVT=/tmp/nvtest; rm -rf $NVT; mkdir -p $NVT/fac/nvram/APCFG/APRDEB
printf '150100534d504c45300000000000a1ff\n' > $NVT/cid    # made-up eMMC CID (format like the real one)
nv() { MT6572_NVRAM_DIR=$NVT/$1 MT6572_CID_FILE=$NVT/cid MT6572_CONF=$NVT/$1.conf MT6572_FACTORY_DIR=$2 /usr/sbin/mt6572-wifi-nvram ${3:-ensure} $4 >/dev/null 2>&1; }
mac_of() { python3 -c "import sys; d=open(sys.argv[1],'rb').read(); print(':'.join('%02x' % b for b in d[4:10]))" "$1"; }
check "WiFi NVRAM: default file, 512 bytes, stable MAC from eMMC CID" eval '
    nv a /nonexistent && [ "$(wc -c < $NVT/a/WIFI)" -eq 512 ] && m1=$(mac_of $NVT/a/WIFI) &&
    case "$m1" in 02:*) ;; *) false ;; esac && nv a /nonexistent && [ "$(mac_of $NVT/a/WIFI)" = "$m1" ] &&
    rm -rf $NVT/b && nv b /nonexistent && [ "$(mac_of $NVT/b/WIFI)" = "$m1" ] && echo "MAC $m1"'
check "WiFi NVRAM: factory file imported unchanged" eval '
    cp /usr/share/mt6572-wifi/WIFI.default $NVT/fac/nvram/APCFG/APRDEB/WIFI &&
    python3 -c "import sys; p=sys.argv[1]; d=bytearray(open(p,\"rb\").read()); d[4:10]=bytes.fromhex(\"000822010203\"); open(p,\"wb\").write(d)" $NVT/fac/nvram/APCFG/APRDEB/WIFI &&
    nv c $NVT/fac && cmp $NVT/fac/nvram/APCFG/APRDEB/WIFI $NVT/c/WIFI && [ "$(mac_of $NVT/c/WIFI)" = "00:08:22:01:02:03" ]'
check "WiFi NVRAM: WIFI_MAC in printserv.conf applied" eval '
    echo "WIFI_MAC=02:aa:bb:cc:dd:ee" > $NVT/c.conf && nv c $NVT/fac && [ "$(mac_of $NVT/c/WIFI)" = "02:aa:bb:cc:dd:ee" ]'
check "WiFi NVRAM: invalid MAC rejected" eval '
    ! nv c $NVT/fac set-mac 01:00:00:00:00:00 && [ "$(mac_of $NVT/c/WIFI)" = "02:aa:bb:cc:dd:ee" ]'
# as found on the Orange Pi 3G-IoT-B test board: 514 bytes (512 + 2 checksum bytes), MAC 00:00:00:00:00:00
check "WiFi NVRAM: factory file with empty MAC (514 bytes) gets the eMMC CID MAC" eval '
    mkdir -p $NVT/fac2/nvram/APCFG/APRDEB && F2=$NVT/fac2/nvram/APCFG/APRDEB/WIFI &&
    python3 -c "import sys; d=open(sys.argv[1],\"rb\").read(); open(sys.argv[2],\"wb\").write(d[:4]+bytes(6)+d[10:]+bytes.fromhex(\"aa74\"))" /usr/share/mt6572-wifi/WIFI.default $F2 &&
    nv e $NVT/fac2 && [ "$(wc -c < $NVT/e/WIFI)" -eq 514 ] && [ "$(mac_of $NVT/e/WIFI)" = "$(mac_of $NVT/a/WIFI)" ] &&
    python3 -c "import sys; a=open(sys.argv[1],\"rb\").read(); b=open(sys.argv[2],\"rb\").read(); sys.exit(a[:4]+a[10:] != b[:4]+b[10:])" $F2 $NVT/e/WIFI'
check "wpa_supplicant + udhcpc"        sh -c 'test -x /usr/sbin/wpa_supplicant && test -x /sbin/udhcpc'
check "monospace font for text jobs"   sh -c 'fc-match monospace | grep -qi dejavu'
check "console log level: errors only (kernel.printk)" grep -q "^kernel.printk = 4 4 1 7" /etc/sysctl.d/90-printserv.conf
check "deep idle off with a noisy (unpatched) kernel" sh -c 'printf "dpidle_cpu_pdn = 1\ndpidle_time_critera=26000\n" > /tmp/dp1; DPIDLE_STATE=/tmp/dp1 /etc/init.d/printserv-sysctl start >/dev/null; [ "$(cat /tmp/dp1)" = 0 ]'
check "deep idle kept with the quiet printserv kernel" sh -c 'printf "dpidle_cpu_pdn = 1\ndpidle_log=0\n" > /tmp/dp2; DPIDLE_STATE=/tmp/dp2 /etc/init.d/printserv-sysctl start >/dev/null; grep -q "^dpidle_log=0" /tmp/dp2'
check "init scripts in runlevel 5"     sh -c 'for s in mt6572-wifi printserv-network cups samba wsdd printserv-web printserv-printers dropbear avahi-daemon dbus-1 ntpd zram-swap printserv-firstboot; do ls /etc/rc5.d/ | grep -q "^S..$s\$" || { echo "missing $s"; exit 1; }; done'
echo "      rc5.d: $(ls /etc/rc5.d/ | tr '\n' ' ')"

# --- python modules used by printserv-manager and wsdd -----------------------------------
check "python modules (printserv-manager)" python3 -c "
import sys; sys.path.insert(0,'/usr/lib/printserv')
import printserv_common, http.server, html, hashlib, gzip, tempfile, syslog, json, ctypes, ctypes.util
import urllib.parse, base64, hmac, argparse, socket, struct, subprocess, threading, glob, re"
check "python modules (wsdd)" python3 -c "
import asyncio, xml.etree.ElementTree, http.server, urllib.request, urllib.parse, uuid, random
import logging, platform, ctypes.util, datetime, typing, grp, pwd, collections, signal, argparse"
check "wsdd --help"                    python3 /usr/sbin/wsdd --help

# --- CUPS -------------------------------------------------------------------------------------
cat > /usr/libexec/cups/backend/capture <<'EOF'
#!/bin/sh
# test backend: store the printer data stream
[ $# -eq 0 ] && { echo 'direct capture "Unknown" "Capture backend (test)"'; exit 0; }
if [ -n "$6" ]; then cat "$6"; else cat; fi > /work/capture/job$1.out
exit 0
EOF
chmod 0700 /usr/libexec/cups/backend/capture
# the image logs at "warn"; the checks below read info/debug lines (job types, renderer)
sed -i "s/^LogLevel .*/LogLevel debug/" /etc/cups/cupsd.conf
check "cupsd config valid"             cupsd -t
/etc/init.d/cups start >/dev/null 2>&1
check "cupsd running (init script)"    eval 'running cupsd && lpstat -r | grep -q "is running"'
check "foo2zjs PPD for LJ 1022"        test -f /usr/share/ppd/foo2zjs/HP-LaserJet_1022.ppd.gz
check "default queue created (printserv-printer-setup)" /usr/sbin/printserv-printer-setup --ensure-default
/etc/init.d/cups restart >/dev/null   # cupsd saves printers.conf when it stops
check "queue survives CUPS restart, shared, default, retry policy" sh -c 'lpstat -v HP_LaserJet_1022 | grep -q "usb://HP/LaserJet%201022" && lpstat -d | grep -q HP_LaserJet_1022 && lpoptions -p HP_LaserJet_1022 | grep -q "printer-is-shared=true" && grep -q "ErrorPolicy retry-job" /etc/cups/printers.conf'
lpstat -t | sed 's/^/      /'

# replace the USB device by the capture backend (same queue, same PPD and options)
lpadmin -p HP_LaserJet_1022 -v capture:/lj1022
check "printserv-testpage queued"      printserv-testpage HP_LaserJet_1022
check "test page rendered (PostScript -> Ghostscript -> foo2zjs)" wait_idle HP_LaserJet_1022 900
check "foo2zjs renderer for LJ 1022, A4"   sh -c 'grep "Starting renderer" /var/log/cups/error_log | tail -n 1 | grep -q "foo2zjs-wrapper -z1 .*-p9 "'
check "printer data = PJL + ZjStream (JZJZ), 1 page" python3 - "$(last_capture)" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
print(sys.argv[1], len(d), "bytes")
assert d.startswith(b"\x1b%-12345X@PJL"), d[:20]
assert d.find(b"JZJZ") > 0 and d.count(b"@PJL EOJ") == 1
PY
cp "$(last_capture)" /work/zjs-driver-stream.bin 2>/dev/null
check "raw pass-through of driver output (Windows HP driver case)" eval '
    lp -d HP_LaserJet_1022 /work/zjs-driver-stream.bin >/dev/null && sleep 2 && wait_idle HP_LaserJet_1022 120 &&
    cmp /work/zjs-driver-stream.bin "$(last_capture)" &&
    grep "File of type" /var/log/cups/error_log | tail -n 1 | grep -q "application/octet-stream"'
printf 'printserv plain text test\nline 2\n' > /work/text.txt
check "plain text job (texttopdf -> foo2zjs)" eval '
    lp -d HP_LaserJet_1022 /work/text.txt >/dev/null && sleep 2 && wait_idle HP_LaserJet_1022 600 &&
    f="$(last_capture)" && test -s "$f" && python3 -c "import sys; d=open(sys.argv[1],\"rb\").read(); assert b\"JZJZ\" in d" "$f"'
grep -E "^E " /var/log/cups/error_log | grep -v "system bus" | tail -n 5 | sed 's/^/      /'

# --- web interface ---------------------------------------------------------------------------
/etc/init.d/printserv-web start >/dev/null 2>&1; sleep 4
check "web: 401 without login" python3 - <<'PY'
import http.client
c=http.client.HTTPConnection("127.0.0.1",80,timeout=30); c.request("GET","/")
r=c.getresponse(); assert r.status==401, r.status
PY
check "web: dashboard + api/status with admin login" python3 - <<'PY'
import http.client, base64, json
h={"Authorization":"Basic "+base64.b64encode(b"admin:printserv").decode()}
c=http.client.HTTPConnection("127.0.0.1",80,timeout=120)
c.request("GET","/",headers=h); r=c.getresponse(); body=r.read().decode()
assert r.status==200 and "HP_LaserJet_1022" in body and "Print test page" in body, r.status
c.request("GET","/api/status",headers=h); r=c.getresponse(); st=json.loads(r.read())
names=[p["name"] for p in st["printers"]]; assert "HP_LaserJet_1022" in names, names
print("printers:", names, "| services:", {s["name"]: s["running"] for s in st["services"]})
PY
check "web: wrong password refused" python3 - <<'PY'
import http.client, base64
h={"Authorization":"Basic "+base64.b64encode(b"admin:wrong").decode()}
c=http.client.HTTPConnection("127.0.0.1",80,timeout=30); c.request("GET","/",headers=h)
assert c.getresponse().status==401
PY
check "web: cross-site POST refused" python3 - <<'PY'
import http.client, base64
h={"Authorization":"Basic "+base64.b64encode(b"admin:printserv").decode(),
   "Origin":"http://evil.example","Content-Type":"application/x-www-form-urlencoded"}
c=http.client.HTTPConnection("127.0.0.1",80,timeout=30)
c.request("POST","/action",body="action=cancel-all&printer=HP_LaserJet_1022",headers=h)
assert c.getresponse().status==403
PY
cat > /tmp/web.py <<'PY'
import http.client, base64, subprocess, sys
H={"Authorization":"Basic "+base64.b64encode(b"admin:printserv").decode(),
   "Host":"127.0.0.1","Origin":"http://127.0.0.1","Content-Type":"application/x-www-form-urlencoded"}
def act(body):
    c=http.client.HTTPConnection("127.0.0.1",80,timeout=180); c.request("POST","/action",body=body,headers=H)
    r=c.getresponse(); loc=r.getheader("Location") or ""
    assert r.status==303 and "err=0" in loc, (r.status, loc)
def jobs(): return subprocess.run(["lpstat","-o","HP_LaserJet_1022"],stdout=subprocess.PIPE).stdout.decode()
def state(): return subprocess.run(["lpstat","-p","HP_LaserJet_1022"],stdout=subprocess.PIPE).stdout.decode()
PY
cupsdisable HP_LaserJet_1022   # keep jobs in the queue for the following checks
check "web: test page action queues a job" python3 -c "
exec(open('/tmp/web.py').read())
act('action=testpage&printer=HP_LaserJet_1022'); print(jobs()); assert 'HP_LaserJet_1022-' in jobs()"
check "web: cancel one job" python3 -c "
exec(open('/tmp/web.py').read())
job=jobs().split()[0].rsplit('-',1)[1]; act('action=cancel&job='+job)
assert 'HP_LaserJet_1022-'+job+' ' not in jobs()+' ', jobs()"
check "web: cancel all jobs" python3 -c "
exec(open('/tmp/web.py').read())
act('action=testpage&printer=HP_LaserJet_1022'); act('action=testpage&printer=HP_LaserJet_1022')
assert jobs().count('HP_LaserJet_1022-')==2; act('action=cancel-all&printer=HP_LaserJet_1022'); assert jobs()=='', jobs()"
check "web: pause / resume / reset printer" python3 -c "
exec(open('/tmp/web.py').read())
act('action=resume&printer=HP_LaserJet_1022'); assert 'disabled' not in state()
act('action=pause&printer=HP_LaserJet_1022'); assert 'disabled' in state()
act('action=reset&printer=HP_LaserJet_1022'); s=state(); print(s); assert 'idle' in s and 'disabled' not in s"
check "web: restart print service" python3 -c "
exec(open('/tmp/web.py').read())
act('action=restart-cups'); import time; time.sleep(3)
assert 'is running' in subprocess.run(['lpstat','-r'],stdout=subprocess.PIPE).stdout.decode()"
check "web: logs page" python3 - <<'PY'
import http.client, base64
h={"Authorization":"Basic "+base64.b64encode(b"admin:printserv").decode()}
c=http.client.HTTPConnection("127.0.0.1",80,timeout=60); c.request("GET","/log",headers=h)
r=c.getresponse(); assert r.status==200 and "CUPS" in r.read().decode()
PY

# --- SSH (dropbear) -------------------------------------------------------------------------
/etc/init.d/dropbear start >/dev/null 2>&1; sleep 3
check "dropbear running, host key created, port 22" eval 'running dropbear && ls /etc/dropbear/dropbear_rsa_host_key && netstat -tln | grep -q ":22 "'

# --- Samba (the client side is tested from a second container) -----------------------------
check "smb.conf valid (testparm)"      testparm -s /etc/samba/smb.conf
check "first boot: SMB account print"  sh -c '/etc/init.d/printserv-firstboot start; pdbedit -L | grep -q "^print:"'
/etc/init.d/samba start >/dev/null 2>&1; sleep 10
check "smbd, nmbd, samba-bgqd running" eval 'running smbd && running nmbd && running samba-bgqd'
check "samba init: restart + status"  eval '/etc/init.d/samba restart >/dev/null && sleep 8 && /etc/init.d/samba status'

# --- wsdd ------------------------------------------------------------------------------------
/etc/init.d/wsdd start >/dev/null 2>&1; sleep 10
if grep -q "IP_MULTICAST_ALL" /var/log/wsdd.log 2>/dev/null; then
    skip "wsdd: QEMU user emulation does not implement setsockopt(IP_MULTICAST_ALL) (Linux >= 2.6.31 does)"
else
    check "wsdd daemon running"        sh -c 'grep -l wsdd /proc/[0-9]*/cmdline >/dev/null 2>&1'
fi

echo "=== $PASS passed, $FAIL failed, $SKIP skipped"
exit $FAIL
