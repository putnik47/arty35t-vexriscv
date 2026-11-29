#include "soc.h"

/* Загрузчик в BRAM (0x0000–0x03FF), единственная программа, зашиваемая в
   битстрим (firmware.hex). После сброса:

   1. ~3 с ждёт программу по UART и всё это время каждые ~100 мс печатает
      "BOOT" — хост (upload_firmware.ps1) видит строку и шлёт: 2 байта длины
      (LE) + сами байты. Они кладутся с APP_ADDR (0x400) и запускаются.
      Так программу можно сменить без пересборки битстрима.
   2. Если за это время по UART ничего не пришло — программа из SPI flash:
      заголовок по адресу FLASH_APP (0x40_0000):
        +0 магия 0x42584556 ("VEXB")   +4 адрес загрузки (0x400 BRAM или 0x1000_0000 DDR3)
        +8 длина в байтах              +12 сумма 32-битных слов образа
      затем образ. Копия в память, сверка суммы, сброс кэшей, прыжок. Так
      после включения питания всё стартует само, без компьютера
      (make_flash_image.ps1 + program_flash.tcl).
   Нет программы во flash или сумма не сошлась — сообщение и снова п. 1. */

#define APP_ADDR   0x400u
#define FLASH_APP  0x400000u
#define MAGIC      0x42584556u
#ifndef WAIT_TICKS
#define WAIT_TICKS (3u * 100000000u)      /* 3 с при 100 МГц (в симуляции короче) */
#endif
#ifndef BOOT_EVERY
#define BOOT_EVERY (10000000u)            /* «BOOT» каждые 100 мс */
#endif

static void hex(uint32_t v) {
    for (int i = 28; i >= 0; i -= 4) uart_putc("0123456789abcdef"[(v >> i) & 15]);
}
static uint8_t uart_getc_block(void) {
    int c;
    while ((c = uart_getc()) < 0) { }
    return (uint8_t)c;
}
static uint32_t flash_word(uint32_t a) {
    uint32_t w;
    flash_read(a, (uint8_t *)&w, 4);
    return w;
}
static void go(uint32_t addr) {
    dcache_flush();
    icache_flush();
    __asm volatile("jr %0" :: "r"(addr));
}

int main(void) {
    for (;;) {
        /* 1. UART */
        uint32_t t0 = CYCLES(), last = t0 - BOOT_EVERY;
        int c = -1;
        while ((CYCLES() - t0) < WAIT_TICKS) {
            if ((CYCLES() - last) >= BOOT_EVERY) { uart_puts("BOOT\r\n"); last = CYCLES(); }
            if ((c = uart_getc()) >= 0) break;
        }
        if (c >= 0) {
            unsigned len = (unsigned)c | ((unsigned)uart_getc_block() << 8);
            volatile uint8_t *dst = (volatile uint8_t *)APP_ADDR;
            for (unsigned i = 0; i < len; i++) dst[i] = uart_getc_block();
            uart_puts("RUN\r\n");
            go(APP_ADDR);
        }

        /* 2. SPI flash */
        flash_init();
        uint32_t magic = flash_word(FLASH_APP), addr = flash_word(FLASH_APP + 4);
        uint32_t len = flash_word(FLASH_APP + 8), want = flash_word(FLASH_APP + 12);
        if (magic != MAGIC) { uart_puts("FLASH: no app\r\n"); continue; }
        uart_puts("FLASH "); hex(addr); uart_putc(' '); hex(len);
        flash_read(FLASH_APP + 16, (uint8_t *)addr, len);
        uint32_t sum = 0;
        for (uint32_t i = 0; i < (len + 3) / 4; i++) sum += ((volatile uint32_t *)addr)[i];
        if (sum != want) { uart_puts(" BAD SUM\r\n"); continue; }
        uart_puts(" RUN\r\n");
        go(addr);
    }
}
