#include "soc.h"

/* Только чтение SPI flash — ничего не стирает и не пишет:
     ID      JEDEC ID (0x9F): производитель, тип, ёмкость, + 2 байта расширения
     HEAD    первые 32 байта flash
     SYNC    смещение слова синхронизации битстрима AA 99 55 66 в первых 256 байтах
             (FFFFFFFF — не найдено)
     FF      сколько из первых 4 КБ равны 0xFF (4096 = область стёрта)
     MODEL   расхождения с содержимым модели flash в тестбенче (на плате не 0 — это норма)
     SPEED   чтение 64 КБ: такты CPU и КБ/с
     QCMP    чтение 0x6B по 4 линиям против однобитного (0 = совпало)
     QSPEED  то же по 4 линиям (с суммой байтов, как SPEED), QRAW — только чтение   */

static void hex(uint32_t v, int n) {
    uart_putc(' ');
    for (int i = (n - 1) * 4; i >= 0; i -= 4) uart_putc("0123456789abcdef"[(v >> i) & 15]);
}
static void dec(uint32_t v) {
    char b[11]; int n = 0;
    do { b[n++] = '0' + v % 10; v /= 10; } while (v);
    uart_putc(' ');
    while (n) uart_putc(b[--n]);
}

static uint8_t buf[4096];

int main(void) {
    uart_puts("FLASH INFO\r\n");
    flash_init();

    flash_cs(1);
    flash_tx(0x9F);
    uint8_t id[5];
    for (int i = 0; i < 5; i++) id[i] = flash_rx();
    flash_cs(0);
    uart_puts("ID"); for (int i = 0; i < 5; i++) hex(id[i], 2);
    uart_puts(id[0] == 0x01 ? "  (Spansion/Infineon)" : id[0] == 0x20 ? "  (Micron)" :
              id[0] == 0xEF ? "  (Winbond)" : id[0] == 0xC2 ? "  (Macronix)" : "  (?)");
    uart_puts("\r\n");

    flash_read(0, buf, sizeof(buf));
    uart_puts("HEAD"); for (int i = 0; i < 32; i++) hex(buf[i], 2); uart_puts("\r\n");

    uint32_t sync = 0xFFFFFFFFu;
    for (int i = 0; i + 3 < 256; i++)
        if (buf[i] == 0xAA && buf[i+1] == 0x99 && buf[i+2] == 0x55 && buf[i+3] == 0x66) { sync = i; break; }
    uart_puts("SYNC"); hex(sync, 8); uart_puts(sync != 0xFFFFFFFFu ? "  (bitstream)\r\n" : "\r\n");

    uint32_t ff = 0, model = 0;
    for (uint32_t i = 0; i < sizeof(buf); i++) {
        if (buf[i] == 0xFF) ff++;
        if (buf[i] != (uint8_t)((i & 0xFF) ^ ((i >> 8) & 0xFF) ^ 0x5A)) model++;
    }
    uart_puts("FF"); dec(ff); uart_puts(" / 4096\r\n");
    uart_puts("MODEL"); dec(model); uart_puts("\r\n");

    uint32_t t0 = CYCLES(), sum = 0;
    flash_cs(1);
    flash_tx(0x03); flash_tx(0); flash_tx(0); flash_tx(0);
    for (uint32_t i = 0; i < 65536; i++) sum += flash_rx();
    flash_cs(0);
    uint32_t t = CYCLES() - t0;
    /* 64 КБ за t тактов по 10 нс: КБ/с = 64 / (t * 1e-8) = 6400000 / (t / 1000) — в 32 битах */
    uart_puts("SPEED"); dec(t); uart_puts(" cycles,"); dec(6400000u / (t / 1000u));
    uart_puts(" KB/s, sum"); hex(sum, 8); uart_puts("\r\n");

    /* то же по 4 линиям (0x6B) и сверка с однобитным чтением */
    static uint32_t qbuf[1024];
    flash_read_q(0, qbuf, 1024);
    uint32_t qerr = 0;
    for (int i = 0; i < 4096; i++) if (((uint8_t *)qbuf)[i] != buf[i]) qerr++;
    uart_puts("QCMP"); dec(qerr); uart_puts(" errors / 4096\r\n");
    t0 = CYCLES();
    uint32_t qsum = 0;
    for (uint32_t blk = 0; blk < 16; blk++) {
        flash_read_q(blk * 4096, qbuf, 1024);
        for (int i = 0; i < 1024; i++) {
            uint32_t w = qbuf[i];
            qsum += (w & 255) + ((w >> 8) & 255) + ((w >> 16) & 255) + (w >> 24);
        }
    }
    t = CYCLES() - t0;
    uart_puts("QSPEED"); dec(t); uart_puts(" cycles,"); dec(6400000u / (t / 1000u));
    uart_puts(" KB/s, sum"); hex(qsum, 8); uart_puts(qsum == sum ? " OK\r\n" : " MISMATCH\r\n");
    t0 = CYCLES();
    for (uint32_t blk = 0; blk < 16; blk++) flash_read_q(blk * 4096, qbuf, 1024);
    t = CYCLES() - t0;
    uart_puts("QRAW"); dec(t); uart_puts(" cycles,"); dec(6400000u / (t / 1000u)); uart_puts(" KB/s\r\n");

    uart_puts("DONE\r\n");
    for (;;) GPIO = 0xAu;
    return 0;
}
