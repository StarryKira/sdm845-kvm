/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * el2shim - arm64 "Image" wrapper: asks hypstub845 for EL2, then jumps to
 * the real kernel Image placed 2 MiB after the shim. If the HVC is not
 * supported (stock QHEE / old stub), boots the kernel in EL1 as before.
 */
	.equ	HVC_GOTO_EL2,	0xc6004242
	.equ	PAYLOAD_OFF,	0x200000

	.text
	.global	_start
_start:
	b	entry			/* code0 */
	.long	0			/* code1 */
	.quad	0			/* text_offset */
	.quad	0			/* image_size, patched by mkshim.py */
	.quad	0xa			/* flags: LE, 4K pages, anywhere */
	.quad	0, 0, 0
	.ascii	"ARM\x64"		/* magic */
	.long	0

entry:
	mov	x20, x0			/* DT pointer from bootloader */
	mrs	x9, currentel
	cmp	x9, #(2 << 2)
	b.eq	in_el2
	ldr	x0, =HVC_GOTO_EL2
	adr	x1, in_el2
	ldr	x2, =0x4c32454c	/* "LE2L" second magic */
	hvc	#0
	/* HVC returned: not supported -> stay in EL1 */
in_el2:
	mov	x0, x20
	mov	x1, xzr
	mov	x2, xzr
	mov	x3, xzr
	adr	x9, _start
	add	x9, x9, #PAYLOAD_OFF
	br	x9
	.ltorg
