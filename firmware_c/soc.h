#ifndef SOC_H
#define SOC_H

#include <stdint.h>

/* счётчик тактов: у варианта VexRiscv «standard» CSR cycle/mcycle не читаются
   (возвращают 0), поэтому — аппаратный счётчик тактов в vex_top */
#define CYCLES()   (*(volatile uint32_t *)0x8000000C)

/* VexRiscv-прототип: периферия в некэшируемой области ядра (бит 31 = 1) */
#define GPIO       (*(volatile uint32_t *)0x80000000)
#define UART_DIV   (*(volatile uint32_t *)0x80000004)
#define UART_DAT   (*(volatile uint32_t *)0x80000008)

static inline void uart_putc(char c) {
    UART_DAT = (uint32_t)(uint8_t)c;
}

static inline void uart_puts(const char *s) {
    while (*s) uart_putc(*s++);
}

/* -1 (0xFFFFFFFF), если новых данных нет */
static inline int uart_getc(void) {
    uint32_t v = UART_DAT;
    return (v == 0xFFFFFFFFu) ? -1 : (int)(v & 0xFF);
}

static inline void delay(volatile uint32_t n) {
    while (n--) { }
}

#endif
