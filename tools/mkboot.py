#!/usr/bin/env python3
"""Rebuild an Android boot image (header v0) from a template.

The template supplies the header (addresses, page size, cmdline) and, unless
--ramdisk is given, the ramdisk. The kernel field is replaced (for this board:
gzip(el2shim+Image) followed by the DTB, which ABL reads as an appended DTB).

  mkboot.py --template boot_a.img --kernel kernel-field.bin [--ramdisk initrd.img]
            [--cmdline "..."] --out boot_a.new.img
"""
import argparse
import hashlib
import struct
import sys

ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ap.add_argument("--template", required=True)
ap.add_argument("--kernel", required=True, help="new kernel field (Image.gz + appended DTB)")
ap.add_argument("--ramdisk", help="new ramdisk (default: keep the template's)")
ap.add_argument("--cmdline", help="new cmdline (default: keep the template's)")
ap.add_argument("--out", required=True)
a = ap.parse_args()

d = open(a.template, "rb").read()
if d[:8] != b"ANDROID!":
    sys.exit("template is not an Android boot image")
ks, ka, rs, ra, ss, sa, ta, ps, hv = struct.unpack_from("<9I", d, 8)
if hv != 0 or ss != 0:
    sys.exit(f"only header v0 without second stage is supported (v{hv}, second={ss})")


def pad(n):
    return (-n) % ps


roff = ps + ks + pad(ks)
ramdisk = open(a.ramdisk, "rb").read() if a.ramdisk else d[roff:roff + rs]
kern = open(a.kernel, "rb").read()

hdr = bytearray(d[:ps])
struct.pack_into("<I", hdr, 8, len(kern))
struct.pack_into("<I", hdr, 16, len(ramdisk))
if a.cmdline is not None:
    c = a.cmdline.encode()
    if len(c) > 511:
        sys.exit("cmdline longer than 511 bytes (extra_cmdline not supported here)")
    hdr[64:576] = c.ljust(512, b"\0")

sha = hashlib.sha1()  # same id as AOSP mkbootimg (v0)
for blob in (kern, ramdisk, b""):
    sha.update(blob)
    sha.update(struct.pack("<I", len(blob)))
hdr[576:608] = sha.digest().ljust(32, b"\0")

out = bytes(hdr) + kern + b"\0" * pad(len(kern)) + ramdisk + b"\0" * pad(len(ramdisk))
open(a.out, "wb").write(out)
print(f"kernel {ks:#x} -> {len(kern):#x}, ramdisk {rs:#x} -> {len(ramdisk):#x}, total {len(out):#x}")
