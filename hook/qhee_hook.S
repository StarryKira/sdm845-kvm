/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * Patch for stock SDM845 QHEE: replaces the "lower EL, AArch64, sync"
 * vector slot (VBAR_EL2 + 0x400 = 0x85755400). Original slot content was a
 * single "b 0x85754a00". Everything that is not our magic HVC is passed on
 * to QHEE untouched (x16/x17 and SP restored).
 *
 * Magic HVC (from EL1):  x0 = 0xc6004242, x2 = 0x4c32454c ("LE2L"),
 *                        x1 = address to continue at, in EL2h, MMU off.
 * QHEE is abandoned afterwards; the caller owns EL2.
 */
	.extern	qhee_sync_lower64

	.text
	.global	_start
_start:
	stp	x16, x17, [sp, #-16]!
	mrs	x16, esr_el2
	lsr	x16, x16, #26
	cmp	x16, #0x16		/* EC = HVC64 */
	b.ne	pass
	movz	x17, #0x4242
	movk	x17, #0xc600, lsl #16
	cmp	x0, x17
	b.ne	pass
	movz	x17, #0x454c
	movk	x17, #0x4c32, lsl #16
	cmp	x2, x17
	b.ne	pass

	/* ---- hand EL2 over to the caller ---- */
	msr	hcr_el2, xzr		/* no stage 2, no traps */
	isb
	mrs	x16, sctlr_el2
	mov	x17, #(1 << 0) | (1 << 2)	/* M, C */
	orr	x17, x17, #(1 << 12)		/* I */
	bic	x16, x16, x17
	msr	sctlr_el2, x16		/* identity mapped: next insn same PA */
	isb
	ic	iallu
	tlbi	alle2
	dsb	sy
	isb
	mov	x16, #0x3c9		/* EL2h, DAIF masked */
	msr	spsr_el2, x16
	msr	elr_el2, x1
	eret

pass:
	ldp	x16, x17, [sp], #16
	b	qhee_sync_lower64
_end:
