`timescale 1ps / 1ps
// Тестбенч всего vex_soc: VexRiscv + BRAM + мост DDR3 + арбитр + DMA +
// Ethernet + UART, MIG заменён поведенческой моделью (sim/mig_ui_model.v:
// случайный backpressure, задержки чтений, BL8-семантика адресов).
// Программа — в BRAM с 0x400 (в слове 0 — переход), загрузчик не нужен.
// Запуск: sim/run_soc_sim.ps1 -Src firmware_c/ddr3_test.c
module tb_soc;
    reg clk = 0; always #5000 clk = ~clk;                 // 100 МГц
    reg erx = 0; always #20000 erx = ~erx;                // PHY 25 МГц
    reg etx = 0; always #20000 etx = ~etx;
    reg reset = 1; initial #200_000 reset = 0;

    wire         ui_clk, ui_rst, calib;
    wire [27:0]  app_addr;  wire [2:0] app_cmd;
    wire         app_en, app_wdf_end, app_wdf_wren, app_rd_data_valid, app_rdy, app_wdf_rdy;
    wire [127:0] app_wdf_data, app_rd_data;
    wire [15:0]  app_wdf_mask;

    mig_ui_model #(.SEED(1)) u_mig (
        .ui_clk (ui_clk), .ui_clk_sync_rst (ui_rst), .init_calib_complete (calib),
        .app_addr (app_addr), .app_cmd (app_cmd), .app_en (app_en),
        .app_wdf_data (app_wdf_data), .app_wdf_end (app_wdf_end), .app_wdf_mask (app_wdf_mask),
        .app_wdf_wren (app_wdf_wren), .app_rd_data (app_rd_data),
        .app_rd_data_valid (app_rd_data_valid), .app_rdy (app_rdy), .app_wdf_rdy (app_wdf_rdy));

    wire [3:0] led; wire tx;

    // SPI flash: модель вместо микросхемы (на плате SCK идёт через STARTUPE2)
    wire f_sck, f_cs_n, f_mosi, f_oe;
    wire [3:0] f_dq;
    assign f_dq[0] = f_oe ? f_mosi : 1'bz;
    assign f_dq[2] = f_oe ? 1'b1 : 1'bz;
    assign f_dq[3] = f_oe ? 1'b1 : 1'bz;
    spi_flash_model u_flash (.sck (f_sck), .cs_n (f_cs_n), .dq (f_dq));
    // модель и FPGA не должны вести DQ одновременно
    always @(posedge clk) if (u_flash.drv_q && f_oe) $display("ERROR: QSPI DQ contention at %0t", $time);
    vex_soc #(.FIRMWARE_FILE("prog.hex")) u_soc (
        .clk (clk), .reset (reset), .led (led), .uart_tx (tx), .uart_rx (1'b1),
        .eth_ref_clk (), .eth_rstn (), .eth_rx_clk (erx), .eth_rx_dv (1'b0), .eth_rxd (4'h0),
        .eth_tx_clk (etx), .eth_tx_en (), .eth_txd (), .eth_mdc (), .eth_mdio (),
        .qspi_sck (f_sck), .qspi_cs_n (f_cs_n), .qspi_mosi (f_mosi), .qspi_oe (f_oe), .qspi_din (f_dq),
        .ui_clk (ui_clk), .ui_rst (ui_rst), .calib_done (calib),
        .app_addr (app_addr), .app_cmd (app_cmd), .app_en (app_en),
        .app_wdf_data (app_wdf_data), .app_wdf_end (app_wdf_end), .app_wdf_mask (app_wdf_mask),
        .app_wdf_wren (app_wdf_wren), .app_rd_data (app_rd_data),
        .app_rd_data_valid (app_rd_data_valid), .app_rdy (app_rdy), .app_wdf_rdy (app_wdf_rdy));

    // символы UART — прямо со входа simpleuart (без 868 тактов на бит)
    reg [8*100-1:0] ln = 0;
    always @(posedge clk) if (u_soc.uart_dat_we && !u_soc.uart_dat_wait) begin
        if (u_soc.d_dat_w[7:0] == 8'h0A) begin $display("UART: %0s", ln); ln = 0; end
        else if (u_soc.d_dat_w[7:0] != 8'h0D) ln = {ln[8*99-1:0], u_soc.d_dat_w[7:0]};
    end
    // конец: запись в GPIO финального значения (0xA PASS / 0x5 FAIL / 0xD0D0D0D0 у core_test)
    always @(posedge clk) if (u_soc.loc_req && u_soc.loc_reg == 2'd0 && u_soc.d_we &&
                              (u_soc.d_dat_w == 32'hA || u_soc.d_dat_w == 32'h5 || u_soc.d_dat_w == 32'hD0D0D0D0)) begin
        $display("GPIO <= %h, MIG model errors = %0d", u_soc.d_dat_w, u_mig.errors);
        #1000 $finish;
    end
    initial begin #(64'd2_000_000_000_000); $display("FATAL: timeout"); $finish; end

`ifdef DDR_IMAGE
    // программа в DDR3: кладём ddr.hex (32-битные слова с 0x1000_0000) прямо
    // в память модели MIG, по 4 слова на 128-битный пакет; в BRAM (prog.hex)
    // в этом режиме — только переход на 0x1000_0000
    reg [31:0] ddr_img [0:65535];
    integer di;
    initial begin
        for (di = 0; di < 65536; di = di + 1) ddr_img[di] = 32'h0;
        $readmemh("ddr.hex", ddr_img);
        for (di = 0; di < 65536; di = di + 4)
            u_mig.mem[di / 4] = {ddr_img[di+3], ddr_img[di+2], ddr_img[di+1], ddr_img[di]};
    end
`endif
endmodule
