ENTRY(_start)
PHDRS { hyp PT_LOAD FLAGS(7); }
SECTIONS {
	. = 0x85710000;
	.text : { *(.text*) } :hyp
	.rodata : { *(.rodata*) } :hyp
	. = ALIGN(4096);
	.data : { *(.data*) } :hyp
	.bss : { *(.bss*) *(COMMON) } :hyp
	/DISCARD/ : { *(.note*) *(.comment*) }
}
