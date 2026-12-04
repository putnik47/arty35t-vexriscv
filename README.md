# arty35t-vexriscv

**English** | [Русский](README.ru.md)

A **VexRiscv**-based SoC for the Digilent **Arty A7-35T** at 100 MHz: 32 KB BRAM, 256 MB DDR3 via MIG
(cached by the core's I-cache and D-cache), a DMA traffic generator, MII Ethernet, UART. The DDR3
arbiter, DMA and Ethernet are taken unchanged from [arty35t-picorv32](https://github.com/putnik47/arty35t-picorv32);
the new part is the `ddr3_wb_bridge` between the core's Wishbone and the arbiter.

A second SoC runs **Linux**: a VexRiscv SMP core with an MMU; Linux 6.12 boots by itself from flash to a shell (see [Linux](#linux)).

## Block diagram

```
 CLK100MHZ (100 MHz)                                      │ ui_clk (83.33 MHz)
                                                          │
 VexRiscv ─ iBus ─┬─ BRAM 32 KB (port A)                  │
  RV32IM          └──────────┐                            │
  I$ 4 KB, D$ 4 KB           ├─ ddr3_wb_bridge ───────────┼─► port 0 ┐
           ─ dBus ─┬─────────┘  (32 B line = 2 packets)   │          ├► ddr3_arbiter ─► MIG ─► DDR3L
                   ├─ BRAM (port B)                       │          │
                   └─ IO: GPIO, UART, cycles, Ethernet,   │          │
                          ddr3_dma (registers) ───────────┼─► port 1 ┘
```

## Memory map

| Address | What |
|---|---|
| `0x0000_0000` | BRAM 32 KB: `0x0000` boot loader, `0x0100–0x77FF` program, `0x7800–0x7FFF` stack |
| `0x1000_0000` | DDR3 256 MB, **cached** |
| `0x8200_0000` | GPIO → LEDs |
| `0x8200_0004/08` | UART: divider / data (115200) |
| `0x8200_000C` | cycle counter (the `cycle` CSR reads as 0 in this core variant) |
| `0x8210_0000` | Ethernet: TX/RX buffers and control |
| `0x8300_0000` | DDR3 DMA: `CTRL ADDR LEN SEED MAXOUT ERRORS CYCLES FIRST` |
| `0x8400_0000` | CLINT (SiFive layout): `+0x0000` msip, `+0x4000` mtimecmp, `+0xBFF8` mtime (100 MHz) |
| `0x8500_0000` | SPI flash (`qspi_ctrl`): `+0` CTRL (CS), `+4` TX byte, `+8` RX (send 0x00 and receive), `+C` QUAD (dummy clocks / 4 bytes over 4 lines) |

Bit 31 = 1 is the core's uncached region; peripherals see the address without it, so the modules
from arty35t-picorv32 work at their original addresses.

**Coherency.** The D-cache is write-through: CPU writes to DDR3 are visible to DMA immediately (DMA does
not start until the bridge's posted write has reached the arbiter). After DMA has written to DDR3, the
program flushes the D-cache: `dcache_flush()` in `soc.h` (`.word 0x500F`, as in LiteX). Verified on the
board: without the flush the CPU sees the stale value, after the flush the new one.

## Comparison with PicoRV32 on the board (cycles per element, same `bench.c`, BRAM)

| | PicoRV32 (FAST_MUL/DIV/BARREL, zero-wait BRAM) | VexRiscv | speedup |
|---|---|---|---|
| memory read | 21 | 10 | 2.1× |
| read with compare | 42 | 15 | 2.8× |
| copy | 21 | 10 | 2.1× |
| bitwise CRC32, per byte | 204 | 91 | 2.2× |
| LCG (multiply), per step | 32 | 18 | 1.8× |
| whole `core_test` | 4,126,566 | 1,818,048 | 2.3× |

## DDR3 on the board (`firmware_c/ddr3_test.c`, 1 MB)

| | |
|---|---|
| DMA write / read (32 in flight) | 73,474 / 68,276 ui_clk cycles ≈ 1190 / 1280 MB/s |
| CPU: sequential DDR3 read through the cache | 13 cycles per word (a miss fetches a 32 B line) |
| CPU: D-cache hits | 6 cycles per word |
| CPU and DMA at the same time | CPU — 3169 write+read pairs (PicoRV32: 1477), DMA 16 % slower |

Whole-SoC resources: 7461 LUT (36 %), 13 BRAM tiles, 4 DSP; timing met at 100 MHz with +1.42 ns slack.

## FreeRTOS

FreeRTOS-Kernel V11.1.0 (`third_party/freertos`, GCC/RISC-V port with CLINT; the only change is
`mhartid` = 0, see `SOURCE.md`). 1 ms tick from the CLINT. Demo `firmware_c/rtos/rtos_demo.c`: three LEDs
(two tasks and a software timer), a producer → consumer queue, UDP echo in its own task,
statistics on the UART under a mutex. Build: `powershell -File build_rtos.ps1`, then `reset_and_upload.ps1
-BinPath firmware_c/app.bin`. On the board:

```
FreeRTOS V11.1.0 on VexRiscv, tick 1 ms
t=1000 ms cyc/tick=99995 q=100 qerr=0 eth=0/0 heap=3088 min=3088 stk(led0,prod,cons,eth,stats)=113,113,105,109,265
t=2000 ms cyc/tick=100000 q=200 qerr=0 eth=0/0 heap=3088 min=3088 stk(led0,prod,cons,eth,stats)=113,113,105,109,257
```

15 KB of code + 10 KB of heap, all in BRAM.

## Programs in DDR3

The standard boot loader (in the bitstream) loads a second-stage loader, `firmware_c/ddrload.c`, into BRAM; it
receives an image of any size over UART (length, data, checksum), writes it to DDR3 at `0x1000_0000`,
verifies it, flushes the I-cache and jumps there. Code, data, `.bss` and heap live in DDR3 (cached), the stack in BRAM.

```
powershell -File build_firmware.ps1 -Src firmware_c/ddrload.c ; copy firmware_cpp.bin firmware_cddrload.bin
powershell -File build_firmware.ps1 -Src firmware_c/big_test.c -Ld firmware_c/link_ddr.ld
powershell -File upload_ddr.ps1 -Image firmware_c/app.bin -Seconds 12
```

On the board: `core_test` from DDR3 — 1,821,854 cycles vs 1,818,048 from BRAM (+0.2 %, cold I-cache
misses); `bench` — the same cycles per element; `big_test.c` — a 66 KB image (64 KB of constants, twice the
whole BRAM) — PASS; all of FreeRTOS from DDR3 with a 256 KB heap (`build_rtos.ps1 -Ld firmware_c/link_ddr.ld
-Defines -DHEAP_KB=256`) — 254,992 bytes free, tick and queue the same as in BRAM. Upload runs at UART
speed: 66 KB in about 6 s.

## SPI flash

The board's configuration flash (Micron, JEDEC ID `20 BA 18`, 16 MB) is accessible to programs through
`qspi_ctrl.v`: SPI mode 0, 25 MHz, SCK on the dedicated CCLK pin via `STARTUPE2`. Command and address
go over one line; data can also be received over four — command `0x6B` (Quad Output Fast Read):
a write to register `+0xC` produces 8 dummy clocks and releases all DQ lines (before the SCK falling edge after which
the flash starts driving data); a read receives 4 bytes in 8 SCK clocks. Deasserting CS returns the
lines to the FPGA 3 clocks later (by then the flash has released them itself). The functions are in `soc.h`
(`flash_init`, `flash_read` — single-bit `0x03`, `flash_read_q` — quad `0x6B`).

`firmware_c/flash_info.c` (read-only): ID, first bytes, search for the bitstream sync word,
comparison of quad and single-bit reads, and speed. On the board:

| Reading 64 KB | CPU cycles | Speed |
|---|---|---|
| `0x03`, 1 line, byte by byte | 2,818,216 | 2.27 MB/s |
| `0x6B`, 4 lines, with a byte checksum | 940,040 | 6.8 MB/s |
| `0x6B`, 4 lines, read to memory only | 691,009 | **9.3 MB/s** (74 % of the 12.5 MB/s limit) |

The quad read matched the single-bit read (`QCMP 0`). Simulation (`sim/spi_flash_model.v` now
supports `0x6B` and catches the model and the FPGA driving DQ at the same time) gave the same cycle counts.

## Standalone boot from flash

The boot loader `boot.c` (up to 1 KB, `0x0000–0x03FF`, currently 833 bytes) prints `BOOT` for ~3 s after reset and waits for a program over UART; if
none arrives, it reads a header from flash at `0x40_0000` (`VEXB`, load address, length, checksum), copies the program
(using quad reads, ~9 MB/s) to BRAM (`0x400`) or DDR3 (`0x1000_0000`), verifies the checksum and starts it. The bitstream in flash is at address 0,
compressed (1.09 MB), loaded in SPI ×4 mode at 33 MHz. Jumper JP1 on the board must be installed.

```
powershell -File program_flash.ps1 -Bin firmware_c/rtos_ddr.bin -LoadAddr 0x10000000   # erases the previous flash contents
```

`program_flash.ps1` packs the program (`make_flash_image.ps1`), writes the flash through Vivado
(`program_flash.tcl`: `write_cfgmem` + `program_hw_cfgmem`, with write verification) and reboots the FPGA from flash.
On the board: after rebooting from flash, FreeRTOS from DDR3 starts by itself. Programs in BRAM now
start at `0x400`; `reset_and_upload.ps1` and `upload_ddr.ps1` program the FPGA in the background and send the
program on the first `BOOT` (`lib_board.ps1`).

## Linux

A separate SoC, `linux_top` / `linux_soc` (project `linux_project`). Linux 6.12 boots on the board from
flash by itself after power-on, reaching the `buildroot login:` prompt in ~20 s. The full log is in
`docs/linux_boot_log.txt`.

How it differs from the FreeRTOS SoC:

| | FreeRTOS (`vex_soc`) | Linux (`linux_soc`) |
|---|---|---|
| Core | VexRiscv standard: RV32IM, M-mode only | VexRiscv SMP from LiteX (`third_party/vexriscv_smp`): RV32IMA, Sv32 MMU, M/S/U modes |
| Caches | 4 KB I$/D$, 32 B lines | 4 KB I$/D$, 64 B lines |
| Bus | iBus + dBus, IO at bit 31 | a single (peripheral) Wishbone for everything, LiteX memory map |
| Timer, interrupts | own CLINT at `0x8400_0000` | CLINT `0xF001_0000` and PLIC `0xF0C0_0000` inside the cluster |
| UART | simpleuart `0x8200_0000` | `src/linux/liteuart.v` — LiteUART registers at `0xF000_1000` (understood by OpenSBI and the `liteuart` driver), 16-byte FIFOs, IRQ → PLIC |
| DDR3 | `0x1000_0000`, bridge with PKTS = 2 | `0x4000_0000`, the same bridge with PKTS = 4, the same arbiter and MIG |
| Other | Ethernet, DMA | QSPI `0xF000_3000`, LEDs `0xF000_2000`; Ethernet and DMA not connected yet |

Resources: 7963 LUT (38 %), 100 MHz, WNS +0.906 ns.

Boot sequence:

1. The boot loader `firmware_c/linux/lboot.c` in BRAM tests 64 KB of DDR3 and reads the `LNXB` table
   from flash at `0x18_0000` (right after the bitstream) over 4 lines. 14.5 MB of images reach DDR3 in 2.4 s:

   | Image | DDR3 address | Size |
   |---|---|---|
   | OpenSBI 1.3 (`fw_jump`, platform `litex/vexriscv`) | `0x40F0_0000` | 258 KB |
   | device tree `firmware_c/linux/arty35t_linux.dts` | `0x40EF_0000` | 2 KB |
   | Linux 6.12 kernel (`Image`) | `0x4000_0000` | 8.5 MB |
   | rootfs (busybox, glibc), `cpio.gz` | `0x4100_0000` | 5.1 MB |

2. Checksums are verified, then a jump to OpenSBI (`a0 = 0`, `a1` = device tree). OpenSBI starts the kernel in S-mode.
3. The kernel unpacks the initramfs: ~13 s with gzip (xz took ~44 s and was dropped). The console is `ttyLXU0`; UART interrupts go through the PLIC, the timer
   through SBI.

Verified on the board: root login, `uname`, `/proc/cpuinfo` (`rv32ima_zicsr_zifencei`, `sv32`),
~234 MB free out of 250 MB, writing 16 MB to tmpfs and `md5sum` give the correct result.

**Smaller kernel (built, not yet booted on the board).** `firmware_c/linux/linux_trim.config` is a config fragment
that removes drivers this SoC has no hardware for: `Image` shrinks from 8.9 MB to 4.4 MB. To use it, point
`BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES` in buildroot's `.config` at the file and run `make linux-reconfigure`.

### Console

The shell is available over the UART on the same USB cable used for programming (FTDI: JTAG and
serial port). The port is the board's COM port with the higher number (COM4 on the author's machine).

```
putty -serial COM4 -sercfg 115200,8,n,1,N
```

For PuTTY without the command line: Connection type — Serial, speed 115200, Connection → Serial →
Flow control: None. After Open, press Enter: `buildroot login:` appears. Log in as `root`, no password.

- The root filesystem is an initramfs in RAM: about 120 MB is writable; everything changed is lost
  on reboot. There is no persistent storage or network yet.
- The LiteUART receive FIFO is 16 bytes: typing by hand is fine, but long pasted text loses
  characters. That is why `linux_console.ps1` sends one character at a time with a pause.
- The rootfs has busybox (about 300 commands: `vi`, `awk`, `sed`, `top`, `crontab`, etc.); there is no Python, Perl,
  SSH or compiler. C programs are built in WSL with the buildroot toolchain
  (`riscv32-buildroot-linux-gnu-gcc`).
- A COM port can be opened by only one program at a time: close PuTTY before running the scripts.

Linux is built with buildroot in WSL using the external tree
[linux-on-litex-vexriscv](https://github.com/litex-hub/linux-on-litex-vexriscv) (toolchain, kernel,
rootfs, OpenSBI):

```
# WSL
git clone https://github.com/buildroot/buildroot && cd buildroot
make BR2_EXTERNAL=../linux-on-litex-vexriscv/buildroot/ litex_vexriscv_defconfig && make   # ~1 h
#   (buildroot's last step — the SD card image — fails without their boot.json; it is not needed)
bash firmware_c/linux/make_linux.sh             # device tree + images in linux_images/

# Windows
powershell -File build_lboot.ps1                # firmware/lboot.hex
vivado -mode batch -source create_linux_project.tcl
vivado -mode batch -source build_linux_bitstream.tcl
python make_linux_image.py -o linux_flash.bin --entry 0x40F00000 --arg1 0x40EF0000 ^
    linux_images/opensbi.bin@0x40F00000 linux_images/rv32.dtb@0x40EF0000 ^
    linux_images/Image@0x40000000 linux_images/rootfs.cpio.gz@0x41000000
powershell -File program_flash.ps1 -FlashBin linux_flash.bin -DataAddr 0x00180000 ^
    -BitFile linux_project\linux_project.runs\impl_1\linux_top.bit -Seconds 60
powershell -File linux_console.ps1 -Lines "root","uname -a"   # commands to the console over UART
```

Simulation — `sim/run_linux_sim.ps1`: `linux_soc` with MIG and flash models, `lboot` in BRAM.

- Without parameters, `firmware_c/linux/smp_test.c` is placed in flash. The test checks atomic
  operations, LR/SC, multiply and divide, `ecall` in M-mode, `mtime` and DDR3. It passed both in
  simulation and on the board, with matching cycle counts.
- With `-Image`, the real OpenSBI is placed in flash. In simulation it gets as far as handing control to the kernel.

## Build and run

```
vivado -mode batch -source create_project.tcl    # project + MIG generation (ip/mig.prj)
powershell -File build_boot.ps1                  # boot loader -> firmware/firmware.hex
vivado -mode batch -source build_bitstream.tcl
powershell -File build_firmware.ps1 -Src firmware_c/ddr3_test.c
powershell -File reset_and_upload.ps1            # program the FPGA and upload the program over UART
```

Programs: `ddr3_test.c`, `core_test.c` (core self-test), `bench.c` (the same code as on
PicoRV32), `eth_echo.c` (UDP echo at 192.168.1.10:50000, not yet tested on the board).

## Simulation

- `sim/run_soc_sim.ps1 -Src firmware_c/ddr3_test.c` (or `-NoBuild` after `build_rtos.ps1`, or `-NoBuild -DdrImage <bin>` for a program in DDR3) — the whole `vex_soc` with a behavioural MIG model
  (`sim/mig_ui_model.v`) and real firmware; results match the board

`third_party/vexriscv/VexRiscv.v` — see `SOURCE.md` (MIT). `src/simpleuart.v` is from
[YosysHQ/picorv32](https://github.com/YosysHQ/picorv32) (ISC).
