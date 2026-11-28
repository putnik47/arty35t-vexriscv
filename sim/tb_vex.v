`timescale 1ns / 1ps
// Тестбенч прототипа: весь vex_top, программа (core_test или bench) лежит в
// BRAM с 0x100, в слове 0 — переход на 0x100 (без загрузчика). Печатает байты
// UART, записи в GPIO и завершает по четвёртой записи в GPIO или по PASS/FAIL.
module tb_vex;
    reg clk = 0; always #5 clk = ~clk;
    wire [3:0] led; wire tx;
    vex_top #(.FIRMWARE_FILE("prog.hex")) dut (
        .CLK100MHZ (clk), .ck_rst (1'b1), .led (led), .uart_rxd_out (tx), .uart_txd_in (1'b1));

    // перехват символов UART прямо на входе simpleuart — без 868 тактов на бит
    reg [8*80-1:0] ln = 0;
    always @(posedge clk) if (dut.uart_dat_we && !dut.uart_dat_wait) begin
        if (dut.d_dat_w[7:0] == 8'h0A) begin $display("UART: %0s", ln); ln = 0; end
        else if (dut.d_dat_w[7:0] != 8'h0D) ln = {ln[8*79-1:0], dut.d_dat_w[7:0]};
    end
    integer ng = 0;
    always @(posedge clk) if (dut.d_req && dut.io_gpio && dut.d_we) begin
        $display("GPIO <= %h", dut.d_dat_w);
        ng = ng + 1;
        if (ng == 4 || dut.d_dat_w == 32'hA) begin #100 $finish; end
    end
    initial begin #200_000_000; $display("FATAL: timeout"); $finish; end
endmodule
