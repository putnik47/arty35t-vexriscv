`timescale 1ns / 1ps

// Верх для платы Arty A7-35T: тактирование и сброс DDR3, MIG и vex_soc
// (VexRiscv + BRAM + DDR3-арбитр/DMA + Ethernet + UART). Вся логика SoC — в
// vex_soc.v, чтобы тот же модуль проверялся в sim/tb_soc.v с моделью MIG.
//
// Имена u_ddr3_mmcm / u_ddr3_bufg_* используются в constraints (generated
// clocks) — не переименовывать.
module vex_top #(
    parameter FIRMWARE_FILE = "firmware.hex"
) (
    input  wire        CLK100MHZ,
    input  wire        ck_rst,        // кнопка RESET, активна в 0
    output wire [3:0]  led,
    output wire        uart_rxd_out,  // TX FPGA -> USB-UART
    input  wire        uart_txd_in,   // RX FPGA <- USB-UART

    output wire        eth_ref_clk,
    output wire        eth_rstn,
    input  wire        eth_rx_clk,
    input  wire        eth_rx_dv,
    input  wire [3:0]  eth_rxd,
    input  wire        eth_tx_clk,
    output wire        eth_tx_en,
    output wire [3:0]  eth_txd,
    output wire        eth_mdc,
    output wire        eth_mdio,

    // конфигурационная Quad-SPI flash (16 МБ); SCK — выделенная ножка CCLK, см. STARTUPE2
    output wire        qspi_cs,
    inout  wire [3:0]  qspi_dq,

    inout  wire [15:0] ddr3_dq,
    inout  wire [1:0]  ddr3_dqs_n,
    inout  wire [1:0]  ddr3_dqs_p,
    output wire [13:0] ddr3_addr,
    output wire [2:0]  ddr3_ba,
    output wire        ddr3_ras_n,
    output wire        ddr3_cas_n,
    output wire        ddr3_we_n,
    output wire        ddr3_reset_n,
    output wire [0:0]  ddr3_ck_p,
    output wire [0:0]  ddr3_ck_n,
    output wire [0:0]  ddr3_cke,
    output wire [0:0]  ddr3_cs_n,
    output wire [1:0]  ddr3_dm,
    output wire [0:0]  ddr3_odt
);
    // сброс CPU: после конфигурации и по кнопке
    reg [7:0] rst_cnt = 8'h0;
    reg       rst_q1 = 1'b1, rst_q2 = 1'b1;
    always @(posedge CLK100MHZ) begin
        rst_q1 <= ck_rst;
        rst_q2 <= rst_q1;
        if (!rst_q2)               rst_cnt <= 8'h0;
        else if (rst_cnt != 8'hFF) rst_cnt <= rst_cnt + 1'b1;
    end
    wire cpu_reset = (rst_cnt != 8'hFF);

    // ---------------------------------------------------------------
    // Такты DDR3: 100 МГц -> 166,667 МГц (sys_clk) и 200 МГц (clk_ref);
    // MIG сконфигурирован «System Clock: No Buffer» (см. ip/mig.prj)
    // ---------------------------------------------------------------
    wire clk_sys_unbuf, clk_ref_unbuf, clk_fb_unbuf, clk_fb;
    wire mmcm_locked;
    wire ddr3_sys_clk_i, ddr3_clk_ref_i;

    MMCME2_BASE #(
        .CLKIN1_PERIOD    (10.0),
        .CLKFBOUT_MULT_F  (10.0),
        .DIVCLK_DIVIDE    (1),
        .CLKOUT0_DIVIDE_F (6.0),
        .CLKOUT1_DIVIDE   (5),
        .STARTUP_WAIT     ("FALSE")
    ) u_ddr3_mmcm (
        .CLKIN1 (CLK100MHZ), .CLKFBIN (clk_fb), .CLKFBOUT (clk_fb_unbuf),
        .CLKOUT0 (clk_sys_unbuf), .CLKOUT1 (clk_ref_unbuf),
        .CLKOUT2 (), .CLKOUT3 (), .CLKOUT4 (), .CLKOUT5 (), .CLKOUT6 (),
        .CLKOUT0B (), .CLKOUT1B (), .CLKOUT2B (), .CLKOUT3B (), .CLKFBOUTB (),
        .LOCKED (mmcm_locked), .PWRDWN (1'b0), .RST (!ck_rst)
    );

    BUFG u_ddr3_bufg_fb  (.I(clk_fb_unbuf),  .O(clk_fb));
    BUFG u_ddr3_bufg_sys (.I(clk_sys_unbuf), .O(ddr3_sys_clk_i));
    BUFG u_ddr3_bufg_ref (.I(clk_ref_unbuf), .O(ddr3_clk_ref_i));

    wire ddr3_sys_rst_n;
    reset_gen #(.HOLD_CYCLES(1_050_000)) u_ddr3_rst (
        .clk (CLK100MHZ), .locked_in (mmcm_locked), .rstn_out (ddr3_sys_rst_n)
    );

    wire         ui_clk, ui_rst, calib;
    wire [27:0]  app_addr;
    wire [2:0]   app_cmd;
    wire         app_en, app_wdf_end, app_wdf_wren;
    wire [127:0] app_wdf_data, app_rd_data;
    wire [15:0]  app_wdf_mask;
    wire         app_rd_data_end, app_rd_data_valid, app_rdy, app_wdf_rdy;

    mig_7series_0 u_ddr3 (
        .ddr3_dq (ddr3_dq), .ddr3_dqs_n (ddr3_dqs_n), .ddr3_dqs_p (ddr3_dqs_p),
        .ddr3_addr (ddr3_addr), .ddr3_ba (ddr3_ba), .ddr3_ras_n (ddr3_ras_n),
        .ddr3_cas_n (ddr3_cas_n), .ddr3_we_n (ddr3_we_n), .ddr3_reset_n (ddr3_reset_n),
        .ddr3_ck_p (ddr3_ck_p), .ddr3_ck_n (ddr3_ck_n), .ddr3_cke (ddr3_cke),
        .ddr3_cs_n (ddr3_cs_n), .ddr3_dm (ddr3_dm), .ddr3_odt (ddr3_odt),
        .sys_clk_i (ddr3_sys_clk_i), .clk_ref_i (ddr3_clk_ref_i),
        .app_addr (app_addr), .app_cmd (app_cmd), .app_en (app_en),
        .app_wdf_data (app_wdf_data), .app_wdf_end (app_wdf_end),
        .app_wdf_mask (app_wdf_mask), .app_wdf_wren (app_wdf_wren),
        .app_rd_data (app_rd_data), .app_rd_data_end (app_rd_data_end),
        .app_rd_data_valid (app_rd_data_valid), .app_rdy (app_rdy), .app_wdf_rdy (app_wdf_rdy),
        .app_sr_req (1'b0), .app_ref_req (1'b0), .app_zq_req (1'b0),
        .app_sr_active (), .app_ref_ack (), .app_zq_ack (),
        .ui_clk (ui_clk), .ui_clk_sync_rst (ui_rst),
        .init_calib_complete (calib), .device_temp (),
        .sys_rst (ddr3_sys_rst_n)
    );

    // ---------------------------------------------------------------
    // SPI flash: команда и адрес — однобитный режим: DQ0 = MOSI, DQ1 = MISO, DQ2 (WP#)
    // и DQ3 (HOLD#) = 1; при четырёхбитном приёме (qspi_oe = 0) все DQ — входы.
    // SCK выходит на ножку CCLK через STARTUPE2 (первые 3 фронта после конфигурации им «съедаются» — см. qspi_ctrl.v).
    // ---------------------------------------------------------------
    wire qspi_sck, qspi_mosi, qspi_oe;
    assign qspi_dq[0] = qspi_oe ? qspi_mosi : 1'bz;
    assign qspi_dq[1] = 1'bz;
    assign qspi_dq[2] = qspi_oe ? 1'b1 : 1'bz;
    assign qspi_dq[3] = qspi_oe ? 1'b1 : 1'bz;

    STARTUPE2 #(.PROG_USR("FALSE"), .SIM_CCLK_FREQ(0.0)) u_startup (
        .CFGCLK (), .CFGMCLK (), .EOS (), .PREQ (),
        .CLK (1'b0), .GSR (1'b0), .GTS (1'b0), .KEYCLEARB (1'b1), .PACK (1'b0),
        .USRCCLKO (qspi_sck), .USRCCLKTS (1'b0),
        .USRDONEO (1'b1), .USRDONETS (1'b1)
    );

    vex_soc #(.FIRMWARE_FILE(FIRMWARE_FILE)) u_soc (
        .clk (CLK100MHZ), .reset (cpu_reset),
        .led (led), .uart_tx (uart_rxd_out), .uart_rx (uart_txd_in),
        .eth_ref_clk (eth_ref_clk), .eth_rstn (eth_rstn),
        .eth_rx_clk (eth_rx_clk), .eth_rx_dv (eth_rx_dv), .eth_rxd (eth_rxd),
        .eth_tx_clk (eth_tx_clk), .eth_tx_en (eth_tx_en), .eth_txd (eth_txd),
        .eth_mdc (eth_mdc), .eth_mdio (eth_mdio),
        .qspi_sck (qspi_sck), .qspi_cs_n (qspi_cs), .qspi_mosi (qspi_mosi),
        .qspi_oe (qspi_oe), .qspi_din (qspi_dq),
        .ui_clk (ui_clk), .ui_rst (ui_rst), .calib_done (calib),
        .app_addr (app_addr), .app_cmd (app_cmd), .app_en (app_en),
        .app_wdf_data (app_wdf_data), .app_wdf_end (app_wdf_end),
        .app_wdf_mask (app_wdf_mask), .app_wdf_wren (app_wdf_wren),
        .app_rd_data (app_rd_data), .app_rd_data_valid (app_rd_data_valid),
        .app_rdy (app_rdy), .app_wdf_rdy (app_wdf_rdy)
    );

endmodule
