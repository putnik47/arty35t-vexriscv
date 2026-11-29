#ifndef SOC_H
#define SOC_H

#include <stdint.h>

/* VexRiscv SoC (vex_soc.v). Бит 31 = 1 — некэшируемая зона ядра (IO); для
   периферии это те же адреса, что в arty35t-picorv32, плюс 0x8000_0000. */
#define GPIO       (*(volatile uint32_t *)0x82000000)
#define UART_DIV   (*(volatile uint32_t *)0x82000004)
#define UART_DAT   (*(volatile uint32_t *)0x82000008)
/* счётчик тактов: у варианта VexRiscv «standard» CSR cycle/mcycle читаются
   как 0, поэтому — аппаратный счётчик в vex_soc */
#define CYCLES()   (*(volatile uint32_t *)0x8200000C)

#define ETH_TXBUF    ((volatile uint32_t *)0x82100000)
#define ETH_TXCTRL   (*(volatile uint32_t *)0x82100100)
#define ETH_RXBUF    ((volatile uint32_t *)0x82100200)
#define ETH_RXSTATUS (*(volatile uint32_t *)0x82100300)

#define DMA_CTRL   (*(volatile uint32_t *)0x83000000)
#define DMA_ADDR   (*(volatile uint32_t *)0x83000004)
#define DMA_LEN    (*(volatile uint32_t *)0x83000008)
#define DMA_SEED   (*(volatile uint32_t *)0x8300000C)
#define DMA_MAXO   (*(volatile uint32_t *)0x83000010)
#define DMA_ERR    (*(volatile uint32_t *)0x83000014)
#define DMA_CYC    (*(volatile uint32_t *)0x83000018)
#define DMA_FIRST  (*(volatile uint32_t *)0x8300001C)

/* SPI flash (qspi_ctrl.v): однобитный SPI, 25 МГц */
#define QSPI_CTRL  (*(volatile uint32_t *)0x85000000)   /* [0] = 1 — CS активен */
#define QSPI_TX    (*(volatile uint32_t *)0x85000004)   /* запись: передать байт */
#define QSPI_RX    (*(volatile uint32_t *)0x85000008)   /* чтение: передать 0x00, вернуть принятый */
#define QSPI_QUAD  (*(volatile uint32_t *)0x8500000C)   /* запись: 8 тактов ожидания и отпустить DQ; чтение: 4 байта по 4 линиям */

static inline void    flash_cs(int on)      { QSPI_CTRL = on ? 1u : 0u; }
static inline void    flash_tx(uint8_t b)   { QSPI_TX = b; }
static inline uint8_t flash_rx(void)        { return (uint8_t)QSPI_RX; }
/* обычное чтение 0x03: до 50 МГц, без тактов ожидания */
static inline void flash_read(uint32_t addr, uint8_t *dst, uint32_t n) {
    flash_cs(1);
    flash_tx(0x03); flash_tx(addr >> 16); flash_tx(addr >> 8); flash_tx(addr);
    while (n--) *dst++ = flash_rx();
    flash_cs(0);
}
/* быстрое чтение 0x6B Quad Output Fast Read: команда и адрес по одной линии,
   8 тактов ожидания, данные по четырём (12,5 МБ/с при SCK 25 МГц). n — в словах,
   flash-адрес и dst выровнены на 4. */
static inline void flash_read_q(uint32_t addr, uint32_t *dst, uint32_t n) {
    flash_cs(1);
    flash_tx(0x6B); flash_tx(addr >> 16); flash_tx(addr >> 8); flash_tx(addr);
    QSPI_QUAD = 0;
    while (n--) *dst++ = QSPI_QUAD;
    flash_cs(0);
}
/* после конфигурации FPGA STARTUPE2 «съедает» первые 3 фронта SCK — прогон
   пары байтов при неактивном CS перед первой командой */
static inline void flash_init(void) { flash_cs(0); flash_tx(0); flash_tx(0); }

/* DDR3, 256 МБ, кэшируется I$/D$ ядра */
#define DDR3_BASE  0x10000000u

/* D-кэш write-through: записи CPU в DDR3 видны DMA сразу. После того как
   DMA ЗАПИСАЛ в DDR3, перед чтением этих данных CPU сбросить D-кэш
   (собственная инструкция VexRiscv, так же делает LiteX). */
static inline void dcache_flush(void) { asm volatile(".word 0x0000500f" ::: "memory"); }
/* после записи кода в память — сбросить I-кэш */
static inline void icache_flush(void) { asm volatile(".word 0x0000100f" ::: "memory"); }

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
