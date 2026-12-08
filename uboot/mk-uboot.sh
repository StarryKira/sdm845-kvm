#!/bin/bash
# Build turbox U-Boot and package it as an ABL-bootable boot_a image.
#   kernel field = gzip(el2shim + u-boot-nodtb.bin) + EL2-patched DTB, ramdisk = 4 KiB dummy
#
# usage: uboot/mk-uboot.sh [--flash]
#   UBOOT=<u-boot tree>   default /root/u-boot  (upstream u-boot @ eb7af371cb8c + 0001-turbox-sdm845.patch)
#   OUT=<dir>             default <repo>/out   (needs el2shim.bin, turbox-el2.dtb, boot_a.template.img from build.sh)
#
# First time:
#   git clone https://github.com/u-boot/u-boot.git /root/u-boot && cd /root/u-boot
#   git checkout eb7af371cb8c9964d0551f3b94c7f138debb0cb7
#   git apply <repo>/uboot/0001-turbox-sdm845.patch
#   yes "" | make O=.out qcom_defconfig turbox.config
set -e
REPO=$(cd "$(dirname "$0")/.." && pwd)
UBOOT=${UBOOT:-/root/u-boot}
OUT=${OUT:-$REPO/out}
for f in el2shim.bin turbox-el2.dtb boot_a.template.img; do
	[ -e "$OUT/$f" ] || { echo "missing $OUT/$f (run build.sh first)" >&2; exit 1; }
done
[ -e "$UBOOT/.out/.config" ] || { echo "configure first: yes \"\" | make O=.out qcom_defconfig turbox.config" >&2; exit 1; }

make -s -C "$UBOOT" O=.out -j"$(nproc)"
python3 "$REPO/tools/mkshim.py" "$OUT/el2shim.bin" "$UBOOT/.out/u-boot-nodtb.bin" "$OUT/uboot-el2shim.bin"
gzip -9nc "$OUT/uboot-el2shim.bin" > "$OUT/uboot-el2shim.bin.gz"
cat "$OUT/uboot-el2shim.bin.gz" "$OUT/turbox-el2.dtb" > "$OUT/uboot-kernel-field.bin"
head -c 4096 /dev/zero > "$OUT/tiny-ramdisk"
python3 "$REPO/tools/mkboot.py" --template "$OUT/boot_a.template.img" --kernel "$OUT/uboot-kernel-field.bin" \
	--ramdisk "$OUT/tiny-ramdisk" --out "$OUT/boot_a.uboot.img"
sha256sum "$OUT/boot_a.uboot.img"

if [ "${1:-}" = --flash ]; then
	img=$OUT/boot_a.uboot.img
	part=/dev/disk/by-partlabel/boot_a
	dd if="$img" of="$part" bs=1M conv=fsync status=none
	sync
	cmp -n "$(stat -c %s "$img")" "$img" "$part" && echo "boot_a <- U-Boot (verified)"
fi
