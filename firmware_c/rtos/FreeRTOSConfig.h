#ifndef FREERTOS_CONFIG_H
#define FREERTOS_CONFIG_H

/* FreeRTOS на arty35t-vexriscv: VexRiscv RV32IM, 100 МГц, CLINT в vex_soc. */

/* таймер: mtime считает такты CPU (100 МГц) */
#define configMTIME_BASE_ADDRESS                ( 0x8400BFF8UL )
#define configMTIMECMP_BASE_ADDRESS             ( 0x84004000UL )
#define configCPU_CLOCK_HZ                      ( 100000000UL )
#define configTICK_RATE_HZ                      ( 1000 )

#define configUSE_PREEMPTION                    1
#define configUSE_TIME_SLICING                  1
#define configUSE_PORT_OPTIMISED_TASK_SELECTION 0
#define configMAX_PRIORITIES                    5
#define configMINIMAL_STACK_SIZE                ( 160 )        /* слов */
#define configMAX_TASK_NAME_LEN                 12
#define configTICK_TYPE_WIDTH_IN_BITS           TICK_TYPE_WIDTH_32_BITS
#define configIDLE_SHOULD_YIELD                 1
#define configUSE_TASK_NOTIFICATIONS            1
#define configUSE_MUTEXES                       1
#define configUSE_RECURSIVE_MUTEXES             0
#define configUSE_COUNTING_SEMAPHORES           1
#define configQUEUE_REGISTRY_SIZE               0

/* память: куча heap_4 в .bss, всё внутри BRAM 32 КБ */
#define configSUPPORT_DYNAMIC_ALLOCATION        1
#define configSUPPORT_STATIC_ALLOCATION         0
#ifndef HEAP_KB
#define HEAP_KB                                 10    /* BRAM; для DDR3-сборки можно -DHEAP_KB=256 */
#endif
#define configTOTAL_HEAP_SIZE                   ( HEAP_KB * 1024 )
#define configISR_STACK_SIZE_WORDS              ( 256 )
#define configAPPLICATION_ALLOCATED_HEAP        0

/* хуки и проверки */
#define configUSE_IDLE_HOOK                     0
#define configUSE_TICK_HOOK                     0
#define configCHECK_FOR_STACK_OVERFLOW          2
#define configUSE_MALLOC_FAILED_HOOK            1
#define configUSE_TRACE_FACILITY                0
#define configGENERATE_RUN_TIME_STATS           0
#define configUSE_STATS_FORMATTING_FUNCTIONS    0
void vAssertCalled( unsigned line, const char * file );
#define configASSERT( x )                       if( !( x ) ) vAssertCalled( __LINE__, __FILE__ )

/* программные таймеры */
#define configUSE_TIMERS                        1
#define configTIMER_TASK_PRIORITY               ( configMAX_PRIORITIES - 1 )
#define configTIMER_QUEUE_LENGTH                8
#define configTIMER_TASK_STACK_DEPTH            ( configMINIMAL_STACK_SIZE )

#define INCLUDE_vTaskDelay                      1
#define INCLUDE_xTaskDelayUntil                 1
#define INCLUDE_vTaskDelete                     1
#define INCLUDE_uxTaskGetStackHighWaterMark     1
#define INCLUDE_xTaskGetSchedulerState          1
#define INCLUDE_vTaskSuspend                    1

#endif /* FREERTOS_CONFIG_H */
