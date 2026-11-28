# VexRiscv (вариант «standard» из LiteX)

`VexRiscv.v` — без изменений из
[litex-hub/pythondata-cpu-vexriscv](https://github.com/litex-hub/pythondata-cpu-vexriscv),
`pythondata_cpu_vexriscv/verilog/VexRiscv.v` (сгенерирован SpinalHDL v1.9.4, VexRiscv git
`63430af99f84cc1d11d58b556debe1cc3f238c67`, см. шапку файла).

Ядро: [SpinalHDL/VexRiscv](https://github.com/SpinalHDL/VexRiscv), лицензия MIT — `LICENSE`.

Конфигурация: RV32IM, 5-стадийный конвейер, I-кэш и D-кэш по 4 КБ (строка 32 байта, D-кэш
write-through), шины Wishbone (iBus/dBus), некэшируемая область — адреса с битом 31 = 1.
CSR `cycle`/`mcycle` в этом варианте читаются как 0.
