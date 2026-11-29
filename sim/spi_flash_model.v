`timescale 1ns / 1ps
// Поведенческая модель SPI NOR flash для тестбенча (SPI mode 0): принимает
// DQ0 по фронту SCK, выдаёт данные по спаду с задержкой tV = 8 нс.
// Команды:
//   0x9F  JEDEC ID 20 BA 18 (Micron 128 Мбит, как на плате) по DQ1
//   0x03  READ + 24-битный адрес -> поток байтов mem[addr++] по DQ1
//   0x6B  Quad Output Fast Read: адрес по DQ0, 8 тактов ожидания, затем
//         полубайты (старший первым) по DQ3..DQ0
// Содержимое: mem[a] = a[7:0] ^ a[15:8] ^ 8'h5A — легко проверить в программе.
// drv_q = 1, пока модель ведёт DQ0/DQ2/DQ3 — тестбенч ловит по нему конфликт с FPGA.
module spi_flash_model #(
    parameter [23:0] IMG_BASE = 24'h400000   // где во flash лежит flash.hex (FLASH_IMAGE)
) (
    input  wire       sck,
    input  wire       cs_n,
    inout  wire [3:0] dq
);
    reg        miso = 1'bz;
    reg  [3:0] qout = 4'h0;
    reg        drv_q = 1'b0;
    assign dq[1]   = drv_q ? qout[1] : miso;
    assign dq[0]   = drv_q ? qout[0] : 1'bz;
    assign dq[3:2] = drv_q ? qout[3:2] : 2'bzz;

    reg [7:0]  cmd;
    reg [31:0] nbit;
    reg [23:0] addr;
    reg [7:0]  sh_out;
    reg [7:0]  sh_in;
    reg [23:0] id = 24'h20BA18;

`ifdef FLASH_IMAGE
    // образ программы (flash.hex, байт на строку) с адреса IMG_BASE, как на плате
    reg [7:0] img [0:4194303];
    integer fi;
    initial begin for (fi = 0; fi < 4194304; fi = fi + 1) img[fi] = 8'hFF; $readmemh("flash.hex", img); end
    function [7:0] mem(input [23:0] a);
        mem = (a >= IMG_BASE && a - IMG_BASE < 24'h400000) ? img[a - IMG_BASE] : (a[7:0] ^ a[15:8] ^ 8'h5A);
    endfunction
`else
    function [7:0] mem(input [23:0] a); mem = a[7:0] ^ a[15:8] ^ 8'h5A; endfunction
`endif

    always @(negedge cs_n) begin nbit = 0; cmd = 0; miso <= #8 1'b0; end
    always @(posedge cs_n) begin miso <= #8 1'bz; drv_q <= #8 1'b0; end

    always @(posedge sck) if (!cs_n) begin
        sh_in = {sh_in[6:0], dq[0]};
        nbit  = nbit + 1;
        if (nbit == 8) cmd = sh_in;
        if ((cmd == 8'h03 || cmd == 8'h6B) && nbit >= 9 && nbit <= 32) addr = {addr[22:0], dq[0]};
    end

    // следующий бит (полубайт) на выход — по спаду
    always @(negedge sck) if (!cs_n) begin
        if (cmd == 8'h9F && nbit >= 8) begin
            if ((nbit % 8) == 0) sh_out = id[23 - ((nbit / 8 - 1) % 3) * 8 -: 8];
            miso <= #8 sh_out[7 - (nbit % 8)];
        end else if (cmd == 8'h03 && nbit >= 32) begin
            if ((nbit % 8) == 0) begin sh_out = mem(addr); addr = addr + 1; end
            miso <= #8 sh_out[7 - (nbit % 8)];
        end else if (cmd == 8'h6B && nbit >= 40) begin
            if ((nbit % 2) == 0) begin sh_out = mem(addr); addr = addr + 1; end
            qout  <= #8 ((nbit % 2) == 0) ? sh_out[7:4] : sh_out[3:0];
            drv_q <= #8 1'b1;
        end
    end
endmodule
