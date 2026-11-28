#include "soc.h"

/* DDR3 на VexRiscv: доступ CPU через кэши ядра и ddr3_wb_bridge, DMA через
   тот же арбитр, когерентность D-кэша. Числа: hex и dec.
     WORD/BYTE  чтение-запись слов и байта
     ALIAS      маска алиасинга по смещениям 16 Б .. 128 МБ (ожидается 0)
     FILL / CHK1 / CHK32   DMA 1 МБ: такты ui_clk
     STALE      без сброса D-кэша CPU видит СТАРОЕ значение (1 = да, ожидаемо)
     COH        после dcache_flush — новое (ожидается 0 ошибок)
     CPU<-DMA / DMA<-CPU   обмен данными CPU и DMA
     SEQ        чтение 64 КБ из DDR3 подряд, такты CPU на слово (промахи кэша)
     HIT        2 КБ из DDR3 повторно, такты на слово (попадания в D-кэш)
     CONC       DMA CHECK 1 МБ параллельно с CPU: err, такты ui_clk, операций CPU */

#define REGION 0x10100000u
#define LINES  65536u
#define S1     0x12345678u
#define S2     0x0BADF00Du

static unsigned fails;

__attribute__((noinline)) static void hex(uint32_t v) {
    uart_putc(' ');
    for (int i = 28; i >= 0; i -= 4) uart_putc("0123456789abcdef"[(v >> i) & 15]);
}
__attribute__((noinline)) static void dec(uint32_t v) {
    char b[11]; int n = 0;
    do { b[n++] = '0' + v % 10; v /= 10; } while (v);
    uart_putc(' ');
    while (n) uart_putc(b[--n]);
}
static void kv(const char *s, uint32_t v) { uart_puts(s); hex(v); dec(v); uart_puts("\r\n"); }

static uint32_t pat(uint32_t a, uint32_t s) {
    return s ^ (((a >> 2) & 3u) << 30) ^ (0x2Au << 24) ^ ((a >> 4) & 0xFFFFFFu);
}
static void dma(uint32_t op, uint32_t addr, uint32_t len, uint32_t seed, uint32_t maxo) {
    DMA_ADDR = addr; DMA_LEN = len; DMA_SEED = seed; DMA_MAXO = maxo;
    DMA_CTRL = 1u | (op << 1);
}
static void dma_wait(void) { while (DMA_CTRL & 1u) { } }

int main(void) {
    uart_puts("DDR3 VEX\r\n");
    volatile uint32_t *ddr  = (volatile uint32_t *)DDR3_BASE;
    volatile uint8_t  *ddr8 = (volatile uint8_t  *)DDR3_BASE;

    /* 1. слова и байт */
    unsigned e = 0;
    for (unsigned i = 0; i < 64; i++) ddr[i] = 0xA5000000u + i;
    for (unsigned i = 0; i < 64; i++) if (ddr[i] != 0xA5000000u + i) e++;
    ddr8[1] = 0x11;
    if (ddr[0] != 0xA5001100u || ddr[1] != 0xA5000001u) e++;
    kv("WORD/BYTE", e); if (e) fails++;

    /* 2. алиасинг */
    uint32_t mask = 0;
    ddr[0] = 0xCAFE0000u;
    for (unsigned i = 0; i < 24; i++) ddr[(16u << i) >> 2] = 0x5A5A0000u + i;
    dcache_flush();                               /* читать из DDR3, а не из кэша */
    for (unsigned i = 0; i < 24; i++) if (ddr[(16u << i) >> 2] != 0x5A5A0000u + i) mask |= 1u << i;
    if (ddr[0] != 0xCAFE0000u) mask |= 1u << 31;
    kv("ALIAS", mask); if (mask) fails++;

    /* 3. DMA */
    dma(0, REGION, LINES, S1, 32); dma_wait();
    kv("FILL", DMA_CYC);
    dma(1, REGION, LINES, S1, 1); dma_wait();
    kv("CHK1", DMA_CYC); if (DMA_ERR) fails++;
    dma(1, REGION, LINES, S1, 32); dma_wait();
    kv("CHK32", DMA_CYC); if (DMA_ERR) fails++;

    /* 4. когерентность D-кэша: строка в кэше, DMA её перезаписывает */
    volatile uint32_t *c = (volatile uint32_t *)0x10400000u;
    dma(0, 0x10400000u, 64, S1, 32); dma_wait();
    dcache_flush();
    uint32_t old = c[5];                          /* закэшировали */
    dma(0, 0x10400000u, 64, S2, 32); dma_wait();
    uint32_t nf = c[5];                           /* без сброса */
    kv("STALE", nf == old && nf != pat(0x10400014u, S2));
    dcache_flush();
    e = 0;
    for (unsigned i = 0; i < 256; i++) if (c[i] != pat(0x10400000u + i * 4, S2)) e++;
    kv("COH", e); if (e) fails++;

    /* 5. CPU <- DMA */
    dcache_flush();
    e = 0;
    for (uint32_t a = REGION; a < REGION + 0x100000u; a += 0x48D0u) if (*(volatile uint32_t *)a != pat(a, S1)) e++;
    kv("CPU<-DMA", e); if (e) fails++;

    /* 6. DMA <- CPU: отложенная запись и сразу CHECK */
    DMA_ADDR = REGION; DMA_LEN = LINES; DMA_SEED = S1; DMA_MAXO = 32;
    *(volatile uint8_t *)(REGION + 0x123) = 0xEE;
    DMA_CTRL = 3u; dma_wait();
    uart_puts("DMA<-CPU"); hex(DMA_ERR); hex(DMA_FIRST); uart_puts("\r\n");
    if (DMA_ERR != 1 || DMA_FIRST != REGION + 0x120) fails++;
    *(volatile uint8_t *)(REGION + 0x123) = (uint8_t)(pat(REGION + 0x120, S1) >> 24);

    /* 7. скорость CPU <- DDR3 */
    dcache_flush();
    uint32_t sum = 0, t0 = CYCLES();
    for (unsigned i = 0; i < 16384; i++) sum += ((volatile uint32_t *)REGION)[i];
    kv("SEQ", (CYCLES() - t0) >> 14);
    for (unsigned i = 0; i < 512; i++) sum += ((volatile uint32_t *)REGION)[i];
    t0 = CYCLES();
    for (unsigned k = 0; k < 8; k++)
        for (unsigned i = 0; i < 512; i++) sum += ((volatile uint32_t *)REGION)[i];
    kv("HIT", (CYCLES() - t0) >> 12);

    /* 8. CPU и DMA одновременно */
    volatile uint32_t *w = (volatile uint32_t *)0x10300000u;
    uint32_t ops = 0; e = 0;
    dma(1, REGION, LINES, S1, 32);
    while (DMA_CTRL & 1u) {
        w[ops & 0xFFFF] = ops ^ 0x77770000u;
        if (w[ops & 0xFFFF] != (ops ^ 0x77770000u)) e++;
        ops++;
    }
    uart_puts("CONC"); dec(DMA_ERR); dec(DMA_CYC); dec(ops); dec(e); uart_puts("\r\n");
    if (DMA_ERR || e) fails++;

    uart_puts("SUM"); hex(sum); uart_puts("\r\n");
    uart_puts(fails ? "FAIL\r\n" : "PASS\r\n");
    for (;;) GPIO = fails ? 0x5u : 0xAu;
    return 0;
}
