#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# build.sh — build the KVM/EL2 bits for the Thundercomm TurboX SDA845 box.
# Run ON the board (uses its native aarch64 gcc/binutils, dtc, python3).
#
#   ./build.sh hyp         patched QHEE  -> out/hyp.qhee-hook.mbn   (flash to hyp_a via EDL)
#   ./build.sh boot        EL2 boot image -> out/boot_a.el2.img
#   ./build.sh kexec       try out/Image-el2shim via kexec (nothing is written to flash)
#   ./build.sh flash-boot  write out/boot_a.el2.img to boot_a and verify
#
# Environment overrides:
#   STOCK_HYP  stock hyp image          (default: firmware/hyp.stock.img)
#   QTESTSIGN  qtestsign checkout       (default: out/qtestsign, cloned on demand)
#   KVER       kernel version           (default: uname -r)
#   KERNEL     Image or Image.gz        (default: /boot/vmlinuz-$KVER)
#   INITRD     initramfs                (default: /boot/initrd.img-$KVER)
#   TEMPLATE   boot image template      (default: dump of the current boot_a)
#   DTS        base device tree source  (default: dts/turbox-base.dts)
set -eu
cd "$(dirname "$0")"
OUT=${OUT:-out}
mkdir -p "$OUT"

die() { echo "error: $*" >&2; exit 1; }

check_stock_hyp() {
	# The hook replaces the "lower EL AArch64 sync" vector slot of this exact QHEE build:
	# expect "b 0x85754a00" at 0x85755400 followed by 124 zero bytes.
	python3 - "$1" <<'EOF'
import struct, sys
d = open(sys.argv[1], "rb").read()
ph, n = struct.unpack_from("<Q", d, 0x20)[0], struct.unpack_from("<H", d, 0x38)[0]
for i in range(n):
    t, f, off, va, pa, fs = struct.unpack_from("<IIQQQQ", d, ph + i * 56)
    if t == 1 and va <= 0x85755400 < va + fs:
        o = off + 0x85755400 - va
        ok = struct.unpack_from("<I", d, o)[0] == 0x17fffd80 and d[o + 4:o + 128] == bytes(124)
        sys.exit(0 if ok else "stock hyp vector slot does not match the expected QHEE build")
sys.exit("0x85755400 not found in any LOAD segment")
EOF
}

do_hyp() {
	stock=${STOCK_HYP:-firmware/hyp.stock.img}
	qts=${QTESTSIGN:-$OUT/qtestsign}
	[ -f "$stock" ] || die "stock hyp image not found: $stock"
	check_stock_hyp "$stock"
	[ -d "$qts" ] || git clone -q https://github.com/msm8916-mainline/qtestsign.git "$qts"
	python3 -c "import cryptography" 2>/dev/null || die "python3-cryptography is required"

	gcc -nostdlib -static -Wl,-Ttext=0x85755400 -Wl,--defsym=qhee_sync_lower64=0x85754a00 \
		-Wl,--build-id=none -o "$OUT/qhee_hook.elf" hook/qhee_hook.S
	objcopy -O binary "$OUT/qhee_hook.elf" "$OUT/qhee_hook.bin"
	[ "$(stat -c %s "$OUT/qhee_hook.bin")" -le 128 ] || die "hook does not fit the 128-byte vector slot"

	python3 tools/repack.py "$stock" "$OUT/qhee-hook.elf" "$OUT/qhee_hook.bin@85755400"
	python3 "$qts/qtestsign.py" -v5 hyp "$OUT/qhee-hook.elf" -o "$OUT/hyp.qhee-hook.mbn" >/dev/null
	python3 tools/fixid.py "$OUT/hyp.qhee-hook.mbn" 4
	sha256sum "$OUT/hyp.qhee-hook.mbn"
}

do_boot() {
	kver=${KVER:-$(uname -r)}
	kernel=${KERNEL:-/boot/vmlinuz-$kver}
	initrd=${INITRD:-/boot/initrd.img-$kver}
	template=${TEMPLATE:-$OUT/boot_a.template.img}
	dts=${DTS:-dts/turbox-base.dts}
	[ -f "$kernel" ] || die "kernel not found: $kernel"
	[ -f "$initrd" ] || die "initrd not found: $initrd"
	if [ ! -f "$template" ]; then
		dd if=/dev/disk/by-partlabel/boot_a of="$template" bs=1M status=none
	fi

	gcc -nostdlib -static -Wl,-Ttext=0 -Wl,--build-id=none -o "$OUT/el2shim.elf" shim/el2shim.S
	objcopy -O binary "$OUT/el2shim.elf" "$OUT/el2shim.bin"
	if gzip -t "$kernel" 2>/dev/null; then zcat "$kernel" > "$OUT/Image"; else cp "$kernel" "$OUT/Image"; fi
	python3 tools/mkshim.py "$OUT/el2shim.bin" "$OUT/Image" "$OUT/Image-el2shim"

	python3 tools/patch_dts.py "$dts" "$OUT/turbox-el2.dts"
	dtc -q -I dts -O dtb -o "$OUT/turbox-el2.dtb" "$OUT/turbox-el2.dts"

	gzip -9 -n -c "$OUT/Image-el2shim" > "$OUT/Image-el2shim.gz"
	cat "$OUT/Image-el2shim.gz" "$OUT/turbox-el2.dtb" > "$OUT/kernel-field.bin"
	python3 tools/mkboot.py --template "$template" --kernel "$OUT/kernel-field.bin" \
		--ramdisk "$initrd" --out "$OUT/boot_a.el2.img"
	sha256sum "$OUT/boot_a.el2.img"
}

do_kexec() {
	kver=${KVER:-$(uname -r)}
	[ -f "$OUT/Image-el2shim" ] || die "run ./build.sh boot first"
	# No --dtb: reuse the running (ABL-fixed-up) device tree. A raw .dtb lacks the
	# memory/chosen fixups done by ABL and the new kernel hangs.
	kexec -l "$OUT/Image-el2shim" --initrd="${INITRD:-/boot/initrd.img-$kver}" --reuse-cmdline
	sync
	echo "kexec loaded; rebooting into it (power-cycle to get back if it hangs)"
	systemctl kexec
}

do_flash_boot() {
	img="$OUT/boot_a.el2.img"
	[ -f "$img" ] || die "run ./build.sh boot first"
	part=/dev/disk/by-partlabel/boot_a
	[ "$(stat -c %s "$img")" -le "$(blockdev --getsize64 $part)" ] || die "image larger than boot_a"
	dd if="$img" of=$part bs=1M conv=fsync status=none
	size=$(stat -c %s "$img")
	[ "$(head -c "$size" $part | sha256sum | cut -d' ' -f1)" = "$(sha256sum < "$img" | cut -d' ' -f1)" ] \
		|| die "read-back verification FAILED — do not reboot, re-flash a known-good image"
	sync
	echo "boot_a written and verified"
}

case "${1:-}" in
hyp) do_hyp ;;
boot) do_boot ;;
kexec) do_kexec ;;
flash-boot) do_flash_boot ;;
*) sed -n '3,20p' "$0"; exit 1 ;;
esac
