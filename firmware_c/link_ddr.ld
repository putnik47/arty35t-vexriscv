OUTPUT_ARCH(riscv)
ENTRY(_start)

/* Программа целиком в DDR3 (кэшируется I$/D$): код, данные, .bss, куча.
   Грузится ddrload.c с 0x1000_0000 и запускается прыжком туда. Стек
   остаётся в BRAM (crt0: sp = 0x8000) — он самый горячий. Окно 16 МБ из 256
   (остальное — для DMA-тестов и данных программы). */
MEMORY
{
    DDR (rwx) : ORIGIN = 0x10000000, LENGTH = 16M
}

SECTIONS
{
    .text : {
        *(.text.start)
        *(.text*)
    } > DDR

    .rodata : { *(.rodata*) *(.srodata*) } > DDR
    .data   : { *(.data*) *(.sdata*) } > DDR

    .bss (NOLOAD) : ALIGN(4) {
        _bss_start = .;          /* выровнено: crt0 обнуляет словами (sw) */
        *(.bss*)
        *(.sbss*)
        *(COMMON)
        . = ALIGN(4);
        _bss_end = .;
    } > DDR

    _end = .;

    /DISCARD/ : { *(.comment) *(.riscv.attributes) *(.eh_frame*) }
}
