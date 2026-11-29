# FreeRTOS-Kernel V11.1.0

Файлы из [FreeRTOS/FreeRTOS-Kernel](https://github.com/FreeRTOS/FreeRTOS-Kernel), тег `V11.1.0`
(коммит `dbf70559b27d39c1fdb68dfb9a32140b6a6777a0`), лицензия MIT — `LICENSE.md`.

| Здесь | В FreeRTOS-Kernel |
|---|---|
| `tasks.c queue.c list.c timers.c` | корень |
| `include/*.h` | `include/` |
| `portable/RISC-V/{port.c,portASM.S,portContext.h,portmacro.h}` | `portable/GCC/RISC-V/` |
| `portable/RISC-V/freertos_risc_v_chip_specific_extensions.h` | `portable/GCC/RISC-V/chip_specific_extensions/RISCV_MTIME_CLINT_no_extensions/` |
| `portable/MemMang/heap_4.c` | `portable/MemMang/` |

Единственное изменение: в `portable/RISC-V/port.c` чтение CSR `mhartid` заменено на 0 —
у варианта VexRiscv «standard» этого CSR нет, а ядро в SoC одно.
