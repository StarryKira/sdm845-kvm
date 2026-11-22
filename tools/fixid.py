#!/usr/bin/env python3
"""fixid.py file.mbn image_id : set MBN v5 hash segment image_id (not covered by hashes)."""
import struct, sys
d = bytearray(open(sys.argv[1], "rb").read())
ph = struct.unpack_from("<Q", d, 0x20)[0]
for i in range(struct.unpack_from("<H", d, 0x38)[0]):
    t, f, o = struct.unpack_from("<IIQ", d, ph + i * 56)
    if t == 0 and (f >> 24) & 7 == 2:  # hash segment
        struct.pack_into("<I", d, o, int(sys.argv[2], 0)); break
open(sys.argv[1], "wb").write(d)
