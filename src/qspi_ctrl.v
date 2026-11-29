`timescale 1ns / 1ps

// SPI-мастер для конфигурационной Quad-SPI flash Arty A7 (16 МБ).
// SPI mode 0: SCK = clk/4 = 25 МГц. Команда и адрес идут по одной линии
// (MOSI = DQ0, MISO = DQ1, DQ2 = WP# и DQ3 = HOLD# держатся в 1), данные можно
// принимать и по четырём линиям (команда 0x6B Quad Output Fast Read): тогда
// все DQ — входы. SCK выходит на выделенную ножку CCLK через STARTUPE2 (vex_top).
//
// Регистры (смещение внутри окна, доступ словами, шина valid/ready):
//   +0x0  CTRL  запись: [0] = 1 — CS активен (cs_n = 0); снятие CS также
//               возвращает линии в однобитный режим (oe = 1);
//               чтение: [0] CS, [2] четырёхбитный режим
//   +0x4  TX    запись: передать байт [7:0] (ready — когда все 8 бит ушли);
//               чтение: последний принятый байт
//   +0x8  RX    чтение: передать 0x00 и вернуть принятый байт
//   +0xC  QUAD  запись: 8 тактов ожидания (dummy) команды 0x6B; в конце
//               последнего такта (SCK = 1, до спада, после которого flash
//               начинает выдавать данные) FPGA отпускает все DQ;
//               чтение: принять 4 байта по 4 линиям (8 тактов SCK, как один
//               байт в однобитном режиме) — первый байт flash в [7:0]
//
// Бит (или полубайт) длится 4 такта clk: фазы 0–1 SCK = 0, 2–3 SCK = 1.
// MOSI выставляется в начале бита (после спада SCK); вход, который flash
// меняет по спаду, защёлкивается в конце фазы 2 — через 30 нс после спада и
// за 10 нс до следующего, с запасом на задержки STARTUPE2 и ножек.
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
    output reg         oe    = 1'b1,  // 1 — FPGA ведёт DQ0 (MOSI), DQ2, DQ3 = 1
    input  wire [3:0]  din            // DQ3..DQ0 с ножек
);
    localparam OP_BYTE = 2'd0, OP_DUMMY = 2'd1, OP_QUAD = 2'd2;

    reg        busy  = 1'b0;
    reg [1:0]  op    = OP_BYTE;
    reg [4:0]  cnt   = 5'd0;        // [4:2] номер бита/полубайта, [1:0] фаза
    reg [7:0]  tx    = 8'h0;
    reg [7:0]  rx    = 8'h0;
    reg [31:0] qsr   = 32'h0;       // принятые полубайты, первый — в старших
    reg        ret_rx = 1'b0;       // ответить принятым байтом (доступ к RX)
    reg [3:0]  din_q = 4'h0;
    reg [1:0]  oe_dly = 2'd0;     // после снятия CS вернуть oe чуть позже: flash отпускает DQ за ~8 нс

    always @(posedge clk) din_q <= din;

    wire start = valid && !ready && !busy && oe_dly == 2'd0;
    wire [31:0] qword = {qsr[27:0], din_q};     // с последним полубайтом

    always @(posedge clk) begin
        ready <= 1'b0;
        if (reset) begin
            busy <= 1'b0;
            cs_n <= 1'b1;
            sck  <= 1'b0;
            oe   <= 1'b1;
            oe_dly <= 2'd0;
        end else if (oe_dly != 2'd0) begin
            oe_dly <= oe_dly - 1'b1;
            if (oe_dly == 2'd1) oe <= 1'b1;
        end else if (busy) begin
            cnt  <= cnt + 1'b1;
            sck  <= (cnt[1:0] == 2'd1) || (cnt[1:0] == 2'd2);   // SCK = 1 в фазах 2–3
            if (op == OP_BYTE && cnt[1:0] == 2'd3 && cnt[4:2] != 3'd7)
                mosi <= tx[3'd6 - cnt[4:2]];                     // следующий бит после спада
            if (cnt[1:0] == 2'd3) begin                          // din_q = ножки в конце фазы 2
                rx  <= {rx[6:0], din_q[1]};
                qsr <= {qsr[27:0], din_q};
            end
            if (op == OP_DUMMY && cnt == 5'd30) oe <= 1'b0;      // отпустить DQ до спада SCK
            if (cnt == 5'd31) begin
                busy  <= 1'b0;
                sck   <= 1'b0;
                ready <= 1'b1;
                rdata <= (op == OP_QUAD) ? {qword[7:0], qword[15:8], qword[23:16], qword[31:24]} :
                         ret_rx          ? {24'h0, rx[6:0], din_q[1]} : 32'h0;
            end
        end else if (start) begin
            cnt <= 5'd0;
            case (addr[3:2])
                2'd0: begin
                    if (we) begin
                        cs_n <= ~wdata[0];
                        if (!wdata[0] && !oe) oe_dly <= 2'd3;
                    end
                    rdata <= {29'h0, ~oe, 1'b0, ~cs_n};
                    ready <= 1'b1;
                end
                2'd1: if (we) begin
                          tx <= wdata[7:0]; mosi <= wdata[7]; ret_rx <= 1'b0;
                          op <= OP_BYTE; busy <= 1'b1;
                      end else begin
                          rdata <= {24'h0, rx}; ready <= 1'b1;
                      end
                2'd2: begin
                          tx <= 8'h00; mosi <= 1'b0; ret_rx <= 1'b1;
                          op <= OP_BYTE; busy <= 1'b1;
                      end
                2'd3: begin
                          tx <= 8'h00; mosi <= 1'b0; ret_rx <= 1'b0;
                          op <= we ? OP_DUMMY : OP_QUAD; busy <= 1'b1;
                      end
            endcase
        end
    end
endmodule
