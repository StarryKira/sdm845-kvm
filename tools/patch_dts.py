#!/usr/bin/env python3
"""patch_dts.py in.dts out.dts : DT fixups for running Linux at EL2 without QHEE services.
 - cpufreq-hw: drop LMh throttle interrupts (LMh SCM calls fail without QHEE)
 - disable both LMh nodes
 - add cpufreq cooling-maps to cpu thermal zones (upstream relies on LMh instead)
Phandles are specific to the TurboX SDA845 turbox.dtb (CPU0=0x19, CPU4=0x1d)."""
import re
import sys

s = open(sys.argv[1]).read()


def node_span(text, header):
    """Return (start, end) of a node at 2-tab indentation, end = index of its closing line."""
    i = text.index(header)
    return i, text.index("\n\t\t};\n", i)


# 1. cpufreq-hw without LMh interrupts
i, e = node_span(s, "\t\tcpufreq@17d43000 {\n")
node, n = re.subn(r"\n\t\t\tinterrupts-extended = <0x102 0x00 0x103 0x00>;", "", s[i:e])
assert n == 1, "cpufreq interrupts-extended not found"
s = s[:i] + node + s[e:]

# 2. disable LMh
for name in ("lmh@17d70800", "lmh@17d78800"):
    hdr = "\t\t" + name + " {\n"
    assert s.count(hdr) == 1, name
    s = s.replace(hdr, hdr + '\t\t\tstatus = "disabled";\n')

# 3. cpufreq cooling for cpu thermal zones
CPU = {0: 0x19, 4: 0x1d}
for z in range(8):
    i, e = node_span(s, "\t\tcpu%d-thermal {\n" % z)
    body = s[i:e]
    assert "cooling-maps" not in body
    trips = re.findall(r"trip-point[01] \{[^}]*?phandle = <(0x[0-9a-f]+)>;", body)
    assert len(trips) == 2, (z, trips)
    dev = CPU[0 if z < 4 else 4]
    maps = "\n\n\t\t\tcooling-maps {\n"
    for m, t in enumerate(trips):
        maps += ("\n\t\t\t\tmap%d {\n\t\t\t\t\ttrip = <%s>;\n"
                 "\t\t\t\t\tcooling-device = <0x%x 0xffffffff 0xffffffff>;\n\t\t\t\t};\n") % (m, t, dev)
    maps += "\t\t\t};"
    s = s[:e] + maps + s[e:]

# 4. GPU: drop zap-shader so msm uses RBBM_SECVID_TRUST_CNTL instead of the
#    TZ PAS zap load (fails with -22 without QHEE)
s, n = re.subn(r"\n\t\t\tzap-shader \{\n(?:\t\t\t\t[^\n]*\n|\n)*?\t\t\t\};\n", "\n", s)
assert n == 1, "zap-shader node not found exactly once (%d)" % n

# 5. Venus: boot the video firmware without TZ (as on cheza). The driver loads
#    it itself through this SMMU stream instead of the PAS calls that fail.
i, e = node_span(s, "\t\tvideo-codec@aa00000 {\n")
assert "video-firmware" not in s[i:e]
assert "iommus = <0x32 0x10a0 0x08 0x32 0x10b0 0x00>;" in s[i:e], "unexpected venus iommus/apps_smmu phandle"
s = s[:e] + "\n\n\t\t\tvideo-firmware {\n\t\t\t\tiommus = <0x32 0x10b2 0x00>;\n\t\t\t};" + s[e:]

open(sys.argv[2], "w").write(s)
print("ok")
