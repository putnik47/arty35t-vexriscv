/* Демо FreeRTOS на arty35t-vexriscv (VexRiscv, 100 МГц, тик 1 мс от CLINT).
 *
 * Задачи:
 *   led0     LED0 меняется каждые 500 мс (xTaskDelayUntil — точный период)
 *   led1     LED1 — каждые 125 мс
 *   (таймер) LED2 — программный таймер FreeRTOS, 300 мс
 *   prod     каждые 10 мс кладёт в очередь растущий счётчик
 *   cons     забирает из очереди, проверяет, что ничего не потеряно и порядок верный
 *   eth      UDP echo на 192.168.1.10:50000 (как firmware_c/eth_echo.c), опрос раз в 1 мс
 *   stats    раз в STATS_MS печатает в UART: время, такты CPU на тик (ожидается 100000),
 *            сколько чисел прошло через очередь и ошибок, свободную кучу, запас стеков
 *
 * UART общий — печать под мьютексом; GPIO общий — изменения в критической секции.
 * В GPIO всегда стоит бит 4 (маркер «RTOS работает»), чтобы тестбенч не принял
 * значения светодиодов за код завершения (0xA/0x5). */

#include <stdint.h>
#include "soc.h"
#include "FreeRTOS.h"
#include "task.h"
#include "queue.h"
#include "semphr.h"
#include "timers.h"

#ifndef STATS_MS
#define STATS_MS   1000
#endif
#ifndef STOP_AFTER                    /* для симуляции: сколько отчётов, потом стоп */
#define STOP_AFTER 0
#endif

#define GPIO_TAG   0x10u

extern void freertos_risc_v_trap_handler(void);

static SemaphoreHandle_t uart_mtx;
static QueueHandle_t     q;
static volatile uint32_t gpio_shadow = GPIO_TAG;
static volatile uint32_t q_count, q_errors, eth_echoes, eth_frames;
static TaskHandle_t h_led0, h_led1, h_prod, h_cons, h_eth, h_stats;

/* ---------- вывод ---------- */
static void putx(uint32_t v) {
    for (int i = 28; i >= 0; i -= 4) uart_putc("0123456789abcdef"[(v >> i) & 15]);
}
static void putd(uint32_t v) {
    char b[11]; int n = 0;
    do { b[n++] = '0' + v % 10; v /= 10; } while (v);
    while (n) uart_putc(b[--n]);
}
static void kv(const char *k, uint32_t v) { uart_puts(k); putd(v); }

static void led_toggle(uint32_t bit) {
    taskENTER_CRITICAL();
    gpio_shadow ^= bit;
    GPIO = gpio_shadow;
    taskEXIT_CRITICAL();
}

/* ---------- задачи ---------- */
static void led_task(void *arg) {
    uint32_t bit = (uint32_t)arg;
    TickType_t period = pdMS_TO_TICKS(bit == 1u ? 500 : 125);
    TickType_t last = xTaskGetTickCount();
    for (;;) {
        xTaskDelayUntil(&last, period);
        led_toggle(bit);
    }
}

static void led2_timer(TimerHandle_t t) { (void)t; led_toggle(4u); }

static void prod_task(void *arg) {
    (void)arg;
    uint32_t n = 0;
    TickType_t last = xTaskGetTickCount();
    for (;;) {
        xTaskDelayUntil(&last, pdMS_TO_TICKS(10));
        n++;
        if (xQueueSend(q, &n, 0) != pdPASS) q_errors++;   /* очередь не должна переполняться */
    }
}

static void cons_task(void *arg) {
    (void)arg;
    uint32_t expect = 1, v;
    for (;;) {
        if (xQueueReceive(q, &v, portMAX_DELAY) == pdPASS) {
            if (v != expect) q_errors++;
            expect = v + 1;
            q_count++;
        }
    }
}

/* --- UDP echo: та же логика, что в eth_echo.c --- */
#define ETH_HDR_LEN  14
#define IP_HDR_LEN   20
#define UDP_HDR_LEN  8
#define PAYLOAD_OFF  (ETH_HDR_LEN + IP_HDR_LEN + UDP_HDR_LEN)
#define MIN_FRAME    60
#define OUR_IP       0xC0A8010Au   /* 192.168.1.10, как в mii_rx.v */
#define ECHO_PORT    50000u

static inline uint8_t rx_byte(unsigned i) { return ((volatile uint8_t *)ETH_RXBUF)[i]; }
static inline void tx_byte(unsigned i, uint8_t v) { ((volatile uint8_t *)ETH_TXBUF)[i] = v; }

static void eth_send(unsigned len) {
    if (len < MIN_FRAME) { for (unsigned i = len; i < MIN_FRAME; i++) tx_byte(i, 0); len = MIN_FRAME; }
    ETH_TXCTRL = len;
    while (ETH_TXCTRL & 1) taskYIELD();
}

static void handle_frame(unsigned len) {
    if (len < PAYLOAD_OFF) return;
    unsigned ethertype = ((unsigned)rx_byte(12) << 8) | rx_byte(13);
    if (ethertype != 0x0800 || rx_byte(14) != 0x45 || rx_byte(23) != 0x11) return;
    uint32_t dst_ip = ((uint32_t)rx_byte(30) << 24) | ((uint32_t)rx_byte(31) << 16) |
                      ((uint32_t)rx_byte(32) << 8) | rx_byte(33);
    unsigned dst_port = ((unsigned)rx_byte(36) << 8) | rx_byte(37);
    if (dst_ip != OUR_IP || dst_port != ECHO_PORT) return;

    for (unsigned i = 0; i < 6; i++) tx_byte(i, rx_byte(6 + i));
    tx_byte(6, 0x02); tx_byte(7, 0x00); tx_byte(8, 0x00);
    tx_byte(9, 0x00); tx_byte(10, 0x00); tx_byte(11, 0x01);
    tx_byte(12, 0x08); tx_byte(13, 0x00);
    for (unsigned i = 0; i < IP_HDR_LEN; i++) tx_byte(ETH_HDR_LEN + i, rx_byte(ETH_HDR_LEN + i));
    for (unsigned i = 0; i < 4; i++) {
        tx_byte(ETH_HDR_LEN + 12 + i, rx_byte(ETH_HDR_LEN + 16 + i));
        tx_byte(ETH_HDR_LEN + 16 + i, rx_byte(ETH_HDR_LEN + 12 + i));
    }
    unsigned u = ETH_HDR_LEN + IP_HDR_LEN;
    tx_byte(u + 0, rx_byte(u + 2)); tx_byte(u + 1, rx_byte(u + 3));
    tx_byte(u + 2, rx_byte(u + 0)); tx_byte(u + 3, rx_byte(u + 1));
    tx_byte(u + 4, rx_byte(u + 4)); tx_byte(u + 5, rx_byte(u + 5));
    tx_byte(u + 6, 0); tx_byte(u + 7, 0);
    for (unsigned i = PAYLOAD_OFF; i < len; i++) tx_byte(i, rx_byte(i));
    eth_send(len);
    eth_echoes++;
}

static void eth_task(void *arg) {
    (void)arg;
    for (;;) {
        uint32_t st = ETH_RXSTATUS;
        if (st & 1) {
            eth_frames++;
            handle_frame((st >> 8) & 0xFF);
            ETH_RXSTATUS = 1;                       /* ACK */
        } else {
            vTaskDelay(1);
        }
    }
}

static void stats_task(void *arg) {
    (void)arg;
    unsigned reports = 0;
    TickType_t t0 = xTaskGetTickCount();
    uint32_t   c0 = CYCLES();
    TickType_t last = t0;
    for (;;) {
        xTaskDelayUntil(&last, pdMS_TO_TICKS(STATS_MS));
        TickType_t t1 = xTaskGetTickCount();
        uint32_t   c1 = CYCLES();
        uint32_t cyc_per_tick = (t1 != t0) ? (c1 - c0) / (t1 - t0) : 0;
        t0 = t1; c0 = c1;

        xSemaphoreTake(uart_mtx, portMAX_DELAY);
        kv("t=", t1); kv(" ms cyc/tick=", cyc_per_tick);
        kv(" q=", q_count); kv(" qerr=", q_errors);
        kv(" eth=", eth_frames); kv("/", eth_echoes);
        kv(" heap=", xPortGetFreeHeapSize()); kv(" min=", xPortGetMinimumEverFreeHeapSize());
        kv(" stk(led0,prod,cons,eth,stats)=", uxTaskGetStackHighWaterMark(h_led0));
        kv(",", uxTaskGetStackHighWaterMark(h_prod)); kv(",", uxTaskGetStackHighWaterMark(h_cons));
        kv(",", uxTaskGetStackHighWaterMark(h_eth));  kv(",", uxTaskGetStackHighWaterMark(NULL));
        uart_puts("\r\n");
        xSemaphoreGive(uart_mtx);

        if (STOP_AFTER && ++reports >= STOP_AFTER) {
            xSemaphoreTake(uart_mtx, portMAX_DELAY);
            uart_puts(q_errors ? "RTOS FAIL\r\n" : "RTOS PASS\r\n");
            GPIO = 0xD0D0D0D0u;                    /* стоп для тестбенча */
            for (;;) { }
        }
    }
}

/* ---------- хуки FreeRTOS ---------- */
static void die(const char *what, uint32_t a) {
    taskDISABLE_INTERRUPTS();
    uart_puts("\r\n*** "); uart_puts(what); uart_putc(' '); putx(a); uart_puts("\r\n");
    for (;;) GPIO = 0x5u;
}
void vAssertCalled(unsigned line, const char *file) { (void)file; die("assert line", line); }
void vApplicationMallocFailedHook(void) { die("malloc failed", 0); }
void vApplicationStackOverflowHook(TaskHandle_t t, char *name) { (void)t; uart_puts(name); die("stack overflow", 0); }

/* исключение, которое порт не обрабатывает сам (не ecall): печатаем и стоп */
void freertos_risc_v_application_exception_handler(uint32_t mcause) {
    uint32_t mepc;
    __asm volatile("csrr %0, mepc" : "=r"(mepc));
    uart_puts("\r\n*** exception mcause="); putx(mcause);
    die("mepc", mepc);
}

int main(void) {
    __asm volatile("csrw mtvec, %0" :: "r"(freertos_risc_v_trap_handler));
    uart_puts("\r\nFreeRTOS " tskKERNEL_VERSION_NUMBER " on VexRiscv, tick 1 ms\r\n");
    GPIO = gpio_shadow;

    uart_mtx = xSemaphoreCreateMutex();
    q        = xQueueCreate(8, sizeof(uint32_t));
    TimerHandle_t t = xTimerCreate("led2", pdMS_TO_TICKS(300), pdTRUE, NULL, led2_timer);
    configASSERT(uart_mtx && q && t);
    xTimerStart(t, 0);

    xTaskCreate(led_task,   "led0",  configMINIMAL_STACK_SIZE, (void *)1u, 1, &h_led0);
    xTaskCreate(led_task,   "led1",  configMINIMAL_STACK_SIZE, (void *)2u, 1, &h_led1);
    xTaskCreate(prod_task,  "prod",  configMINIMAL_STACK_SIZE, NULL,       2, &h_prod);
    xTaskCreate(cons_task,  "cons",  configMINIMAL_STACK_SIZE, NULL,       2, &h_cons);
    xTaskCreate(eth_task,   "eth",   configMINIMAL_STACK_SIZE, NULL,       1, &h_eth);
    xTaskCreate(stats_task, "stats", configMINIMAL_STACK_SIZE * 2, NULL,   1, &h_stats);
    configASSERT(h_led0 && h_led1 && h_prod && h_cons && h_eth && h_stats);

    vTaskStartScheduler();
    die("scheduler returned", 0);
    return 0;
}
