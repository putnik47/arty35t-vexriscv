`timescale 1ns / 1ps

// Простой SPI-мастер для конфигурационной Quad-SPI flash Arty A7 (16 МБ).
// Однобитный режим SPI mode 0: SCK = clk/4 = 25 МГц (обычное чтение 0x03
// допускает до 50 МГц), MOSI = DQ0, MISO = DQ1; DQ2 (WP#) и DQ3 (HOLD#) в этом
// режиме держатся в 1 снаружи (vex_top). SCK выходит на выделенную ножку CCLK
// через STARTUPE2 (тоже в vex_top) — у 7-series её нельзя взять как обычную.
//
// Регистры (смещение внутри окна, доступ словами, шина valid/ready):
//   +0x0  CTRL  запись: [0] = 1 — CS активен (cs_n = 0); чтение: [0] CS, [1] busy
//   +0x4  TX    запись: передать байт [7:0] (ready — когда все 8 бит ушли);
//               чтение: последний принятый байт
//   +0x8  RX    чтение: передать 0x00 и вернуть принятый байт (один доступ на
//               байт при чтении данных flash)
//
// Бит длится 4 такта clk: фазы 0–1 SCK = 0, 2–3 SCK = 1. MOSI выставляется в
// начале бита (после спада SCK); MISO, который flash меняет по спаду,
// защёлкивается в конце фазы 2 — через 30 нс после спада и за 10 нс до
// следующего, с запасом на задержки STARTUPE2 и ножек.
//
// Важно: после конфигурации FPGA первые 3 фронта USRCCLKO STARTUPE2
// «съедает» (переключение источника CCLK) — программа должна сначала
// передать пару байтов при неактивном CS.
module qspi_ctrl (
    input  wire        clk,
    input  wire        reset,

    input  wire        valid,      // обращение к окну контроллера
    input  wire [3:0]  addr,       // байтовое смещение [3:0]
    input  wire        we,
    input  wire [31:0] wdata,
    output reg         ready = 1'b0,
    output reg  [31:0] rdata = 32'h0,

    output reg         sck   = 1'b0,
    output reg         cs_n  = 1'b1,
    output reg         mosi  = 1'b0,
    input  wire        miso
);
    reg        busy  = 1'b0;
    reg [4:0]  cnt   = 5'd0;        // [4:2] номер бита, [1:0] фаза
    reg [7:0]  tx    = 8'h0;
    reg [7:0]  rx    = 8'h0;
    reg        ret_rx = 1'b0;       // ответить принятым байтом (доступ к RX)
    reg        miso_q = 1'b0;

    always @(posedge clk) miso_q <= miso;

    wire start = valid && !ready && !busy;

    always @(posedge clk) begin
        ready <= 1'b0;
        if (reset) begin
            busy <= 1'b0;
            cs_n <= 1'b1;
            sck  <= 1'b0;
        end else if (busy) begin
            cnt  <= cnt + 1'b1;
            sck  <= (cnt[1:0] == 2'd1) || (cnt[1:0] == 2'd2);   // SCK = 1 в фазах 2–3
            if (cnt[1:0] == 2'd3 && cnt[4:2] != 3'd7)
                mosi <= tx[3'd6 - cnt[4:2]];                     // следующий бит после спада
            if (cnt[1:0] == 2'd3) rx   <= {rx[6:0], miso_q};    // miso_q = ножка в конце фазы 2
            if (cnt == 5'd31) begin
                busy  <= 1'b0;
                sck   <= 1'b0;
                ready <= 1'b1;
                rdata <= ret_rx ? {24'h0, rx[6:0], miso_q} : 32'h0;
            end
        end else if (start) begin
            case (addr[3:2])
                2'd0: begin
                    if (we) cs_n <= ~wdata[0];
                    rdata <= {30'h0, 1'b0, ~cs_n};
                    ready <= 1'b1;
                end
                2'd1: if (we) begin
                          tx <= wdata[7:0]; mosi <= wdata[7]; ret_rx <= 1'b0;
                          cnt <= 5'd0; busy <= 1'b1;
                      end else begin
                          rdata <= {24'h0, rx}; ready <= 1'b1;
                      end
                2'd2: begin
                          tx <= 8'h00; mosi <= 1'b0; ret_rx <= 1'b1;
                          cnt <= 5'd0; busy <= 1'b1;
                      end
                default: begin rdata <= 32'h0; ready <= 1'b1; end
            endcase
        end
    end
endmodule
