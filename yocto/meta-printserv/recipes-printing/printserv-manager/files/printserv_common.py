"""
printserv_common – shared helpers for the printserv management tools.

* a tiny IPP/1.1-2.0 client (status queries against the local CUPS scheduler)
* CUPS actions through the standard command line tools (run as root they
  authenticate over the local domain socket)
* USB printer discovery / reset through sysfs
* system information (memory, WiFi, addresses ...)
* a PostScript test page generator

Only the Python standard library is used.
"""
import ctypes
import ctypes.util
import glob
import http.client
import os
import re
import socket
import struct
import subprocess
import time

CONF_FILE = "/etc/printserv/printserv.conf"

DEFAULTS = {
    "WEB_PORT": "80",
    "WEB_PUBLIC_STATUS": "no",
    "WEB_ADMIN_GROUPS": "lpadmin sudo",
    "DEFAULT_PRINTER_NAME": "HP_LaserJet_1022",
    "DEFAULT_PRINTER_URI": "usb://HP/LaserJet%201022",
    "DEFAULT_PRINTER_PPD": "/usr/share/ppd/foo2zjs/HP-LaserJet_1022.ppd.gz",
    "DEFAULT_PRINTER_INFO": "HP LaserJet 1022",
    "DEFAULT_PRINTER_LOCATION": "printserv USB",
    "PAPER_SIZE": "A4",
    "AUTO_ADD_PRINTERS": "yes",
    "SMB_PRINT_USER": "print",
    "SMB_PRINT_PASSWORD": "print",
    "WIFI_IFACE": "wlan0",
}


def load_config(path=CONF_FILE):
    """Read a shell style KEY=VALUE file on top of DEFAULTS."""
    cfg = dict(DEFAULTS)
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                key, val = line.split("=", 1)
                val = val.strip()
                if len(val) >= 2 and val[0] == val[-1] and val[0] in "\"'":
                    val = val[1:-1]
                cfg[key.strip()] = val
    except OSError:
        pass
    return cfg


def run(cmd, timeout=60, data=None):
    """Run a command, return (returncode, stdout, stderr) as text."""
    env = dict(os.environ, LANG="C", LC_ALL="C",
               PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
    try:
        p = subprocess.run(cmd, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           timeout=timeout, env=env)
    except FileNotFoundError:
        return 127, "", "%s: not found" % cmd[0]
    except subprocess.TimeoutExpired:
        return 124, "", "%s: timeout" % cmd[0]
    return (p.returncode, p.stdout.decode("utf-8", "replace"),
            p.stderr.decode("utf-8", "replace"))


# ---------------------------------------------------------------------------
# Minimal IPP client
# ---------------------------------------------------------------------------
TAG_OPERATION, TAG_JOB, TAG_END, TAG_PRINTER = 0x01, 0x02, 0x03, 0x04
T_INTEGER, T_BOOLEAN, T_ENUM = 0x21, 0x22, 0x23
T_DATETIME = 0x31
T_TEXT, T_NAME, T_KEYWORD, T_URI = 0x41, 0x42, 0x44, 0x45
T_CHARSET, T_LANGUAGE, T_MIMETYPE = 0x47, 0x48, 0x49

OP_PRINT_JOB = 0x0002
OP_GET_JOBS = 0x000A
OP_GET_PRINTER_ATTRIBUTES = 0x000B
OP_CUPS_GET_DEFAULT = 0x4001
OP_CUPS_GET_PRINTERS = 0x4002

PRINTER_STATES = {3: "idle", 4: "printing", 5: "stopped"}
JOB_STATES = {3: "pending", 4: "held", 5: "processing", 6: "stopped",
              7: "canceled", 8: "aborted", 9: "completed"}


class IPPError(Exception):
    pass


def _ipp_attr(tag, name, value):
    n = name.encode("utf-8")
    return struct.pack(">BH", tag, len(n)) + n + struct.pack(">H", len(value)) + value


def _ipp_encode(tag, value):
    if tag in (T_INTEGER, T_ENUM):
        return struct.pack(">i", int(value))
    if tag == T_BOOLEAN:
        return struct.pack(">B", 1 if value else 0)
    if isinstance(value, bytes):
        return value
    return str(value).encode("utf-8")


def ipp_build_request(op, request_id, attrs=()):
    """attrs: iterable of (tag, name, value-or-list) for the operation group."""
    out = struct.pack(">BBHi", 2, 0, op, request_id) + bytes([TAG_OPERATION])
    out += _ipp_attr(T_CHARSET, "attributes-charset", b"utf-8")
    out += _ipp_attr(T_LANGUAGE, "attributes-natural-language", b"en")
    for tag, name, value in attrs:
        values = value if isinstance(value, (list, tuple)) else [value]
        for i, v in enumerate(values):
            out += _ipp_attr(tag, name if i == 0 else "", _ipp_encode(tag, v))
    return out + bytes([TAG_END])


def _ipp_decode(tag, raw):
    if tag in (T_INTEGER, T_ENUM) and len(raw) == 4:
        return struct.unpack(">i", raw)[0]
    if tag == T_BOOLEAN and len(raw) == 1:
        return raw[0] != 0
    if tag == T_DATETIME and len(raw) == 11:
        y, mo, d, h, mi, s = struct.unpack(">HBBBBB", raw[:7])
        return "%04d-%02d-%02d %02d:%02d:%02d" % (y, mo, d, h, mi, s)
    if tag < 0x40:           # out-of-band / other binary values we do not need
        return None
    return raw.decode("utf-8", "replace")


def ipp_parse_response(data):
    """Return (status_code, [group dicts]); each group has '_tag'."""
    if len(data) < 8:
        raise IPPError("short IPP response")
    status = struct.unpack(">H", data[2:4])[0]
    pos, groups, cur, last = 8, [], None, None
    while pos < len(data):
        tag = data[pos]
        pos += 1
        if tag == TAG_END:
            break
        if tag < 0x10:                       # begin of an attribute group
            cur = {"_tag": tag}
            groups.append(cur)
            last = None
            continue
        nlen = struct.unpack(">H", data[pos:pos + 2])[0]
        pos += 2
        name = data[pos:pos + nlen].decode("utf-8", "replace")
        pos += nlen
        vlen = struct.unpack(">H", data[pos:pos + 2])[0]
        pos += 2
        value = _ipp_decode(tag, data[pos:pos + vlen])
        pos += vlen
        if cur is None:
            cur = {"_tag": 0}
            groups.append(cur)
        if nlen == 0:                        # additional value of the last attribute
            if last is not None:
                if not isinstance(cur[last], list):
                    cur[last] = [cur[last]]
                cur[last].append(value)
            continue
        cur[name] = value
        last = name
    return status, groups


def ipp_request(path, op, attrs=(), body=b"", host="localhost", port=631, timeout=10):
    req = ipp_build_request(op, int(time.time()) & 0x7fffffff, attrs) + body
    conn = http.client.HTTPConnection(host, port, timeout=timeout)
    try:
        conn.request("POST", path, body=req, headers={"Content-Type": "application/ipp"})
        resp = conn.getresponse()
        data = resp.read()
        if resp.status != 200:
            raise IPPError("HTTP %d from CUPS" % resp.status)
    except (OSError, http.client.HTTPException) as exc:
        raise IPPError("cannot reach CUPS: %s" % exc)
    finally:
        conn.close()
    status, groups = ipp_parse_response(data)
    if status >= 0x0400 and status != 0x0406:   # 0x0406 = client-error-not-found
        raise IPPError("IPP status 0x%04x" % status)
    return status, groups


def _as_list(v):
    if v is None:
        return []
    return v if isinstance(v, list) else [v]


PRINTER_ATTRS = ["printer-name", "printer-state", "printer-state-reasons",
                 "printer-state-message", "printer-is-accepting-jobs", "device-uri",
                 "printer-make-and-model", "printer-info", "printer-location",
                 "queued-job-count", "printer-is-shared", "printer-uri-supported",
                 "printer-state-change-time"]

JOB_ATTRS = ["job-id", "job-name", "job-originating-user-name", "job-state",
             "job-state-reasons", "job-printer-uri", "job-k-octets", "time-at-creation",
             "time-at-processing", "time-at-completed", "job-printer-state-message",
             "job-media-sheets-completed", "job-originating-host-name"]


def cups_get_printers():
    _, groups = ipp_request("/", OP_CUPS_GET_PRINTERS,
                            [(T_KEYWORD, "requested-attributes", PRINTER_ATTRS)])
    printers = []
    for g in groups:
        if g["_tag"] != TAG_PRINTER or "printer-name" not in g:
            continue
        reasons = [r for r in _as_list(g.get("printer-state-reasons")) if r and r != "none"]
        printers.append({
            "name": g.get("printer-name"),
            "state": PRINTER_STATES.get(g.get("printer-state"), "unknown"),
            "reasons": reasons,
            "message": g.get("printer-state-message") or "",
            "accepting": bool(g.get("printer-is-accepting-jobs")),
            "shared": bool(g.get("printer-is-shared")),
            "device_uri": g.get("device-uri") or "",
            "make_model": g.get("printer-make-and-model") or "",
            "info": g.get("printer-info") or "",
            "location": g.get("printer-location") or "",
            "queued": g.get("queued-job-count") or 0,
        })
    return printers


def cups_get_default():
    try:
        _, groups = ipp_request("/", OP_CUPS_GET_DEFAULT,
                                [(T_KEYWORD, "requested-attributes", ["printer-name"])])
    except IPPError:
        return None
    for g in groups:
        if g["_tag"] == TAG_PRINTER:
            return g.get("printer-name")
    return None


def cups_get_jobs(which="not-completed", limit=50):
    _, groups = ipp_request("/", OP_GET_JOBS, [
        (T_URI, "printer-uri", "ipp://localhost/"),
        (T_KEYWORD, "which-jobs", which),
        (T_INTEGER, "limit", limit),
        (T_KEYWORD, "requested-attributes", JOB_ATTRS),
    ])
    jobs = []
    for g in groups:
        if g["_tag"] != TAG_JOB or "job-id" not in g:
            continue
        puri = g.get("job-printer-uri") or ""
        jobs.append({
            "id": g.get("job-id"),
            "name": g.get("job-name") or "",
            "user": g.get("job-originating-user-name") or "",
            "host": g.get("job-originating-host-name") or "",
            "state": JOB_STATES.get(g.get("job-state"), "unknown"),
            "reasons": [r for r in _as_list(g.get("job-state-reasons")) if r and r != "none"],
            "printer": puri.rsplit("/", 1)[-1],
            "size_kb": g.get("job-k-octets") or 0,
            "created": g.get("time-at-creation") or 0,
            "completed": g.get("time-at-completed") or 0,
            "sheets": g.get("job-media-sheets-completed") or 0,
            "message": g.get("job-printer-state-message") or "",
        })
    jobs.sort(key=lambda j: j["id"], reverse=(which == "completed"))
    return jobs


# ---------------------------------------------------------------------------
# CUPS actions (command line tools, run as root -> authorised via domain socket)
# ---------------------------------------------------------------------------
_NAME_RE = re.compile(r"^[A-Za-z0-9_.@-]{1,127}$")


def valid_printer_name(name):
    return bool(name) and bool(_NAME_RE.match(name))


def cancel_job(job_id):
    return run(["cancel", str(int(job_id))])


def cancel_all_jobs(printer):
    if not valid_printer_name(printer):
        return 2, "", "invalid printer name"
    return run(["cancel", "-a", printer])


def pause_printer(printer):
    return run(["cupsdisable", "-r", "Paused from printserv web interface", printer])


def resume_printer(printer):
    rc, out, err = run(["cupsenable", printer])
    run(["cupsaccept", printer])
    return rc, out, err


def print_file(printer, data, title):
    if not valid_printer_name(printer):
        return 2, "", "invalid printer name"
    return run(["lp", "-d", printer, "-t", title, "-"], data=data)


def restart_cups():
    return run(["/etc/init.d/cups", "restart"], timeout=60)


def reset_printer(printer, device_uri=""):
    """Cancel all jobs, re-enumerate the USB printer and re-enable the queue."""
    log = []
    if not valid_printer_name(printer):
        return False, ["invalid printer name"]
    rc, _, err = run(["cancel", "-a", printer])
    log.append("cancel all jobs: %s" % ("ok" if rc == 0 else err.strip() or rc))
    run(["cupsdisable", "-c", printer])
    if device_uri.startswith("usb:"):
        for dev in usb_printers():
            ok = usb_reset(dev["path"])
            log.append("USB re-enumerate %s %s: %s" % (dev["id"], dev["product"], "ok" if ok else "failed"))
        time.sleep(2)
    rc, _, err = run(["cupsenable", printer])
    log.append("enable queue: %s" % ("ok" if rc == 0 else err.strip() or rc))
    run(["cupsaccept", printer])
    return True, log


# ---------------------------------------------------------------------------
# USB
# ---------------------------------------------------------------------------
def _read(path, default=""):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read().strip()
    except OSError:
        return default


def usb_devices():
    devs = []
    for path in sorted(glob.glob("/sys/bus/usb/devices/*")):
        base = os.path.basename(path)
        if ":" in base or not os.path.exists(os.path.join(path, "idVendor")):
            continue
        ifclasses = set()
        for ifpath in glob.glob(os.path.join(path, base + ":*")):
            ifclasses.add(_read(os.path.join(ifpath, "bInterfaceClass")))
        devs.append({
            "path": path,
            "bus_id": base,
            "id": "%s:%s" % (_read(os.path.join(path, "idVendor")), _read(os.path.join(path, "idProduct"))),
            "manufacturer": _read(os.path.join(path, "manufacturer")),
            "product": _read(os.path.join(path, "product")),
            "serial": _read(os.path.join(path, "serial")),
            "is_hub": _read(os.path.join(path, "bDeviceClass")) == "09",
            "is_printer": "07" in ifclasses,
            "speed": _read(os.path.join(path, "speed")),
        })
    return devs


def usb_printers():
    return [d for d in usb_devices() if d["is_printer"]]


def usb_reset(path):
    """Logically unplug/replug a USB device (sysfs 'authorized' toggle)."""
    auth = os.path.join(path, "authorized")
    try:
        with open(auth, "w") as f:
            f.write("0")
        time.sleep(1)
        with open(auth, "w") as f:
            f.write("1")
        return True
    except OSError:
        return False


# ---------------------------------------------------------------------------
# System information
# ---------------------------------------------------------------------------
def meminfo():
    info = {}
    for line in _read("/proc/meminfo").splitlines():
        parts = line.split()
        if len(parts) >= 2:
            info[parts[0].rstrip(":")] = int(parts[1])
    total = info.get("MemTotal", 0)
    avail = info.get("MemAvailable",
                     info.get("MemFree", 0) + info.get("Buffers", 0) + info.get("Cached", 0))
    return {"total_kb": total, "available_kb": avail,
            "swap_total_kb": info.get("SwapTotal", 0), "swap_free_kb": info.get("SwapFree", 0)}


def uptime_seconds():
    try:
        return int(float(_read("/proc/uptime", "0").split()[0]))
    except (ValueError, IndexError):
        return 0


def fmt_duration(sec):
    d, rem = divmod(int(sec), 86400)
    h, rem = divmod(rem, 3600)
    m, _ = divmod(rem, 60)
    return ("%dd " % d if d else "") + "%dh %02dm" % (h, m)


def disk_usage(path="/"):
    try:
        st = os.statvfs(path)
    except OSError:
        return {"total_mb": 0, "free_mb": 0}
    return {"total_mb": st.f_blocks * st.f_frsize // 1048576,
            "free_mb": st.f_bavail * st.f_frsize // 1048576}


def temperature_c():
    temps = []
    for zone in glob.glob("/sys/class/thermal/thermal_zone*/temp"):
        try:
            t = int(_read(zone, "0"))
        except ValueError:
            continue
        if t > 1000:
            t //= 1000
        if 0 < t < 150:
            temps.append(t)
    return max(temps) if temps else None


def ipv4_addresses():
    rc, out, _ = run(["ip", "-o", "-4", "addr", "show"], timeout=5)
    addrs = []
    if rc == 0:
        for line in out.splitlines():
            m = re.search(r"^\d+:\s+(\S+)\s+inet\s+([0-9.]+)/(\d+)", line)
            if m and m.group(1) != "lo":
                addrs.append({"iface": m.group(1), "addr": m.group(2), "prefix": m.group(3)})
    return addrs


def wifi_status(iface="wlan0"):
    st = {"iface": iface, "present": os.path.isdir("/sys/class/net/" + iface)}
    rc, out, _ = run(["wpa_cli", "-i", iface, "status"], timeout=5)
    if rc == 0:
        for line in out.splitlines():
            if "=" in line:
                k, v = line.split("=", 1)
                if k in ("ssid", "wpa_state", "ip_address", "freq", "key_mgmt", "bssid"):
                    st[k] = v
    for line in _read("/proc/net/wireless").splitlines()[2:]:
        parts = line.split()
        if parts and parts[0].rstrip(":") == iface and len(parts) >= 4:
            st["link_quality"] = parts[2].rstrip(".")
            st["signal_dbm"] = parts[3].rstrip(".")
    return st


SERVICES = [("cupsd", "CUPS print spooler"), ("smbd", "Samba (Windows sharing)"),
            ("nmbd", "NetBIOS name service"), ("avahi-daemon", "mDNS / IPP discovery"),
            ("wsdd", "Windows network discovery"), ("wpa_supplicant", "WiFi client"),
            ("sshd", "SSH server")]


def _running_commands():
    names = set()
    for d in glob.glob("/proc/[0-9]*"):
        cmd = _read(os.path.join(d, "cmdline")).replace("\0", " ")
        comm = _read(os.path.join(d, "comm"))
        if comm:
            names.add(comm)
        for tok in cmd.split()[:3]:
            names.add(os.path.basename(tok))
    return names


def services_status():
    running = _running_commands()
    return [{"name": n, "desc": d, "running": (n in running) or (n == "wsdd" and "wsdd" in running)}
            for n, d in SERVICES]


def system_status():
    un = os.uname()
    return {
        "hostname": socket.gethostname(),
        "kernel": "%s %s" % (un.sysname, un.release),
        "machine": un.machine,
        "uptime": fmt_duration(uptime_seconds()),
        "load": _read("/proc/loadavg", "0 0 0").split()[:3],
        "memory": meminfo(),
        "disk": disk_usage("/"),
        "temperature_c": temperature_c(),
        "addresses": ipv4_addresses(),
        "time": time.strftime("%Y-%m-%d %H:%M:%S %Z"),
        "distro": _read("/etc/printserv-release", "printserv"),
    }


# ---------------------------------------------------------------------------
# Authentication against /etc/shadow (libcrypt)
# ---------------------------------------------------------------------------
_libcrypt = None


def _crypt(password, setting):
    global _libcrypt
    if _libcrypt is None:
        name = ctypes.util.find_library("crypt") or "libcrypt.so.1"
        _libcrypt = ctypes.CDLL(name)
        _libcrypt.crypt.restype = ctypes.c_char_p
        _libcrypt.crypt.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
    res = _libcrypt.crypt(password.encode("utf-8"), setting.encode("utf-8"))
    return res.decode("utf-8") if res else ""


def user_groups(user):
    groups = set()
    try:
        with open("/etc/group", encoding="utf-8") as f:
            for line in f:
                parts = line.strip().split(":")
                if len(parts) >= 4 and user in parts[3].split(","):
                    groups.add(parts[0])
    except OSError:
        pass
    return groups


def check_password(user, password, admin_groups=("lpadmin", "sudo")):
    if not user or not password or ":" in user:
        return False
    if user != "root" and not (user_groups(user) & set(admin_groups)):
        return False
    try:
        with open("/etc/shadow", encoding="utf-8") as f:
            for line in f:
                parts = line.split(":")
                if parts[0] == user:
                    hashed = parts[1]
                    if not hashed or hashed[0] in "!*":
                        return False
                    import hmac
                    return hmac.compare_digest(_crypt(password, hashed), hashed)
    except OSError:
        return False
    return False


# ---------------------------------------------------------------------------
# PostScript test page
# ---------------------------------------------------------------------------
def _ps_str(s):
    s = s.encode("latin-1", "replace").decode("latin-1")
    return "(" + s.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)") + ")"


def make_testpage(printer, extra_lines=()):
    st = system_status()
    lines = [
        "Printer queue:  %s" % printer,
        "Print server:   %s (%s)" % (st["hostname"], ", ".join(a["addr"] for a in st["addresses"]) or "no IP"),
        "Date:           %s" % st["time"],
        "System:         %s, %s" % (st["distro"], st["kernel"]),
        "Uptime:         %s" % st["uptime"],
    ] + list(extra_lines)
    body = "\n".join("%s show_line" % _ps_str(l) for l in lines)
    return ("""%%!PS-Adobe-3.0
%%%%Title: printserv test page
%%%%Creator: printserv
%%%%Pages: 1
%%%%EndComments
%%%%Page: 1 1
/W currentpagedevice /PageSize get 0 get def
/H currentpagedevice /PageSize get 1 get def
/M 36 def
/y H M sub 70 sub def
/show_line { M 18 add y moveto show /y y 16 sub def } def
1.5 setlinewidth
M M W M 2 mul sub H M 2 mul sub rectstroke
/Helvetica-Bold findfont 26 scalefont setfont
M 18 add H M sub 44 sub moveto (printserv test page) show
/Courier findfont 11 scalefont setfont
%s
/y y 20 sub def
/Helvetica findfont 11 scalefont setfont
(If you can read this page, the printer, its driver and the print server work.) show_line
/y y 10 sub def
%% gray ramp
0 1 10 { /i exch def 1 i 10 div sub setgray
  M 18 add i 40 mul add y 40 sub 36 36 rectfill
  0 setgray M 18 add i 40 mul add y 40 sub 36 36 rectstroke } for
/y y 70 sub def
%% concentric circles and fan of lines
0.5 setlinewidth 0 setgray
/cx W 2 div def /cy y 120 sub def
10 10 110 { cx cy 3 -1 roll 0 360 arc stroke } for
0 15 345 { gsave cx cy translate rotate 0 0 moveto 130 0 lineto stroke grestore } for
%% fine line test
/y cy 160 sub def
0.1 0.2 1.1 { setlinewidth M 18 add y moveto W M 2 mul sub 36 sub 0 rlineto stroke /y y 8 sub def } for
%% mm ruler along the bottom edge
0.4 setlinewidth
0 1 W M 2 mul sub 72 div 25.4 mul cvi { /k exch def
  M k 72 mul 25.4 div add M moveto 0 k 10 mod 0 eq { 12 } { k 5 mod 0 eq { 8 } { 4 } ifelse } ifelse rlineto stroke } for
/Helvetica findfont 8 scalefont setfont
M 4 add M 16 add moveto (mm) show
showpage
%%%%EOF
""" % body).encode("latin-1")
