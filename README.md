# arty35t-vexriscv

Прототип SoC на ядре **VexRiscv** для Digilent **Arty A7-35T**, 100 МГц. Сделан, чтобы честно
сравнить ядро с PicoRV32 из [arty35t-picorv32](https://github.com/putnik47/arty35t-picorv32)
на той же плате, той же частоте и тех же программах, прежде чем переносить DDR3 и периферию.

## Состав

- `third_party/vexriscv/VexRiscv.v` — RV32IM, 5 стадий, I-кэш и D-кэш по 4 КБ, Wishbone (см. `SOURCE.md`)
- `src/vex_top.v` — двухпортовая BRAM 32 КБ (порт A — iBus, порт B — dBus), UART, светодиоды, счётчик тактов
- `firmware_c/` — UART-загрузчик (с `fence.i` перед запуском программы), `core_test.c`, `bench.c`

| Адрес | Что |
|---|---|
| `0x0000_0000` | BRAM 32 КБ: `0x0000` загрузчик, `0x0100–0x77FF` программа, `0x7800–0x7FFF` стек |
| `0x8000_0000` | GPIO → светодиоды |
| `0x8000_0004/08` | UART: делитель / данные (115200) |
| `0x8000_000C` | счётчик тактов (CSR `cycle` в этом варианте ядра читается как 0) |

Периферия — выше `0x8000_0000`: для ядра это некэшируемая зона.

## Сравнение с PicoRV32 на плате (такты на элемент, один и тот же `bench.c`)

| | PicoRV32 (FAST_MUL/DIV/BARREL, BRAM без ожидания) | VexRiscv | ускорение |
|---|---|---|---|
| чтение памяти | 21 | 10 | 2,1× |
| чтение со сверкой | 42 | 15 | 2,8× |
| копирование | 21 | 10 | 2,1× |
| CRC32 побитовый, на байт | 204 | 91 | 2,2× |
| LCG (умножение), на шаг | 32 | 18 | 1,8× |
| `core_test` целиком | 4 126 566 | 1 818 048 | 2,3× |

Контрольные суммы на обоих ядрах совпадают. Ресурсы прототипа: 1818 LUT, 13 BRAM-тайлов, 4 DSP;
тайминги на 100 МГц с запасом +1,56 нс. Результаты на плате совпали с симуляцией до такта.

## Сборка и запуск

```
powershell -File build_boot.ps1                  # загрузчик -> firmware/firmware.hex
vivado -mode batch -source create_project.tcl
vivado -mode batch -source build_bitstream.tcl
powershell -File build_firmware.ps1 -Src firmware_c/bench.c
powershell -File reset_and_upload.ps1            # прошить FPGA и залить программу по UART
```

Симуляция всего `vex_top` с программой: `powershell -File sim\run_vex_sim.ps1 -Src firmware_c/core_test.c`.

`src/simpleuart.v` — из [YosysHQ/picorv32](https://github.com/YosysHQ/picorv32) (ISC).
