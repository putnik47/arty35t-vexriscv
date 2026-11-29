#include <stdint.h>

/* Проверка ядра VexRiscv SMP и шины linux_soc до запуска OpenSBI: кладётся
   во flash вместо OpenSBI (тот же адрес 0x40F0_0000), lboot прыгает сюда.
   Печатает результаты по LiteUART: атомарные операции (A), LR/SC, умножение
   и деление (M), ловушка ecall в M-режиме, mtime CLINT, память DDR3. */

#define UART_RXTX    (*(volatile uint32_t *)0xF0001000)
#define UART_TXFULL  (*(volatile uint32_t *)0xF0001004)
#define LEDS         (*(volatile uint32_t *)0xF0002000)
#define MTIME_LO     (*(volatile uint32_t *)0xF001BFF8)

static void putc_(char c) { while (UART_TXFULL) { } UART_RXTX = (uint8_t)c; }
static void puts_(const char *s) { while (*s) putc_(*s++); }
static void hex(uint32_t v) { for (int i = 28; i >= 0; i -= 4) putc_("0123456789abcdef"[(v >> i) & 15]); }
static int fails;
static void check(const char *name, uint32_t got, uint32_t want) {
    puts_(name); puts_(" "); hex(got);
    if (got == want) puts_(" OK\r\n"); else { puts_(" FAIL want "); hex(want); puts_("\r\n"); fails++; }
}

static volatile uint32_t trap_cause, trap_count;
__attribute__((interrupt("machine"), aligned(4))) static void trap(void) {
    uint32_t c, epc;
    __asm volatile("csrr %0, mcause" : "=r"(c));
    __asm volatile("csrr %0, mepc" : "=r"(epc));
    trap_cause = c; trap_count++;
    __asm volatile("csrw mepc, %0" :: "r"(epc + 4));
}

static volatile uint32_t word = 5;
static uint32_t arr[4096];

int main(void) {
    puts_("SMP TEST at 0x40F00000\r\n");
    uint32_t old;
    __asm volatile("amoadd.w %0, %2, (%1)" : "=r"(old) : "r"(&word), "r"(7u) : "memory");
    check("amoadd old", old, 5); check("amoadd new", word, 12);
    __asm volatile("amoswap.w %0, %2, (%1)" : "=r"(old) : "r"(&word), "r"(0x55u) : "memory");
    check("amoswap", word, 0x55);
    uint32_t v, fail;
    __asm volatile("lr.w %0, (%2)\n sc.w %1, %3, (%2)" : "=&r"(v), "=&r"(fail) : "r"(&word), "r"(0x77u) : "memory");
    check("lr.w", v, 0x55); check("sc.w rc", fail, 0); check("sc.w mem", word, 0x77);

    volatile uint32_t a = 123456789u, b = 1000u;
    check("mul", a * b, 123456789u * 1000u);
    check("div", a / b, 123456);
    check("rem", a % b, 789);

    uint32_t misa;
    __asm volatile("csrr %0, misa" : "=r"(misa));
    puts_("misa "); hex(misa); puts_("\r\n");

    __asm volatile("csrw mtvec, %0" :: "r"(trap));
    __asm volatile("ecall");
    check("ecall mcause", trap_cause, 11);

    uint32_t t0 = MTIME_LO; for (volatile int i = 0; i < 1000; i++) { } uint32_t t1 = MTIME_LO;
    puts_("mtime delta "); hex(t1 - t0); puts_(t1 != t0 ? " OK\r\n" : " FAIL\r\n");
    if (t1 == t0) fails++;

    for (uint32_t i = 0; i < 4096; i++) arr[i] = i * 2654435761u;
    uint32_t bad = 0;
    for (uint32_t i = 0; i < 4096; i++) if (arr[i] != i * 2654435761u) bad++;
    check("ddr arr errors", bad, 0);

    puts_(fails ? "SMP TEST FAIL\r\n" : "SMP TEST PASS\r\n");
    for (;;) LEDS = fails ? 5 : 0xA;
}
