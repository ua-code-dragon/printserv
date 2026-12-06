#!/usr/bin/env python3
"""
Run mtkclient's mtk.py with two in-memory adjustments for macOS serial-port mode.
mtkclient itself is not modified.

1. Only MediaTek USB ids (0x0E8D) in the device table. mtkclient's default table also contains
   generic USB-serial adapters (FTDI, CH34x, CP210x) for some IoT chips; with
   "--serialport DETECT" it would pick the adapter used as the board's debug console instead
   of the preloader's /dev/cu.usbmodem* port.
2. Serial-port mode (Port.cdc is a SerialClass) only:
   - preloader start-command handshake as the MT6572 preloader implements it (mtkclient's
     serial handshake gets out of step with the preloader's "READY" announcements);
   - after a successful preloader handshake, discard (and log) bytes still waiting in the
     input buffer; the libusb path does this ("Discard any stale data"), the serial path
     does not, so a leftover byte can make the first command echo fail ("Sync error");
   - command echoes wait up to 0.5 s instead of 20 ms (USB CDC latency on macOS);
   - a vanished port (board unplugged) is closed and detected again instead of looping;
   - reads without explicit timeout wait up to 2 s (legacy DA stage 2 / DRAM init).
   Set PRINTSERV_MTK_NOPATCH=1 to disable 2.

  MTK_DIR=<mtkclient checkout> <mtkclient venv python> mtk-run.py <mtk.py arguments>
"""
import os
import runpy
import sys
import time
from struct import pack

mtk_dir = os.environ["MTK_DIR"]
sys.path.insert(0, mtk_dir)
os.chdir(mtk_dir)

from mtkclient.config import usb_ids  # noqa: E402  (same dict object that mtk_class imports)

for vid in list(usb_ids.default_ids):
    if vid != 0x0E8D:
        del usb_ids.default_ids[vid]

if not os.environ.get("PRINTSERV_MTK_NOPATCH"):
    from mtkclient.Library import Port as portmod  # noqa: E402
    from mtkclient.Library.Connection.seriallib import SerialClass  # noqa: E402

    _orig_handshake = portmod.Port.run_serial_handshake
    _orig_echo = portmod.Port.echo

    def preloader_handshake(self):
        """Start-command handshake as the MT6572 preloader implements it
        (preloader src/core/handshake_usb.c usb_listen(), download.c
        usbdl_check_start_command()): while the port is open (DTR) the preloader sends
        "READY" every 20 ms; the first 0xA0 only switches it into the download handler
        (no answer); then it expects A0 0A 50 05 and answers each byte with its inverse
        (a wrong byte is answered with byte+1 and the sequence restarts), 300 ms timeout."""
        d = self.cdc.device

        def flush_in():
            # mtkclient replaces device.reset_input_buffer with an unbound function, so flush
            # with termios directly and drain what is already buffered by pyserial
            try:
                import termios
                termios.tcflush(d.fd, termios.TCIFLUSH)
            except Exception:
                pass
            n = d.in_waiting
            if n:
                d.read(n)

        try:
            d.timeout = 0.1
            d.write(b"\xa0")                  # enter the download handler
            d.flush()
            time.sleep(0.01)
            flush_in()                         # drop the "READY" announcements
            for attempt in range(8):
                for b in (0xA0, 0x0A, 0x50, 0x05):
                    d.write(bytes([b]))
                    r = d.read(1)
                    if len(r) != 1 or r[0] != (~b & 0xFF):
                        self.info("printserv: handshake 0x%02x -> %s, retry"
                                  % (b, r.hex() if r else "no answer"))
                        break
                else:
                    self.info("Device detected :) (printserv preloader handshake, attempt %d)" % (attempt + 1))
                    return True
                time.sleep(0.005)
                flush_in()
        except Exception as err:
            self.info("printserv: handshake error: %s" % err)
        return False

    def run_serial_handshake(self):
        # mtkclient keeps a vanished /dev/cu.usbmodem* "connected" and then loops forever
        # without detecting the port of the next connection: close it and detect again.
        dev = getattr(self.cdc, "device", None)
        port = getattr(dev, "port", None) if dev is not None else None
        if port and not os.path.exists(port):
            self.info("printserv: %s disappeared - waiting for the next connection" % port)
            try:
                self.cdc.close()
            except Exception:
                pass
            self.cdc.connected = False
            time.sleep(0.05)
            return False
        if isinstance(self.cdc, SerialClass) and self.cdc.connected and self.cdc.device is not None:
            ok = preloader_handshake(self)
        else:
            ok = _orig_handshake(self)
        if ok and isinstance(self.cdc, SerialClass) and self.cdc.device is not None:
            time.sleep(0.05)
            try:
                n = self.cdc.device.in_waiting
                stale = self.cdc.device.read(n) if n else b""
                self.info("printserv: %d stale byte(s) after handshake discarded%s"
                          % (len(stale), (": " + stale[:32].hex()) if stale else ""))
            except Exception as err:  # never break the connection because of this
                self.info("printserv: could not flush input: %s" % err)
        return ok

    def echo(self, data):
        if not isinstance(self.cdc, SerialClass):
            return _orig_echo(self, data)
        if isinstance(data, int):
            data = pack(">I", data)
        if isinstance(data, bytes):
            data = [data]
        for val in data:
            self.usbwrite(val)
            tmp = self.usbread(len(val), maxtimeout=500)
            if val != tmp:
                self.info("printserv: echo mismatch, sent %s got %s" % (bytes(val).hex(), bytes(tmp).hex()))
                return False
        return True

    _orig_usbread = SerialClass.usbread

    def usbread(self, resplen=None, maxtimeout=0, timeout=0, w_max_packet_size=None):
        # serial reads without an explicit timeout give up after 0.02 s (1 byte) or 0.25 s
        # (more bytes); the legacy DA needs longer, e.g. for the stage 2 DRAM status after
        # DRAM init ("Didn't receive Stage2 dram info"). Wait up to 2 s for awaited data.
        if resplen and not maxtimeout and not timeout:
            maxtimeout = 2000  # ms
        return _orig_usbread(self, resplen, maxtimeout=maxtimeout, timeout=timeout,
                             w_max_packet_size=w_max_packet_size)

    portmod.Port.run_serial_handshake = run_serial_handshake
    portmod.Port.echo = echo
    SerialClass.usbread = usbread

sys.argv = [os.path.join(mtk_dir, "mtk.py")] + sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")
