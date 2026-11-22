#!/usr/bin/env python3
"""repack.py in.mbn out.elf [patch.bin@hexaddr ...] : extract LOAD segment(s) of a signed
Qualcomm ELF into a plain ELF (optionally patching bytes) for re-signing with qtestsign."""
import struct, sys
d = bytearray(open(sys.argv[1], "rb").read())
e_entry, e_phoff = struct.unpack_from("<QQ", d, 0x18)
e_phentsize, e_phnum = struct.unpack_from("<HH", d, 0x36)
segs = []
for i in range(e_phnum):
    p_type, p_flags, p_off, p_va, p_pa, p_fsz, p_msz, p_align = struct.unpack_from("<IIQQQQQQ", d, e_phoff + i * e_phentsize)
    if p_type == 1:
        segs.append([p_flags, p_va, p_pa, bytearray(d[p_off:p_off + p_fsz]), p_msz, p_align])
for spec in sys.argv[3:]:
    f, a = spec.split("@"); a = int(a, 16); b = open(f, "rb").read()
    for s in segs:
        if s[1] <= a and a + len(b) <= s[1] + len(s[3]):
            s[3][a - s[1]:a - s[1] + len(b)] = b; print(f"patched {len(b)} B at {a:#x}"); break
    else:
        sys.exit(f"patch {spec} outside file-backed segment")
out = bytearray(0x1000)
phdrs = b""
off = 0x1000
for fl, va, pa, data, msz, al in segs:
    phdrs += struct.pack("<IIQQQQQQ", 1, fl, off, va, pa, len(data), msz, al)
    out += data; off += len(data)
    out += b"\0" * (-len(out) % 0x1000); off = len(out)
ehdr = bytearray(d[:64]); struct.pack_into("<QQQ", ehdr, 0x18, e_entry, 64, 0)
struct.pack_into("<HHHHHH", ehdr, 0x34, 64, 56, len(segs), 64, 0, 0)
pass  # keep original OSABI
out[:64] = ehdr; out[64:64 + len(phdrs)] = phdrs
open(sys.argv[2], "wb").write(out)
print("segments:", [(hex(s[1]), hex(len(s[3])), hex(s[4])) for s in segs])
