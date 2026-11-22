/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * hypstub845 - minimal open "hyp" replacement for Qualcomm SDM845
 * (Thundercomm TurboX SDA845, test-signed / unfused).
 *
 * Modelled after qhypstub (MSM8916, Stephan Gerhold) and on the
 * entry contract reverse engineered from the stock SDM845 QHEE:
 *   TZ enters hyp at EL2 with  x0 = next EL1 entry (ABL)
 *                              x1 = 1 (aarch32) / 2 (aarch64)
 *                              x2 = flags (unused here)
 *
 * Boot flow is kept identical to stock: ABL runs in EL1. SMCs are NOT
 * trapped (HCR_EL2.TSC=0) so EL1 talks to TZ directly. A single HVC lets
 * a shim in front of the Linux Image take over EL2:
 *      x0 = 0xC6004242, x1 = address to continue at in EL2h.
 *
 * A small diagnostic record lives at a fixed address (DIAG_BASE) so the
 * behaviour can be inspected from Linux via /dev/mem without a UART.
 */
	.equ	STATE_INITIAL,	0
	.equ	STATE_AARCH32,	1
	.equ	STATE_AARCH64,	2

	.equ	HCR_EL2_RW,		1 << 31
	.equ	SPSR_EL1H_DAIF,		0x3c5	/* aarch64 EL1h, DAIF masked */
	.equ	SPSR_EL2H_DAIF,		0x3c9	/* aarch64 EL2h, DAIF masked */
	.equ	SPSR_SVC32_AIF,		0x1d3	/* aarch32 SVC, AIF masked */
	.equ	CPTR_EL2_RES1,		0x33ff
	.equ	SCTLR_EL1_RES1,		0x30d00800
	.equ	SCTLR_EL1_A32_INIT,	0x00c50838
	.equ	SCTLR_EL2_RES1,		0x30c50830
	.equ	MDCR_EL2_TRAPS,		0xfe0	/* TPMCR..TDRA */
	.equ	ICC_SRE_EL2_VAL,	0x9	/* SRE | Enable */

	.equ	HVC_GOTO_EL2,		0xc6004242
	.equ	HVC_GET_INFO,		0xc6004243
	.equ	SMCCC_NOT_SUPPORTED,	-1

	.equ	DIAG_MAGIC,		0x3534386870797453	/* "Styphy845" */

	.text
	.global	_start
_start:
	/* x0..x2 from TZ; keep them in x19..x21 */
	mov	x19, x0
	mov	x20, x1
	mov	x21, x2

	adr	x9, vectors
	msr	vbar_el2, x9
	isb

	/* ---- diagnostics: count entries, log last 8 entries ---- */
	ldr	x9, =diag
	ldr	x10, =DIAG_MAGIC
	str	x10, [x9, #0]
	ldr	x11, [x9, #8]		/* entry count */
	add	x12, x11, #1
	str	x12, [x9, #8]
	and	x11, x11, #7
	add	x13, x9, #64
	add	x13, x13, x11, lsl #6	/* 64 bytes per log slot */
	mrs	x14, mpidr_el1
	stp	x19, x20, [x13, #0]
	stp	x21, x3, [x13, #16]
	str	x14, [x13, #32]
	mrs	x14, currentel
	str	x14, [x13, #40]
	mrs	x14, cntpct_el0
	str	x14, [x13, #48]
	dsb	sy

	/* ---- common EL2 setup for whatever runs below us ---- */
	mrs	x9, midr_el1
	msr	vpidr_el2, x9
	mrs	x9, mpidr_el1
	msr	vmpidr_el2, x9
	mov	x9, #3			/* EL1PCEN | EL1PCTEN */
	msr	cnthctl_el2, x9
	msr	cntvoff_el2, xzr
	mov	x9, #CPTR_EL2_RES1
	msr	cptr_el2, x9
	msr	hstr_el2, xzr
	mrs	x9, mdcr_el2
	mov	x10, #MDCR_EL2_TRAPS
	bic	x9, x9, x10
	msr	mdcr_el2, x9
	mrs	x9, icc_sre_el2
	mov	x10, #ICC_SRE_EL2_VAL
	orr	x9, x9, x10
	msr	icc_sre_el2, x9
	isb
	msr	vttbr_el2, xzr
	ldr	x9, =SCTLR_EL2_RES1	/* EL2 MMU/caches off */
	msr	sctlr_el2, x9
	isb

	/* ---- has some EL1 code already taken over EL2 via HVC? ---- */
	ldr	x9, =state
	ldr	w10, [x9]
	cmp	w10, #STATE_AARCH64
	b.ne	1f
	cmp	x20, #STATE_AARCH64
	b.ne	1f
	/* yes: (warm) boot straight into the entry point at EL2 */
	msr	hcr_el2, xzr
	mov	x0, #SPSR_EL2H_DAIF
	msr	spsr_el2, x0
	msr	elr_el2, x19
	b	do_eret

1:	cmp	x20, #STATE_AARCH32
	b.eq	to_aarch32
	/* default / aarch64: drop to EL1h exactly like stock QHEE */
	mov	x9, #HCR_EL2_RW
	msr	hcr_el2, x9
	ldr	x9, =SCTLR_EL1_RES1
	msr	sctlr_el1, x9
	mov	x9, #SPSR_EL1H_DAIF
	msr	spsr_el2, x9
	msr	elr_el2, x19
	b	do_eret

to_aarch32:
	msr	hcr_el2, xzr
	ldr	x9, =SCTLR_EL1_A32_INIT
	msr	sctlr_el1, x9
	mov	x9, #SPSR_SVC32_AIF
	msr	spsr_el2, x9
	msr	elr_el2, x19

do_eret:
	isb
	mov	x0, xzr
	mov	x1, xzr
	mov	x2, xzr
	mov	x3, xzr
	mov	x9, xzr
	mov	x10, xzr
	mov	x11, xzr
	mov	x12, xzr
	mov	x13, xzr
	mov	x14, xzr
	mov	x19, xzr
	mov	x20, xzr
	mov	x21, xzr
	mov	x30, xzr
	eret

/* ---------------- HVC from aarch64 EL1 ---------------- */
el1_sync:
	mrs	x16, esr_el2
	lsr	x17, x16, #26
	cmp	x17, #0x16		/* HVC64 */
	b.ne	unexpected
	ldr	x16, =HVC_GOTO_EL2
	cmp	x0, x16
	b.eq	hvc_goto_el2
	ldr	x16, =HVC_GET_INFO
	cmp	x0, x16
	b.eq	hvc_get_info
	mov	x0, #SMCCC_NOT_SUPPORTED
	eret

hvc_get_info:
	mov	x0, xzr
	ldr	x1, =DIAG_MAGIC
	ldr	x16, =state
	ldr	w2, [x16]
	eret

hvc_goto_el2:
	ldr	x16, =state
	mov	w17, #STATE_AARCH64
	str	w17, [x16]
	ldr	x16, =diag
	ldr	x17, [x16, #16]
	add	x17, x17, #1
	str	x17, [x16, #16]		/* goto_el2 count */
	dsb	sy
	msr	hcr_el2, xzr
	msr	elr_el2, x1
	mov	x16, #SPSR_EL2H_DAIF
	msr	spsr_el2, x16
	isb
	mov	x16, xzr
	mov	x17, xzr
	eret

/* Anything else: record syndrome and park the CPU */
unexpected:
	ldr	x16, =diag
	mrs	x17, esr_el2
	str	x17, [x16, #24]
	mrs	x17, elr_el2
	str	x17, [x16, #32]
	mrs	x17, far_el2
	str	x17, [x16, #40]
	mrs	x17, mpidr_el1
	str	x17, [x16, #48]
	dsb	sy
2:	wfe
	b	2b

	.ltorg

/* ---------------- EL2 vector table ---------------- */
	.macro	vent target
	.align	7
	b	\target
	.endm

	.align	11
vectors:
	vent	unexpected	/* EL2t sync */
	vent	unexpected
	vent	unexpected
	vent	unexpected
	vent	unexpected	/* EL2h sync */
	vent	unexpected
	vent	unexpected
	vent	unexpected
	vent	el1_sync	/* lower EL aarch64 sync */
	vent	unexpected
	vent	unexpected
	vent	unexpected
	vent	unexpected	/* lower EL aarch32 */
	vent	unexpected
	vent	unexpected
	vent	unexpected

	.data
	.align	3
state:	.word	STATE_INITIAL
	.word	0

	/* fixed-size diag record: 64 B header + 8 x 64 B entry log */
	.align	12
	.global	diag
diag:	.space	64 + 8 * 64
