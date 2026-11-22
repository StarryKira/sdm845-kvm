#!/usr/bin/env python3
"""mkshim.py shim.bin kernel-Image out-Image : prepend el2shim to an arm64 Image."""
import struct, sys
shim = bytearray(open(sys.argv[1], "rb").read())
kern = open(sys.argv[2], "rb").read()
assert kern[0x38:0x3c] == b"ARM\x64", "kernel is not an uncompressed arm64 Image"
k_size = struct.unpack_from("<Q", kern, 0x10)[0]
k_flags = struct.unpack_from("<Q", kern, 0x18)[0]
assert k_size, "kernel image_size is 0"
OFF = 0x200000
assert len(shim) <= OFF
struct.pack_into("<Q", shim, 0x10, OFF + k_size)
struct.pack_into("<Q", shim, 0x18, (k_flags & ~0x6) | 0x2 | 0x8)  # LE, 4K, anywhere
out = bytes(shim) + b"\0" * (OFF - len(shim)) + kern
open(sys.argv[3], "wb").write(out)
print(f"shim {len(shim)} B, kernel image_size {k_size:#x}, total {len(out)} B")
