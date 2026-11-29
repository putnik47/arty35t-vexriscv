`timescale 1ns / 1ps
// Поведенческая модель SPI NOR flash для тестбенча (однобитный режим 0):
// принимает MOSI по фронту SCK, выдаёт MISO по спаду с задержкой tV = 8 нс
// (как у S25FL128S). Команды: 0x9F (JEDEC ID 01 20 18 — Spansion S25FL128S),
// 0x03 READ + 24-битный адрес -> поток байтов mem[addr++]. Содержимое:
// mem[a] = a[7:0] ^ a[15:8] ^ 8'h5A — легко проверить в программе.
module spi_flash_model (
    input  wire sck,
    input  wire cs_n,
    input  wire mosi,
    output reg  miso = 1'bz
);
    reg [7:0]  cmd;
    reg [31:0] nbit;
    reg [23:0] addr;
    reg [7:0]  sh_out;
    reg [7:0]  sh_in;
    reg [23:0] id = 24'h012018;

`ifdef FLASH_IMAGE
    // образ программы (flash.hex, байт на строку) с адреса 0x40_0000, как на плате
    reg [7:0] img [0:1048575];
    integer fi;
    initial begin for (fi = 0; fi < 1048576; fi = fi + 1) img[fi] = 8'hFF; $readmemh("flash.hex", img); end
    function [7:0] mem(input [23:0] a);
        mem = (a[23:20] == 4'h4) ? img[a[19:0]] : (a[7:0] ^ a[15:8] ^ 8'h5A);
    endfunction
`else
    function [7:0] mem(input [23:0] a); mem = a[7:0] ^ a[15:8] ^ 8'h5A; endfunction
`endif

    always @(negedge cs_n) begin nbit = 0; cmd = 0; miso <= #8 1'b0; end
    always @(posedge cs_n) miso <= #8 1'bz;

    always @(posedge sck) if (!cs_n) begin
        sh_in = {sh_in[6:0], mosi};
        nbit  = nbit + 1;
        if (nbit == 8) cmd = sh_in;
        if (cmd == 8'h03 && nbit >= 9 && nbit <= 32) addr = {addr[22:0], mosi};
    end

    // следующий бит на выход — по спаду
    always @(negedge sck) if (!cs_n) begin
        if (cmd == 8'h9F && nbit >= 8) begin
            if ((nbit % 8) == 0) sh_out = id[23 - ((nbit / 8 - 1) % 3) * 8 -: 8];
            miso <= #8 sh_out[7 - (nbit % 8)];
        end else if (cmd == 8'h03 && nbit >= 32) begin
            if ((nbit % 8) == 0) begin sh_out = mem(addr); addr = addr + 1; end
            miso <= #8 sh_out[7 - (nbit % 8)];
        end
    end
endmodule
