#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""Minimal Android boot image (header v0) creator / inspector.

Replacement for the 32-bit x86 'mkbootimg' shipped in the Orange Pi 3G-IoT BSP
(MediaTek flavour, default base 0x10000000). Produces byte-identical images:

    mkbootimg.py --kernel kernel_hexing72_cwet_kk.bin --board 2016.07.04 --output boot.img
    mkbootimg.py --info boot.img

Works with python 2.7 and python 3.
"""
import argparse
import hashlib
import struct
import sys

BOOT_MAGIC = b"ANDROID!"


def pad(data, page):
    rem = len(data) % page
    return data if rem == 0 else data + b"\0" * (page - rem)


def build(args):
    kernel = open(args.kernel, "rb").read()
    ramdisk = open(args.ramdisk, "rb").read() if args.ramdisk else b""
    second = open(args.second, "rb").read() if args.second else b""
    base = args.base
    page = args.pagesize

    sha = hashlib.sha1()
    for blob in (kernel, ramdisk, second):
        sha.update(blob)
        sha.update(struct.pack("<I", len(blob)))
    ident = sha.digest() + b"\0" * 12

    board = args.board.encode("ascii")
    cmdline = args.cmdline.encode("ascii")
    if len(board) > 16 or len(cmdline) > 511:
        raise SystemExit("board name or cmdline too long")

    hdr = BOOT_MAGIC
    hdr += struct.pack("<10I",
                       len(kernel), base + args.kernel_offset,
                       len(ramdisk), base + args.ramdisk_offset,
                       len(second), base + args.second_offset,
                       base + args.tags_offset, page, 0, 0)
    hdr += board + b"\0" * (16 - len(board))
    hdr += cmdline + b"\0" * (512 - len(cmdline))
    hdr += ident
    hdr += b"\0" * 1024  # extra cmdline

    img = pad(hdr, page) + pad(kernel, page)
    if ramdisk:
        img += pad(ramdisk, page)
    if second:
        img += pad(second, page)
    with open(args.output, "wb") as f:
        f.write(img)
    return 0


def info(path):
    d = open(path, "rb").read(2048)
    if d[:8] != BOOT_MAGIC:
        raise SystemExit("not an Android boot image")
    f = struct.unpack("<10I", d[8:48])
    print("kernel_size   %d" % f[0])
    print("kernel_addr   0x%08x" % f[1])
    print("ramdisk_size  %d" % f[2])
    print("ramdisk_addr  0x%08x" % f[3])
    print("second_addr   0x%08x" % f[5])
    print("tags_addr     0x%08x" % f[6])
    print("page_size     %d" % f[7])
    print("board         %s" % d[48:64].rstrip(b"\0").decode("ascii", "replace"))
    print("cmdline       %s" % d[64:576].rstrip(b"\0").decode("ascii", "replace"))
    print("id            %s" % "".join("%02x" % c for c in bytearray(d[576:596])))
    return 0


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    num = lambda s: int(s, 0)
    p.add_argument("--kernel")
    p.add_argument("--ramdisk")
    p.add_argument("--second")
    p.add_argument("--cmdline", default="")
    p.add_argument("--board", default="")
    p.add_argument("--base", type=num, default=0x10000000)
    p.add_argument("--pagesize", type=num, default=2048)
    p.add_argument("--kernel_offset", type=num, default=0x00008000)
    p.add_argument("--ramdisk_offset", type=num, default=0x01000000)
    p.add_argument("--second_offset", type=num, default=0x00f00000)
    p.add_argument("--tags_offset", type=num, default=0x00000100)
    p.add_argument("--output", "-o")
    p.add_argument("--info", metavar="BOOTIMG", help="print the header of an existing image")
    args = p.parse_args()
    if args.info:
        return info(args.info)
    if not args.kernel or not args.output:
        p.error("--kernel and --output are required")
    return build(args)


if __name__ == "__main__":
    sys.exit(main())
