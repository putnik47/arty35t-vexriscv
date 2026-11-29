#include <stdint.h>

/* Загрузчик Linux в BRAM linux_soc (сброс ядра — на 0x0). Читает из SPI flash
   (четырёхбитным чтением 0x6B) таблицу образов с адреса 0x18_0000 (сразу
   после битстрима ~1 МБ: ядро и rootfs вместе занимают больше 12 МБ):
     +0  магия 0x42584E4C ("LNXB")   +4  число образов N
     +8  адрес перехода (OpenSBI)    +12 аргумент a1 (адрес device tree)
     +16 N записей по 16 байт: смещение во flash (от начала таблицы), адрес
         загрузки, длина (кратна 4), сумма 32-битных слов
   (make_linux_image.py). Копирует образы в DDR3, сверяет суммы и прыгает на
   OpenSBI: a0 = 0 (номер hart), a1 = device tree. Дальше OpenSBI запускает
   ядро с 0x4000_0000.
   Перед загрузкой — короткая проверка DDR3 (запись/чтение 64 КБ). */

#define UART_RXTX    (*(volatile uint32_t *)0xF0001000)
#define UART_TXFULL  (*(volatile uint32_t *)0xF0001004)
#define LEDS         (*(volatile uint32_t *)0xF0002000)
#define QSPI_CTRL    (*(volatile uint32_t *)0xF0003000)
#define QSPI_TX      (*(volatile uint32_t *)0xF0003004)
#define QSPI_QUAD    (*(volatile uint32_t *)0xF000300C)
#define MTIME_LO     (*(volatile uint32_t *)0xF001BFF8)

#define FLASH_TABLE  0x180000u
#define MAGIC        0x42584E4Cu
#define TIMEBASE     100000000u           /* mtime, Гц */

static void putc_(char c) { while (UART_TXFULL) { } UART_RXTX = (uint8_t)c; }
static void puts_(const char *s) { while (*s) putc_(*s++); }
static void hex(uint32_t v) {
    for (int i = 28; i >= 0; i -= 4) putc_("0123456789abcdef"[(v >> i) & 15]);
}
static void dec(uint32_t v) {
    char b[11]; int n = 0;
    do { b[n++] = (char)('0' + v % 10); v /= 10; } while (v);
    while (n) putc_(b[--n]);
}

static void flash_tx(uint8_t b) { QSPI_TX = b; }
static void flash_read_q(uint32_t addr, uint32_t *dst, uint32_t n) {
    QSPI_CTRL = 1;
    flash_tx(0x6B); flash_tx((uint8_t)(addr >> 16)); flash_tx((uint8_t)(addr >> 8)); flash_tx((uint8_t)addr);
    QSPI_QUAD = 0;                         /* 8 тактов ожидания, отпустить DQ */
    while (n--) *dst++ = QSPI_QUAD;
    QSPI_CTRL = 0;
}

static int ddr_test(void) {
    volatile uint32_t *p = (volatile uint32_t *)0x40000000u;
    for (uint32_t i = 0; i < 16384; i++) p[i] = i * 0x9E3779B9u ^ 0x5A5A0000u;
    int err = 0;
    for (uint32_t i = 0; i < 16384; i++) if (p[i] != (i * 0x9E3779B9u ^ 0x5A5A0000u)) err++;
    return err;
}

int main(void) {
    LEDS = 1;
    puts_("\r\nLBOOT linux_soc (VexRiscv SMP)\r\n");
    QSPI_CTRL = 0; flash_tx(0); flash_tx(0);          /* STARTUPE2 съедает первые фронты SCK */

    int e = ddr_test();
    puts_("DDR3 test: "); dec((uint32_t)e); puts_(e ? " errors\r\n" : " errors - OK\r\n");
    if (e) for (;;) LEDS = 5;

    uint32_t h[4];
    flash_read_q(FLASH_TABLE, h, 4);
    if (h[0] != MAGIC || h[1] == 0 || h[1] > 8) {
        puts_("no LNXB table in flash at 0x180000\r\n");
        for (;;) LEDS = 5;
    }
    uint32_t n = h[1], entry = h[2], arg1 = h[3];
    LEDS = 2;
    uint32_t t0 = MTIME_LO, total = 0;
    for (uint32_t k = 0; k < n; k++) {
        uint32_t ent[4];                   /* смещение, адрес, длина, сумма */
        flash_read_q(FLASH_TABLE + 16 + 16 * k, ent, 4);
        puts_("  "); hex(ent[1]); puts_(" <- flash "); hex(FLASH_TABLE + ent[0]);
        puts_(", "); dec(ent[2]); puts_(" bytes");
        uint32_t *dst = (uint32_t *)ent[1];
        /* кусками по 64 КБ: CS не держится слишком долго, есть точки для прогресса */
        for (uint32_t off = 0; off < ent[2]; off += 65536) {
            uint32_t len = ent[2] - off; if (len > 65536) len = 65536;
            flash_read_q(FLASH_TABLE + ent[0] + off, dst + off / 4, len / 4);
        }
        uint32_t sum = 0;
        for (uint32_t i = 0; i < ent[2] / 4; i++) sum += dst[i];
        if (sum != ent[3]) {
            puts_(" BAD SUM "); hex(sum); puts_(" want "); hex(ent[3]); puts_("\r\n");
            for (;;) LEDS = 5;
        }
        puts_(" OK\r\n");
        total += ent[2];
    }
    uint32_t ms = (MTIME_LO - t0) / (TIMEBASE / 1000u);
    puts_("loaded "); dec(total); puts_(" bytes in "); dec(ms); puts_(" ms, jump "); hex(entry);
    puts_(" a1="); hex(arg1); puts_("\r\n");
    LEDS = 3;

    __asm volatile("fence.i");
    register uint32_t a0 __asm("a0") = 0;
    register uint32_t a1 __asm("a1") = arg1;
    register uint32_t a2 __asm("a2") = 0;
    __asm volatile("jr %3" :: "r"(a0), "r"(a1), "r"(a2), "r"(entry));
    for (;;) { }
}
