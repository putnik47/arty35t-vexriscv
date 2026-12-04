# arty35t-vexriscv

[English](README.md) | **Русский**

SoC на ядре **VexRiscv** для Digilent **Arty A7-35T**, 100 МГц: 32 КБ BRAM, DDR3 256 МБ через MIG
(кэшируется I-кэшем и D-кэшем ядра), DMA-генератор трафика, Ethernet MII, UART. Арбитр DDR3,
DMA и Ethernet перенесены из [arty35t-picorv32](https://github.com/putnik47/arty35t-picorv32)
без изменений; новый — мост `ddr3_wb_bridge` между Wishbone ядра и арбитром.

Второй SoC — для **Linux**: ядро VexRiscv SMP с MMU, Linux 6.12 сам загружается из flash до консоли (раздел [Linux](#linux)).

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
| `0x8400_0000` | CLINT (раскладка SiFive): `+0x0000` msip, `+0x4000` mtimecmp, `+0xBFF8` mtime (100 МГц) |
| `0x8500_0000` | SPI flash (`qspi_ctrl`): `+0` CTRL (CS), `+4` TX байт, `+8` RX (передать 0x00 и принять), `+C` QUAD (такты ожидания / 4 байта по 4 линиям) |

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

Ресурсы всего SoC: 7461 LUT (36 %), 13 BRAM-тайлов, 4 DSP; тайминги на 100 МГц, запас +1,42 нс.

## FreeRTOS

FreeRTOS-Kernel V11.1.0 (`third_party/freertos`, порт GCC/RISC-V с CLINT; единственное изменение —
`mhartid` = 0, см. `SOURCE.md`). Тик 1 мс от CLINT. Демо `firmware_c/rtos/rtos_demo.c`: три светодиода
(две задачи и программный таймер), очередь производитель → потребитель, UDP echo в отдельной задаче,
статистика в UART под мьютексом. Сборка: `powershell -File build_rtos.ps1`, затем `reset_and_upload.ps1
-BinPath firmware_c/app.bin`. На плате:

```
FreeRTOS V11.1.0 on VexRiscv, tick 1 ms
t=1000 ms cyc/tick=99995 q=100 qerr=0 eth=0/0 heap=3088 min=3088 stk(led0,prod,cons,eth,stats)=113,113,105,109,265
t=2000 ms cyc/tick=100000 q=200 qerr=0 eth=0/0 heap=3088 min=3088 stk(led0,prod,cons,eth,stats)=113,113,105,109,257
```

15 КБ кода + 10 КБ кучи, всё в BRAM.

## Программы из DDR3

Штатный загрузчик (в битстриме) кладёт в BRAM второй загрузчик `firmware_c/ddrload.c`; тот принимает
по UART образ любого размера (длина, данные, контрольная сумма), пишет его в DDR3 с `0x1000_0000`,
сверяет, сбрасывает I-кэш и прыгает туда. Код, данные, `.bss` и куча — в DDR3 (кэшируются), стек — в BRAM.

```
powershell -File build_firmware.ps1 -Src firmware_c/ddrload.c ; copy firmware_cpp.bin firmware_cddrload.bin
powershell -File build_firmware.ps1 -Src firmware_c/big_test.c -Ld firmware_c/link_ddr.ld
powershell -File upload_ddr.ps1 -Image firmware_c/app.bin -Seconds 12
```

На плате: `core_test` из DDR3 — 1 821 854 такта против 1 818 048 из BRAM (+0,2 %, холодные промахи
I-кэша); `bench` — те же такты на элемент; `big_test.c` — образ 66 КБ (64 КБ констант, вдвое больше всей
BRAM) — PASS; FreeRTOS целиком из DDR3 с кучей 256 КБ (`build_rtos.ps1 -Ld firmware_c/link_ddr.ld
-Defines -DHEAP_KB=256`) — 254 992 байта свободно, тик и очередь как в BRAM. Загрузка идёт на скорости
UART: 66 КБ примерно за 6 с.

## SPI flash

Конфигурационная flash платы (Micron, JEDEC ID `20 BA 18`, 16 МБ) доступна программе через
`qspi_ctrl.v`: SPI mode 0, 25 МГц, SCK на выделенную ножку CCLK через `STARTUPE2`. Команда и адрес
идут по одной линии, данные можно принимать и по четырём — команда `0x6B` (Quad Output Fast Read):
регистр `+0xC` по записи даёт 8 тактов ожидания и отпускает все DQ (до спада SCK, после которого
flash начинает выдавать данные), по чтению принимает 4 байта за 8 тактов SCK. Снятие CS возвращает
линии FPGA через 3 такта (flash к тому времени отпускает их сама). Функции — в `soc.h`
(`flash_init`, `flash_read` — однобитное `0x03`, `flash_read_q` — четырёхбитное `0x6B`).

`firmware_c/flash_info.c` (только чтение): ID, первые байты, поиск слова синхронизации битстрима,
сверка четырёхбитного чтения с однобитным и скорость. На плате:

| Чтение 64 КБ | Тактов CPU | Скорость |
|---|---|---|
| `0x03`, 1 линия, побайтно | 2 818 216 | 2,27 МБ/с |
| `0x6B`, 4 линии, со счётом суммы байтов | 940 040 | 6,8 МБ/с |
| `0x6B`, 4 линии, только чтение в память | 691 009 | **9,3 МБ/с** (74 % от предела 12,5 МБ/с) |

Четырёхбитное чтение совпало с однобитным (`QCMP 0`). Симуляция (`sim/spi_flash_model.v` теперь
умеет `0x6B` и ловит одновременное ведение DQ моделью и FPGA) дала те же такты.

## Автономная загрузка из flash

Загрузчик `boot.c` (до 1 КБ, `0x0000–0x03FF`, сейчас 833 байта) после сброса ~3 с печатает `BOOT` и ждёт программу по UART; если
не дождался — читает с `0x40_0000` flash заголовок (`VEXB`, адрес загрузки, длина, сумма), копирует программу
(четырёхбитным чтением, ~9 МБ/с) в BRAM (`0x400`) или DDR3 (`0x1000_0000`), сверяет сумму и запускает. Битстрим во flash — с адреса 0,
сжатый (1,09 МБ), читается в режиме SPI ×4 на 33 МГц. Перемычка JP1 на плате должна быть установлена.

```
powershell -File program_flash.ps1 -Bin firmware_c/rtos_ddr.bin -LoadAddr 0x10000000   # стирает прежнее содержимое flash
```

`program_flash.ps1` упаковывает программу (`make_flash_image.ps1`), пишет flash через Vivado
(`program_flash.tcl`: `write_cfgmem` + `program_hw_cfgmem`, проверка записи) и перезагружает FPGA из flash.
На плате: после перезагрузки из flash FreeRTOS из DDR3 стартует сам. Программы в BRAM теперь
начинаются с `0x400`; `reset_and_upload.ps1` и `upload_ddr.ps1` прошивают FPGA в фоне и отправляют
программу по первому `BOOT` (`lib_board.ps1`).

## Linux

Отдельный SoC `linux_top` / `linux_soc` (проект `linux_project`). Linux 6.12 загружается на плате из
flash сам, после включения питания, до приглашения `buildroot login:` за ~20 с. Полный лог —
`docs/linux_boot_log.txt`.

Чем он отличается от SoC для FreeRTOS:

| | FreeRTOS (`vex_soc`) | Linux (`linux_soc`) |
|---|---|---|
| Ядро | VexRiscv standard: RV32IM, только M-режим | VexRiscv SMP из LiteX (`third_party/vexriscv_smp`): RV32IMA, MMU Sv32, режимы M/S/U |
| Кэши | I$/D$ по 4 КБ, строка 32 Б | I$/D$ по 4 КБ, строка 64 Б |
| Шина | iBus + dBus, IO — бит 31 | одна Wishbone (peripheral) на всё, карта адресов как в LiteX |
| Таймер, прерывания | свой CLINT `0x8400_0000` | CLINT `0xF001_0000` и PLIC `0xF0C0_0000` внутри кластера |
| UART | simpleuart `0x8200_0000` | `src/linux/liteuart.v` — регистры LiteUART `0xF000_1000` (их понимают OpenSBI и драйвер `liteuart`), FIFO 16 байт, IRQ → PLIC |
| DDR3 | `0x1000_0000`, мост с PKTS = 2 | `0x4000_0000`, тот же мост с PKTS = 4, тот же арбитр и MIG |
| Прочее | Ethernet, DMA | QSPI `0xF000_3000`, светодиоды `0xF000_2000`; Ethernet и DMA пока не подключены |

Ресурсы: 7963 LUT (38 %), 100 МГц, WNS +0,906 нс.

Запуск:

1. Загрузчик `firmware_c/linux/lboot.c` в BRAM проверяет 64 КБ DDR3 и читает из flash по 4 линиям
   таблицу `LNXB` с `0x18_0000` (сразу после битстрима). 14,5 МБ образов попадают в DDR3 за 2,4 с:

   | Образ | Адрес в DDR3 | Размер |
   |---|---|---|
   | OpenSBI 1.3 (`fw_jump`, платформа `litex/vexriscv`) | `0x40F0_0000` | 258 КБ |
   | device tree `firmware_c/linux/arty35t_linux.dts` | `0x40EF_0000` | 2 КБ |
   | ядро Linux 6.12 (`Image`) | `0x4000_0000` | 8,5 МБ |
   | rootfs (busybox, glibc), `cpio.gz` | `0x4100_0000` | 5,1 МБ |

2. Сверка сумм, прыжок в OpenSBI (`a0 = 0`, `a1` = device tree). OpenSBI запускает ядро в S-режиме.
3. Ядро распаковывает initramfs: ~13 с при gzip (xz распаковывался ~44 с, от него отказался). Консоль — `ttyLXU0`; прерывания UART идут через PLIC, таймер —
   через SBI.

Проверено на плате: вход root, `uname`, `/proc/cpuinfo` (`rv32ima_zicsr_zifencei`, `sv32`),
свободно ~234 МБ из 250 МБ, запись 16 МБ в tmpfs и `md5sum` дают правильный результат.

**Урезанное ядро (собрано, на плате ещё не загружалось).** `firmware_c/linux/linux_trim.config` — фрагмент конфига,
который убирает драйверы железа, которого в этом SoC нет: `Image` уменьшается с 8,9 до 4,4 МБ. Чтобы включить,
укажите файл в `BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES` в `.config` buildroot и выполните `make linux-reconfigure`.

### Консоль

Shell доступен через UART того же USB-кабеля, через который идёт прошивка (FTDI: JTAG и
последовательный порт). Порт — тот COM-порт платы, у которого больший номер (у автора COM4).

```
putty -serial COM4 -sercfg 115200,8,n,1,N
```

Для PuTTY без командной строки: Connection type — Serial, скорость 115200, Connection → Serial →
Flow control: None. После Open нажмите Enter: появится `buildroot login:`. Вход — `root`, без пароля.

- Корневая файловая система — initramfs в RAM: около 120 МБ доступно для записи, после
  перезагрузки всё изменённое пропадает. Постоянного хранилища и сети пока нет.
- Приёмный FIFO LiteUART — 16 байт: печатать руками можно, но длинный вставленный текст теряет
  символы. Скрипт `linux_console.ps1` поэтому шлёт по символу с паузой.
- В rootfs — busybox (около 300 команд: `vi`, `awk`, `sed`, `top`, `crontab` и др.), Python, Perl,
  SSH и компилятора нет. Программы на C собираются в WSL тулчейном buildroot
  (`riscv32-buildroot-linux-gnu-gcc`).
- COM-порт открывается только одной программой: перед запуском скриптов закройте PuTTY.

Сборка Linux — buildroot в WSL с внешним деревом
[linux-on-litex-vexriscv](https://github.com/litex-hub/linux-on-litex-vexriscv) (тулчейн, ядро,
rootfs, OpenSBI):

```
# WSL
git clone https://github.com/buildroot/buildroot && cd buildroot
make BR2_EXTERNAL=../linux-on-litex-vexriscv/buildroot/ litex_vexriscv_defconfig && make   # ~1 ч
#   (последний шаг buildroot — образ SD-карты — падает без их boot.json; он не нужен)
bash firmware_c/linux/make_linux.sh             # device tree + образы в linux_images/

# Windows
powershell -File build_lboot.ps1                # firmware/lboot.hex
vivado -mode batch -source create_linux_project.tcl
vivado -mode batch -source build_linux_bitstream.tcl
python make_linux_image.py -o linux_flash.bin --entry 0x40F00000 --arg1 0x40EF0000 ^
    linux_images/opensbi.bin@0x40F00000 linux_images/rv32.dtb@0x40EF0000 ^
    linux_images/Image@0x40000000 linux_images/rootfs.cpio.gz@0x41000000
powershell -File program_flash.ps1 -FlashBin linux_flash.bin -DataAddr 0x00180000 ^
    -BitFile linux_project\linux_project.runs\impl_1\linux_top.bit -Seconds 60
powershell -File linux_console.ps1 -Lines "root","uname -a"   # команды в консоль по UART
```

Симуляция — `sim/run_linux_sim.ps1`: `linux_soc` с моделями MIG и flash, `lboot` в BRAM.

- Без параметров во flash кладётся `firmware_c/linux/smp_test.c`. Тест проверяет атомарные
  операции, LR/SC, умножение и деление, `ecall` в M-режиме, `mtime` и DDR3. Он прошёл и в
  симуляции, и на плате, такты совпали.
- С `-Image` во flash кладётся настоящий OpenSBI. В симуляции он доходит до передачи управления ядру.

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

- `sim/run_soc_sim.ps1 -Src firmware_c/ddr3_test.c` (или `-NoBuild` после `build_rtos.ps1`, или `-NoBuild -DdrImage <bin>` для программы из DDR3) — весь `vex_soc` с поведенческой моделью MIG
  (`sim/mig_ui_model.v`) и настоящей прошивкой; результаты совпадают с платой

`third_party/vexriscv/VexRiscv.v` — см. `SOURCE.md` (MIT). `src/simpleuart.v` — из
[YosysHQ/picorv32](https://github.com/YosysHQ/picorv32) (ISC).
