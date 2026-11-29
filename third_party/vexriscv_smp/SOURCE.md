# VexRiscv SMP (кластер LiteX, вариант для Linux)

`VexRiscvLitexSmpCluster_Cc1_Iw32Is4096Iy1_Dw32Ds4096Dy1_ITs4DTs4_Ood_Wm.v` и
`Ram_1w_1rs_Generic.v` — без изменений из
[litex-hub/pythondata-cpu-vexriscv_smp](https://github.com/litex-hub/pythondata-cpu-vexriscv_smp),
`pythondata_cpu_vexriscv_smp/verilog/` (коммит `0b753ec77b18da33a056ff77c5b100309cfe6b59`).
Сгенерированы SpinalHDL из [SpinalHDL/VexRiscv](https://github.com/SpinalHDL/VexRiscv), лицензия MIT — `LICENSE`.

Конфигурация (по имени): 1 ядро (`Cc1`), I$ и D$ по 4 КБ, 1 путь (`Is4096Iy1`, `Ds4096Dy1`),
TLB по 4 записи (`ITs4DTs4`), вся память — через Wishbone peripheral (`Wm`).
RV32IMA, MMU Sv32, режимы M/S/U, строка кэша 64 байта, CLINT и PLIC внутри кластера.
Сброс — на адрес 0x0; некэшируемая область — адреса с битом 31 = 1.
