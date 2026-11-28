# arty35t-vexriscv

SoC на ядре **VexRiscv** для Digilent **Arty A7-35T**, 100 МГц: 32 КБ BRAM, DDR3 256 МБ через MIG
(кэшируется I-кэшем и D-кэшем ядра), DMA-генератор трафика, Ethernet MII, UART. Арбитр DDR3,
DMA и Ethernet перенесены из [arty35t-picorv32](https://github.com/putnik47/arty35t-picorv32)
без изменений; новый — мост `ddr3_wb_bridge` между Wishbone ядра и арбитром.

## Схема

```
 CLK100MHZ (100 МГц)                                      │ ui_clk (83,33 МГц)
                                                          │
 VexRiscv ─ iBus ─┬─ BRAM 32 КБ (порт A)                   │
  RV32IM          └──────────┐                            │
  I$ 4 КБ, D$ 4 КБ           ├─ ddr3_wb_bridge ───────────┼─► порт 0 ┐
           ─ dBus ─┬─────────┘  (строка 32 Б = 2 пакета)  │          ├► ddr3_arbiter ─► MIG ─► DDR3L
                   ├─ BRAM (порт B)                        │          │
                   └─ IO: GPIO, UART, такты, Ethernet,     │          │
                          ddr3_dma (регистры) ────────────┼─► порт 1 ┘
```

## Карта адресов

| Адрес | Что |
|---|---|
| `0x0000_0000` | BRAM 32 КБ: `0x0000` загрузчик, `0x0100–0x77FF` программа, `0x7800–0x7FFF` стек |
| `0x1000_0000` | DDR3 256 МБ, **кэшируемая** |
| `0x8200_0000` | GPIO → светодиоды |
| `0x8200_0004/08` | UART: делитель / данные (115200) |
| `0x8200_000C` | счётчик тактов (CSR `cycle` в этом варианте ядра читается как 0) |
| `0x8210_0000` | Ethernet: буферы TX/RX и управление |
| `0x8300_0000` | DMA DDR3: `CTRL ADDR LEN SEED MAXOUT ERRORS CYCLES FIRST` |

Бит 31 = 1 — некэшируемая зона ядра; периферия получает адрес без него, поэтому модули
из arty35t-picorv32 работают на тех же адресах.

**Когерентность.** D-кэш write-through: записи CPU в DDR3 видны DMA сразу (DMA не стартует, пока
отложенная запись моста не дошла до арбитра). После того как DMA записал в DDR3, программа
сбрасывает D-кэш: `dcache_flush()` в `soc.h` (`.word 0x500F`, как в LiteX). Проверено на плате:
без сброса CPU видит старое значение, после сброса — новое.

## Сравнение с PicoRV32 на плате (такты на элемент, один и тот же `bench.c`, BRAM)

| | PicoRV32 (FAST_MUL/DIV/BARREL, BRAM без ожидания) | VexRiscv | ускорение |
|---|---|---|---|
| чтение памяти | 21 | 10 | 2,1× |
| чтение со сверкой | 42 | 15 | 2,8× |
| копирование | 21 | 10 | 2,1× |
| CRC32 побитовый, на байт | 204 | 91 | 2,2× |
| LCG (умножение), на шаг | 32 | 18 | 1,8× |
| `core_test` целиком | 4 126 566 | 1 818 048 | 2,3× |

## DDR3 на плате (`firmware_c/ddr3_test.c`, 1 МБ)

| | |
|---|---|
| DMA запись / чтение (32 в полёте) | 73 474 / 68 276 тактов ui_clk ≈ 1190 / 1280 МБ/с |
| CPU: чтение DDR3 подряд через кэш | 13 тактов на слово (промах — строка 32 Б) |
| CPU: попадания в D-кэш | 6 тактов на слово |
| CPU и DMA одновременно | CPU — 3169 пар запись+чтение (PicoRV32: 1477), DMA медленнее на 16 % |

Ресурсы всего SoC: 7287 LUT (35 %), 13 BRAM-тайлов, 4 DSP; тайминги на 100 МГц, запас +1,25 нс.

## Сборка и запуск

```
vivado -mode batch -source create_project.tcl    # проект + генерация MIG (ip/mig.prj)
powershell -File build_boot.ps1                  # загрузчик -> firmware/firmware.hex
vivado -mode batch -source build_bitstream.tcl
powershell -File build_firmware.ps1 -Src firmware_c/ddr3_test.c
powershell -File reset_and_upload.ps1            # прошить FPGA и залить программу по UART
```

Программы: `ddr3_test.c`, `core_test.c` (самопроверка ядра), `bench.c` (тот же код, что на
PicoRV32), `eth_echo.c` (UDP echo на 192.168.1.10:50000, на плате ещё не проверен).

## Симуляция

- `sim/run_soc_sim.ps1 -Src firmware_c/ddr3_test.c` — весь `vex_soc` с поведенческой моделью MIG
  (`sim/mig_ui_model.v`) и настоящей прошивкой; результаты совпадают с платой

`third_party/vexriscv/VexRiscv.v` — см. `SOURCE.md` (MIT). `src/simpleuart.v` — из
[YosysHQ/picorv32](https://github.com/YosysHQ/picorv32) (ISC).
