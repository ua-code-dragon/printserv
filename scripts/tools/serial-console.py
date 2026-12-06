#!/usr/bin/env python3
"""
Minimal serial console helper for the printserv board (macOS/Linux, Python stdlib only).

  serial-console.py [--port P] [--baud 921600] [--quiet] read SECONDS
  serial-console.py [--port P] [--baud 921600] [--quiet] send TEXT [SECONDS]
  serial-console.py [--port P] [--baud 921600] log FILE SECONDS
  serial-console.py [--port P] [--baud 921600] upload LOCAL REMOTE

  read  - print what the board sends for SECONDS
  send  - send TEXT followed by Enter (\\r), then print the output for SECONDS (default 3)
          ("\\x03" in TEXT sends Ctrl-C, "\\n" another Enter)
  log   - write everything for SECONDS to FILE (boot log capture)
  upload - copy LOCAL to REMOTE on the board (a logged-in shell prompt is needed; REMOTE must
          be writable by that user, e.g. /tmp/...): base64 lines into "cat", decoded with
          python3 on the board, then the SHA-256 is compared. Exit code 0 = identical copy.
  --quiet  hide the MT6572 deep idle debug lines in read/send output (counted instead)

Default port: $PRINTSERV_SERIAL or the first /dev/cu.usbserial-* / /dev/ttyUSB*.
"""
import argparse
import base64
import fcntl
import hashlib
import glob
import os
import re
import select
import struct
import sys
import termios
import time

NOISE = re.compile(r"deepidle VER|PCM_EVENT_REG_STA|PCM_R(9|12|13) =|CPU WAKE UP BY|timer_left=|"
                   r"0xf0008000=|dpidle_wdt_val|\[WDT\] (suspend|resume)|\[SPM\] (Deep Idle|WDT) with")


def default_port():
    if os.environ.get("PRINTSERV_SERIAL"):
        return os.environ["PRINTSERV_SERIAL"]
    ports = sorted(glob.glob("/dev/cu.usbserial-*")) + sorted(glob.glob("/dev/ttyUSB*"))
    return ports[0] if ports else None


def open_port(port, baud):
    fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attrs = termios.tcgetattr(fd)
    iflag, oflag, cflag, lflag, ispeed, ospeed, cc = attrs
    iflag = 0
    oflag = 0
    lflag = 0
    cflag = termios.CS8 | termios.CREAD | termios.CLOCAL
    cc[termios.VMIN] = 0
    cc[termios.VTIME] = 0
    std = getattr(termios, "B%d" % baud, None)
    speed = std if std is not None else termios.B38400
    termios.tcsetattr(fd, termios.TCSANOW, [iflag, oflag, cflag, lflag, speed, speed, cc])
    if std is None:
        if sys.platform == "darwin":
            IOSSIOSPEED = 0x80085402  # _IOW('T', 2, speed_t), speed_t = unsigned long
            fcntl.ioctl(fd, IOSSIOSPEED, struct.pack("L", baud))
        else:
            raise SystemExit("baud rate %d needs B%d in termios" % (baud, baud))
    termios.tcflush(fd, termios.TCIOFLUSH)
    return fd


def pump(fd, seconds, out, quiet=False):
    end = time.time() + seconds
    buf, hidden = b"", 0
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.2)
        if not r:
            continue
        try:
            data = os.read(fd, 4096)
        except BlockingIOError:
            continue
        if not data:
            continue
        if out is not None and not quiet:
            out.write(data)
            out.flush()
            continue
        buf += data
        while b"\n" in buf:
            line, buf = buf.split(b"\n", 1)
            text = line.decode("utf-8", "replace")
            if NOISE.search(text):
                hidden += 1
            else:
                out.write((text + "\n").encode())
                out.flush()
    if buf and out is not None:
        out.write(buf)
    if quiet:
        out.write(("\n[serial-console: %d deep idle debug lines hidden]\n" % hidden).encode())
        out.flush()


def collect(fd, seconds):
    end, data = time.time() + seconds, b""
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.1)
        if r:
            try:
                data += os.read(fd, 4096)
            except BlockingIOError:
                pass
    return data


def upload(fd, local, remote):
    data = open(local, "rb").read()
    digest = hashlib.sha256(data).hexdigest()
    b64 = remote + ".b64"
    os.write(fd, b"\x03")                       # clean prompt line
    collect(fd, 0.5)
    os.write(fd, ("stty -echo; cat > %s\r" % b64).encode())
    collect(fd, 0.8)
    lines = base64.encodebytes(data).splitlines()
    for line in lines:                           # paced: the board's UART has no flow control
        os.write(fd, line + b"\n")
        time.sleep(0.015)
        collect(fd, 0.0)
    os.write(fd, b"\x04")                       # Ctrl-D at line start = end of file for cat
    collect(fd, 0.8)
    os.write(fd, b"stty echo\r")
    collect(fd, 0.5)
    cmd = ("python3 -c 'import base64,sys; open(sys.argv[2],\"wb\").write(base64.b64decode("
           "open(sys.argv[1]).read())); print(\"UPLOAD-SHA\", __import__(\"hashlib\").sha256("
           "open(sys.argv[2],\"rb\").read()).hexdigest())' %s %s; rm -f %s\r" % (b64, remote, b64))
    os.write(fd, cmd.encode())
    out = collect(fd, 6).decode("utf-8", "replace")
    got = None
    for line in out.splitlines():
        if line.startswith("UPLOAD-SHA "):
            got = line.split()[1].strip()
    ok = got == digest
    print("upload %s -> %s: %d bytes, %d lines, sha256 %s %s" % (
        local, remote, len(data), len(lines), digest[:16], "OK" if ok else "MISMATCH (board: %s)" % got))
    return 0 if ok else 1


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", default=default_port())
    ap.add_argument("--baud", type=int, default=921600)
    ap.add_argument("--quiet", action="store_true")
    ap.add_argument("cmd", choices=["read", "send", "log", "upload"])
    ap.add_argument("args", nargs="*")
    a = ap.parse_args()
    if not a.port:
        raise SystemExit("no serial port found (use --port)")
    fd = open_port(a.port, a.baud)
    out = sys.stdout.buffer
    if a.cmd == "read":
        pump(fd, float(a.args[0]) if a.args else 5, out, a.quiet)
    elif a.cmd == "send":
        text = a.args[0].encode().decode("unicode_escape")
        os.write(fd, text.encode() + b"\r")
        pump(fd, float(a.args[1]) if len(a.args) > 1 else 3, out, a.quiet)
    elif a.cmd == "log":
        with open(a.args[0], "ab") as f:
            pump(fd, float(a.args[1]), f)
    elif a.cmd == "upload":
        rc = upload(fd, a.args[0], a.args[1])
        os.close(fd)
        sys.exit(rc)
    os.close(fd)


if __name__ == "__main__":
    main()
