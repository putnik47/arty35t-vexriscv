## Arty A7-35T — тактовый генератор 100 МГц
set_property -dict { PACKAGE_PIN E3    IOSTANDARD LVCMOS33 } [get_ports { CLK100MHZ }];
create_clock -add -name sys_clk_pin -period 10.00 -waveform {0 5} [get_ports { CLK100MHZ }];

## Кнопка сброса платы — используется только для сброса MMCM тактирования DDR3
set_property -dict { PACKAGE_PIN C2    IOSTANDARD LVCMOS33 } [get_ports { ck_rst }];

## Светодиоды LD4-LD7
set_property -dict { PACKAGE_PIN H5    IOSTANDARD LVCMOS33 } [get_ports { led[0] }];
set_property -dict { PACKAGE_PIN J5    IOSTANDARD LVCMOS33 } [get_ports { led[1] }];
set_property -dict { PACKAGE_PIN T9    IOSTANDARD LVCMOS33 } [get_ports { led[2] }];
set_property -dict { PACKAGE_PIN T10   IOSTANDARD LVCMOS33 } [get_ports { led[3] }];

## USB-UART (тот же микро-USB, что и JTAG) — источник: Digilent Arty-A7-35-Master.xdc
set_property -dict { PACKAGE_PIN D10   IOSTANDARD LVCMOS33 } [get_ports { uart_rxd_out }];
set_property -dict { PACKAGE_PIN A9    IOSTANDARD LVCMOS33 } [get_ports { uart_txd_in }];

## Тактирование DDR3 (MIG): sys_clk_i/clk_ref_i — внутренние клоки от
## своего MMCM (u_ddr3_mmcm в linux_top.v), "System Clock: No Buffer" —
## MIG ждёт уже забуференный клок, не сырой вход с ножки.
create_generated_clock -name clk_ddr_fb  -source [get_pins u_ddr3_mmcm/CLKIN1] -multiply_by 1 -divide_by 1 [get_pins u_ddr3_bufg_fb/O]
create_generated_clock -name clk_ddr_sys -source [get_pins u_ddr3_mmcm/CLKIN1] -multiply_by 10 -divide_by 6 [get_pins u_ddr3_bufg_sys/O]
create_generated_clock -name clk_ddr_ref -source [get_pins u_ddr3_mmcm/CLKIN1] -multiply_by 10 -divide_by 5 [get_pins u_ddr3_bufg_ref/O]

## CDC: ddr3_wb_bridge и ddr3_dma синхронизируют вручную (toggle, 2FF) между CLK100MHZ
## и ui_clk (тот, в свою очередь, порождён от sys_clk_i внутри самого MIG) —
## вся иерархия клоков от sys_clk_i асинхронна системному домену.
set_clock_groups -asynchronous \
    -group [get_clocks -include_generated_clocks sys_clk_pin] \
    -group [get_clocks -include_generated_clocks clk_ddr_sys];

## Quad-SPI flash (конфигурационная, 16 МБ). SCK — выделенная ножка CCLK через STARTUPE2.
set_property -dict { PACKAGE_PIN L13   IOSTANDARD LVCMOS33 } [get_ports { qspi_cs }];
set_property -dict { PACKAGE_PIN K17   IOSTANDARD LVCMOS33 } [get_ports { qspi_dq[0] }];
set_property -dict { PACKAGE_PIN K18   IOSTANDARD LVCMOS33 } [get_ports { qspi_dq[1] }];
set_property -dict { PACKAGE_PIN L14   IOSTANDARD LVCMOS33 } [get_ports { qspi_dq[2] }];
set_property -dict { PACKAGE_PIN M14   IOSTANDARD LVCMOS33 } [get_ports { qspi_dq[3] }];

## Загрузка конфигурации из SPI flash при включении (JP1 установлена): 4 линии
## данных, 33 МГц, сжатие — доли секунды вместо ~6 с по умолчанию (1 бит, ~3 МГц).
set_property CONFIG_MODE SPIx4 [current_design]
set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
set_property BITSTREAM.CONFIG.CONFIGRATE 33 [current_design]
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
