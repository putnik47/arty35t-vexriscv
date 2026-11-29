#include "soc.h"

/* Второй загрузчик: сам грузится штатным загрузчиком в BRAM (0x100), а затем
   принимает по UART программу любого размера и запускает её из DDR3.
   Штатный загрузчик (boot.c, зашит в битстрим) при этом не меняется.

   Протокол (после строки "DDRLOAD" от платы):
     4 байта  длина образа N (little-endian)
     N байт   образ, линкованный на 0x1000_0000 (firmware_c/link_ddr.ld)
     4 байта  контрольная сумма: сумма всех 32-битных слов образа (LE, хвост
              дополнен нулями) по модулю 2^32
   Ответ: "OK <N> <sum>" и прыжок на 0x1000_0000, либо "BAD ..." и ожидание.

   Запись идёт через D-кэш (write-through) — образ сразу в DDR3. Перед
   прыжком сбрасываются оба кэша: I-кэш мог держать старый код по этим
   адресам. Хост: upload_ddr.ps1. */

#define LOAD_ADDR 0x10000000u

static uint8_t getb(void) {
    int c;
    while ((c = uart_getc()) < 0) { }
    return (uint8_t)c;
}
static uint32_t get32(void) {
    uint32_t v = getb();
    v |= (uint32_t)getb() << 8;
    v |= (uint32_t)getb() << 16;
    v |= (uint32_t)getb() << 24;
    return v;
}
static void hex(uint32_t v) {
    uart_putc(' ');
    for (int i = 28; i >= 0; i -= 4) uart_putc("0123456789abcdef"[(v >> i) & 15]);
}

int main(void) {
    for (;;) {
        uart_puts("DDRLOAD\r\n");
        uint32_t n = get32();
        volatile uint32_t *dst = (volatile uint32_t *)LOAD_ADDR;
        uint32_t sum = 0, w = 0;
        for (uint32_t i = 0; i < n; i++) {
            w |= (uint32_t)getb() << (8 * (i & 3));
            if ((i & 3) == 3 || i == n - 1) {
                dst[i >> 2] = w;
                sum += w;
                w = 0;
            }
        }
        uint32_t want = get32();

        dcache_flush();                       /* перечитать из DDR3 и сверить */
        uint32_t chk = 0;
        for (uint32_t i = 0; i < (n + 3) / 4; i++) chk += dst[i];

        if (chk != want || sum != want) {
            uart_puts("BAD"); hex(n); hex(want); hex(sum); hex(chk); uart_puts("\r\n");
            continue;
        }
        uart_puts("OK"); hex(n); hex(sum); uart_puts("\r\n");
        icache_flush();
        __asm volatile("jr %0" :: "r"(LOAD_ADDR));
    }
}
