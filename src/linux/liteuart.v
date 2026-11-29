`timescale 1ns / 1ps

// UART, совместимый по регистрам с LiteUART (LiteX) — его ждут OpenSBI
// (lib/utils/serial/litex-uart.c) и драйвер ядра Linux (drivers/tty/serial/
// liteuart.c, compatible = "litex,liteuart"). Регистры CSR LiteX по 32 бита
// (csr_data_width = 32), значимы младшие 8 бит:
//   +0x00 RXTX        запись — передать байт; чтение — байт в голове RX FIFO
//   +0x04 TXFULL      1 — TX FIFO полон
//   +0x08 RXEMPTY     1 — RX FIFO пуст
//   +0x0C EV_STATUS   [0] TX: FIFO не полон, [1] RX: FIFO не пуст
//   +0x10 EV_PENDING  чтение — как EV_STATUS; запись 1 в [1] — снять байт с
//                     головы RX FIFO (так LiteX «подтверждает» приём)
//   +0x14 EV_ENABLE   разрешение прерываний (irq = pending & enable)
//   +0x18 TXEMPTY     1 — TX FIFO пуст и передатчик свободен
//   +0x1C RXFULL      1 — RX FIFO полон
// 8N1, скорость = clk / DIV. FIFO по 16 байт.
module liteuart #(
    parameter integer DIV = 868          // 100 МГц / 115200
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        valid,
    input  wire [4:0]  addr,             // байтовое смещение
    input  wire        we,
    input  wire [31:0] wdata,
    input  wire [3:0]  sel,
    output reg         ready = 1'b0,
    output reg  [31:0] rdata = 32'h0,

    output reg         tx = 1'b1,
    input  wire        rx,
    output wire        irq
);
    // ---------------- TX FIFO ----------------
    reg [7:0] txf [0:15];
    reg [4:0] tx_wp = 5'd0, tx_rp = 5'd0;
    wire tx_full  = (tx_wp - tx_rp) == 5'd16;
    wire tx_empty = tx_wp == tx_rp;

    reg [9:0]  tsh = 10'h3FF;
    reg [3:0]  tbits = 4'd0;
    reg [15:0] tcnt = 16'd0;
    wire tx_idle = (tbits == 4'd0);

    // ---------------- RX FIFO ----------------
    reg [7:0] rxf [0:15];
    reg [4:0] rx_wp = 5'd0, rx_rp = 5'd0;
    wire rx_full  = (rx_wp - rx_rp) == 5'd16;
    wire rx_empty = rx_wp == rx_rp;

    reg rx1 = 1'b1, rx2 = 1'b1;
    always @(posedge clk) begin rx1 <= rx; rx2 <= rx1; end
    reg [3:0]  rbits = 4'd0;
    reg [15:0] rcnt = 16'd0;
    reg [7:0]  rsh = 8'h0;

    reg [1:0] ev_enable = 2'b00;
    wire [1:0] ev_status = {!rx_empty, !tx_full};
    assign irq = |(ev_status & ev_enable);

    wire acc = valid && !ready;
    wire wr_tx  = acc && we && addr[4:2] == 3'd0 && sel[0];
    wire pop_rx = acc && we && addr[4:2] == 3'd4 && sel[0] && wdata[1];

    always @(posedge clk) begin
        ready <= 1'b0;
        if (reset) begin
            tx_wp <= 5'd0; tx_rp <= 5'd0; rx_wp <= 5'd0; rx_rp <= 5'd0;
            tbits <= 4'd0; tx <= 1'b1; rbits <= 4'd0; ev_enable <= 2'b00;
        end else begin
            // регистры
            if (acc) begin
                ready <= 1'b1;
                case (addr[4:2])
                    3'd0: rdata <= {24'h0, rxf[rx_rp[3:0]]};
                    3'd1: rdata <= {31'h0, tx_full};
                    3'd2: rdata <= {31'h0, rx_empty};
                    3'd3: rdata <= {30'h0, ev_status};
                    3'd4: rdata <= {30'h0, ev_status};
                    3'd5: rdata <= {30'h0, ev_enable};
                    3'd6: rdata <= {31'h0, tx_empty && tx_idle};
                    3'd7: rdata <= {31'h0, rx_full};
                endcase
                if (we && addr[4:2] == 3'd5 && sel[0]) ev_enable <= wdata[1:0];
            end
            if (wr_tx && !tx_full) begin           // в полный FIFO байт теряется (как в LiteX)
                txf[tx_wp[3:0]] <= wdata[7:0];
                tx_wp <= tx_wp + 1'b1;
            end
            if (pop_rx && !rx_empty) rx_rp <= rx_rp + 1'b1;

            // передатчик
            if (tx_idle) begin
                if (!tx_empty) begin
                    tsh   <= {1'b1, txf[tx_rp[3:0]], 1'b0};
                    tx_rp <= tx_rp + 1'b1;
                    tbits <= 4'd11;                 // старт, 8 бит, стоп + ещё один стоп-интервал
                    tcnt  <= 16'd0;
                end
            end else if (tcnt == 16'd0) begin
                tx    <= tsh[0];
                tsh   <= {1'b1, tsh[9:1]};
                tbits <= tbits - 1'b1;
                tcnt  <= DIV - 1;
            end else begin
                tcnt <= tcnt - 1'b1;
            end

            // приёмник: старт-бит, середина каждого бита
            if (rbits == 4'd0) begin
                if (!rx2) begin rbits <= 4'd10; rcnt <= DIV / 2; end
            end else if (rcnt == 16'd0) begin
                rcnt  <= DIV - 1;
                rbits <= rbits - 1'b1;
                if (rbits == 4'd10) begin
                    if (rx2) rbits <= 4'd0;           // ложный старт
                end else if (rbits == 4'd1) begin
                    if (rx2 && !rx_full) begin         // стоп-бит
                        rxf[rx_wp[3:0]] <= rsh;
                        rx_wp <= rx_wp + 1'b1;
                    end
                end else begin
                    rsh <= {rx2, rsh[7:1]};
                end
            end else begin
                rcnt <= rcnt - 1'b1;
            end
        end
    end
endmodule
