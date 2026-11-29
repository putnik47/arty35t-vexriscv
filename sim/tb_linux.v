`timescale 1ps / 1ps
// Тестбенч linux_soc: кластер VexRiscv SMP + BRAM с lboot + мост DDR3 (строка
// 64 байта) + арбитр + поведенческая модель MIG + LiteUART + модель SPI flash
// с образом make_linux_image.py (flash.hex с 0x18_0000).
// Запуск: sim/run_linux_sim.ps1 [-Prog firmware_c/linux/smp_test.c | -Image <linux_flash.bin>]
module tb_linux;
    reg clk = 0; always #5000 clk = ~clk;                 // 100 МГц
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

    wire f_sck, f_cs_n, f_mosi, f_oe;
    wire [3:0] f_dq;
    assign f_dq[0] = f_oe ? f_mosi : 1'bz;
    assign f_dq[2] = f_oe ? 1'b1 : 1'bz;
    assign f_dq[3] = f_oe ? 1'b1 : 1'bz;
    spi_flash_model #(.IMG_BASE(24'h180000)) u_flash (.sck (f_sck), .cs_n (f_cs_n), .dq (f_dq));
    always @(posedge clk) if (u_flash.drv_q && f_oe) $display("ERROR: QSPI DQ contention at %0t", $time);

    wire [3:0] led; wire tx;
    linux_soc #(.FIRMWARE_FILE("lboot.hex"), .UART_DIV(20)) u_soc (
        .clk (clk), .reset (reset), .led (led), .uart_tx (tx), .uart_rx (1'b1),
        .qspi_sck (f_sck), .qspi_cs_n (f_cs_n), .qspi_mosi (f_mosi), .qspi_oe (f_oe), .qspi_din (f_dq),
        .ui_clk (ui_clk), .ui_rst (ui_rst), .calib_done (calib),
        .app_addr (app_addr), .app_cmd (app_cmd), .app_en (app_en),
        .app_wdf_data (app_wdf_data), .app_wdf_end (app_wdf_end), .app_wdf_mask (app_wdf_mask),
        .app_wdf_wren (app_wdf_wren), .app_rd_data (app_rd_data),
        .app_rd_data_valid (app_rd_data_valid), .app_rdy (app_rdy), .app_wdf_rdy (app_wdf_rdy));

    // символы UART — прямо с записи в RXTX (без 868 тактов на бит)
    reg [8*120-1:0] ln = 0;
    always @(posedge clk) if (u_soc.u_uart.wr_tx) begin
        if (u_soc.p_dat_w[7:0] == 8'h0A) begin $display("UART: %0s", ln); ln = 0; end
        else if (u_soc.p_dat_w[7:0] != 8'h0D) ln = {ln[8*119-1:0], u_soc.p_dat_w[7:0]};
    end
    // светодиоды: 0xA — PASS, 0x5 — ошибка (lboot/smp_test)
    reg [3:0] led_q = 0;
    always @(posedge clk) begin
        led_q <= led;
        if (led != led_q) $display("LED <= %h at %0t ns", led, $time / 1000);
        if (led == 4'hA || led == 4'h5) begin
            $display("END: LED %h, MIG model errors = %0d", led, u_mig.errors);
            #1000 $finish;
        end
    end
    // обращение по адресу без устройства — подозрительно, покажем первые
    integer nnone = 0;
    always @(posedge clk) if (u_soc.req && u_soc.s_none && !u_soc.misc_ack && nnone < 10) begin
        $display("NOTE: access to unmapped %h (we=%b) at %0t ns", {u_soc.p_adr, 2'b00}, u_soc.p_we, $time / 1000);
        nnone = nnone + 1;
    end
    // предел времени — из tmax.vh (пишет run_linux_sim.ps1: `define TMAX_US ...)
`include "tmax.vh"
    initial begin
        #(64'd1_000_000 * `TMAX_US);
        $display("END: timeout %0d us", `TMAX_US); $finish;
    end
endmodule
