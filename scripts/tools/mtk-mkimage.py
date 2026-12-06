#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""Prepend the 512-byte MediaTek image header to a binary.

Replacement for mediatek/build/tools/mkimage (x86-only binary) from the MT6572 BSP:
    mkimage <input> <NAME> > <output>

Header layout (little endian):
    u32  magic   = 0x58881688
    u32  size    = length of the payload
    char name[32]  (e.g. "KERNEL", "ROOTFS", "LOGO"), zero padded
    0xFF padding up to 512 bytes
Works with python 2.7 and python 3.
"""
import struct
import sys


def mtk_header(payload_len, name):
    name = name.encode("ascii") if not isinstance(name, bytes) else name
    if len(name) > 32:
        raise ValueError("name too long")
    hdr = struct.pack("<II", 0x58881688, payload_len) + name + b"\0" * (32 - len(name))
    return hdr + b"\xff" * (512 - len(hdr))


def main(argv):
    if len(argv) != 3:
        sys.stderr.write("usage: %s <input> <NAME> > output\n" % argv[0])
        return 1
    with open(argv[1], "rb") as f:
        data = f.read()
    out = getattr(sys.stdout, "buffer", sys.stdout)
    out.write(mtk_header(len(data), argv[2]))
    out.write(data)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
