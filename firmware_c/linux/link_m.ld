OUTPUT_ARCH(riscv)
ENTRY(_start)
/* Программа на месте OpenSBI (0x40F0_0000, DDR3) — для smp_test.c. Стек 0x40F8_0000. */
MEMORY { DDR (rwx) : ORIGIN = 0x40F00000, LENGTH = 512K }
SECTIONS
{
    .text : { *(.text.start) *(.text*) } > DDR
    .rodata : { *(.rodata*) *(.srodata*) } > DDR
    .data : { *(.data*) *(.sdata*) } > DDR
    .bss (NOLOAD) : ALIGN(4) { _bss_start = .; *(.bss*) *(.sbss*) *(COMMON) . = ALIGN(4); _bss_end = .; } > DDR
    /DISCARD/ : { *(.comment) *(.riscv.attributes) *(.eh_frame*) }
}
