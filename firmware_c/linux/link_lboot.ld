OUTPUT_ARCH(riscv)
ENTRY(_start)

/* Загрузчик Linux (lboot.c): BRAM 32 КБ linux_soc с адреса 0, стек — вершина 0x8000 (crt0.s).
   Стек и .bss — в той же BRAM. */
MEMORY
{
    RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 32K
}

SECTIONS
{
    .text : {
        *(.text.start)
        *(.text*)
    } > RAM

    .rodata : { *(.rodata*) } > RAM
    .data   : { *(.data*) } > RAM

    .bss (NOLOAD) : {
        _bss_start = .;
        *(.bss*)
        *(COMMON)
        _bss_end = .;
    } > RAM

    _end = .;

    /DISCARD/ : { *(.comment) *(.riscv.attributes) *(.eh_frame*) }
}
