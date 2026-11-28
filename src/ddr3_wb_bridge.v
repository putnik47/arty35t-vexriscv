`timescale 1ns / 1ps

// Мост Wishbone (кэши VexRiscv, домен CPU 100 МГц) -> один порт
// ddr3_arbiter (домен ui_clk). Замена ddr3_adapter из arty35t-picorv32:
// свой кэш тут не нужен, у ядра есть I-кэш и D-кэш.
//
// Что приходит от ядра (окно DDR3 = 0x1000_0000, 256 МБ, кэшируемое):
//   * чтение строки кэша: бёрст из 8 слов (CTI=010 ... 111), всегда с
//     начала 32-байтной строки. Мост читает строку целиком — ДВА пакета
//     по 128 бит, оба запроса уходят в арбитр подряд (два чтения «в
//     полёте»), — и отдаёт 8 слов по одному на каждый ACK;
//   * одиночное чтение (CTI=000) — так же читается вся 32-байтная строка
//     (простота; некэшируемых обращений к DDR3 ядро не делает);
//   * запись слова (D-кэш write-through) — отложенная (posted): ACK
//     сразу, как только запрос передан в домен ui_clk; один 128-битный
//     пакет с маской байтов. Следующее обращение ждёт, пока предыдущая
//     транзакция не завершится (busy), — порядок сохраняется.
//
// busy наружу — для ddr3_dma.hold: DMA не стартует, пока отложенная
// запись CPU не дошла до арбитра.
//
// CDC: toggle-синхронизаторы (как во всём проекте). tx_* и rd_buf
// квази-статичны: меняются только когда другая сторона их не читает.
module ddr3_wb_bridge (
    input  wire          clk,       // домен CPU
    input  wire          reset,     // активный высокий

    input  wire          wb_cyc,
    input  wire          wb_stb,
    input  wire          wb_we,
    input  wire [29:0]   wb_adr,    // адрес слова (байтовый адрес >> 2)
    input  wire [31:0]   wb_dat_w,
    input  wire [3:0]    wb_sel,
    input  wire [2:0]    wb_cti,
    output reg           wb_ack,
    output reg  [31:0]   wb_dat_r,

    output reg           busy,

    input  wire          ui_clk,
    input  wire          ui_rst,

    output reg           p_valid,
    input  wire          p_ready,
    output reg           p_write,
    output reg  [23:0]   p_line,
    output reg  [127:0]  p_wdata,
    output reg  [15:0]   p_wmask,
    input  wire          p_rsp_valid,
    input  wire [127:0]  p_rsp_data
);
    // байтовый адрес[27:5] = номер 32-байтной строки = wb_adr[25:3]
    wire [22:0] blk     = wb_adr[25:3];
    wire        req     = wb_cyc && wb_stb && !wb_ack;

    // ---------------------------------------------------------------
    // Домен CPU
    // ---------------------------------------------------------------
    localparam C_IDLE = 2'd0, C_FETCH = 2'd1, C_SERVE = 2'd2;
    reg [1:0]   cs = C_IDLE;

    reg         start_tog = 1'b0;
    reg  [22:0] tx_blk    = 23'h0;
    reg  [2:0]  tx_word   = 3'h0;
    reg  [31:0] tx_wdata  = 32'h0;
    reg  [3:0]  tx_sel    = 4'h0;
    reg         tx_write  = 1'b0;

    reg  [22:0] buf_blk   = 23'h0;      // какая строка лежит в rd_buf
    reg  [255:0] rd_buf   = 256'h0;     // домен ui_clk, квази-статичен к done
    reg         done_tog  = 1'b0;       // домен ui_clk

    reg d1 = 1'b0, d2 = 1'b0, d3 = 1'b0;
    always @(posedge clk) begin d1 <= done_tog; d2 <= d1; d3 <= d2; end
    wire done_pulse = d2 ^ d3;

    initial begin busy = 1'b0; wb_ack = 1'b0; wb_dat_r = 32'h0; end

    always @(posedge clk) begin
        wb_ack <= 1'b0;
        if (reset) begin
            cs   <= C_IDLE;
            busy <= 1'b0;
        end else begin
            if (done_pulse) busy <= 1'b0;

            case (cs)
                C_IDLE: if (req && (!busy || done_pulse)) begin
                    tx_blk    <= blk;
                    tx_word   <= wb_adr[2:0];
                    tx_wdata  <= wb_dat_w;
                    tx_sel    <= wb_sel;
                    tx_write  <= wb_we;
                    start_tog <= ~start_tog;
                    busy      <= 1'b1;
                    if (wb_we) begin
                        wb_ack <= 1'b1;          // отложенная запись
                    end else begin
                        buf_blk <= blk;
                        cs      <= C_FETCH;
                    end
                end

                C_FETCH: if (done_pulse) cs <= C_SERVE;

                // слова строки — по одному на ACK, пока бёрст в этой строке
                C_SERVE: begin
                    if (!wb_cyc) begin
                        cs <= C_IDLE;
                    end else if (req) begin
                        if (!wb_we && wb_adr[25:3] == buf_blk) begin
                            wb_dat_r <= rd_buf[wb_adr[2:0]*32 +: 32];
                            wb_ack   <= 1'b1;
                            if (wb_cti == 3'b111 || wb_cti == 3'b000) cs <= C_IDLE;
                        end else begin
                            cs <= C_IDLE;        // другое обращение — заново
                        end
                    end
                end

                default: cs <= C_IDLE;
            endcase
        end
    end

    // ---------------------------------------------------------------
    // Домен ui_clk
    // ---------------------------------------------------------------
    reg s1 = 1'b0, s2 = 1'b0, last_seen = 1'b0;
    always @(posedge ui_clk) begin s1 <= start_tog; s2 <= s1; end
    wire pending = (s2 != last_seen);

    localparam U_IDLE = 2'd0, U_REQ = 2'd1, U_RSP = 2'd2, U_DONE = 2'd3;
    reg [1:0] us = U_IDLE;
    reg       second = 1'b0;      // выдан ли уже второй пакет строки
    reg       got    = 1'b0;      // пришёл ли первый ответ

    always @(posedge ui_clk) begin
        if (ui_rst) begin
            us      <= U_IDLE;
            p_valid <= 1'b0;
        end else begin
            case (us)
                U_IDLE: if (pending) begin
                    last_seen <= s2;
                    p_valid   <= 1'b1;
                    p_write   <= tx_write;
                    second    <= 1'b0;
                    got       <= 1'b0;
                    if (tx_write) begin
                        p_line  <= {tx_blk, tx_word[2]};
                        p_wdata <= {4{tx_wdata}};
                        p_wmask <= 16'hFFFF;
                        p_wmask[tx_word[1:0]*4 +: 4] <= ~tx_sel;
                    end else begin
                        p_line  <= {tx_blk, 1'b0};
                    end
                    us <= U_REQ;
                end

                U_REQ: if (p_ready) begin
                    if (p_write) begin
                        p_valid <= 1'b0;
                        us      <= U_DONE;
                    end else if (!second) begin
                        p_line <= {tx_blk, 1'b1};    // второй пакет строки — сразу
                        second <= 1'b1;
                    end else begin
                        p_valid <= 1'b0;
                        us      <= U_RSP;
                    end
                end

                U_RSP: ;
                U_DONE: begin
                    done_tog <= ~done_tog;
                    us       <= U_IDLE;
                end
            endcase

            // ответы чтений приходят по порядку: сначала пакет 0, потом 1
            if (p_rsp_valid) begin
                if (!got) begin
                    rd_buf[127:0] <= p_rsp_data;
                    got <= 1'b1;
                end else begin
                    rd_buf[255:128] <= p_rsp_data;
                    us <= U_DONE;
                end
            end
        end
    end

endmodule
