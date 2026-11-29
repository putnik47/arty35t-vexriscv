`timescale 1ns / 1ps

// SoC на VexRiscv без MIG и тактирования DDR3 (они в vex_top.v) — так этот
// же модуль целиком идёт и в железо, и в тестбенч с моделью MIG
// (sim/tb_soc.v + sim/mig_ui_model.v).
//
// Карта адресов (байтовая). Бит 31 = 1 — некэшируемая зона ядра (IO); для
// периферии он срезается, поэтому eth_periph и ddr3_dma видят те же адреса,
// что в arty35t-picorv32, и перенесены без изменений.
//   0x0000_0000  BRAM 32 КБ (загрузчик + быстрая память программ и данных)
//   0x1000_0000  DDR3 256 МБ, КЭШИРУЕМАЯ (I$/D$ ядра) — ddr3_wb_bridge
//   0x8200_0000  GPIO -> led[3:0]
//   0x8200_0004  UART делитель
//   0x8200_0008  UART данные
//   0x8200_000C  счётчик тактов CPU (CSR cycle в этом варианте ядра = 0)
//   0x8210_0000  Ethernet (eth_periph): TX/RX буферы и управление
//   0x8300_0000  DMA DDR3 (ddr3_dma): CTRL ADDR LEN SEED MAXOUT ERRORS CYCLES FIRST
//   0x8400_0000  CLINT (раскладка SiFive): +0x0000 msip, +0x4000 mtimecmp (64 бит),
//                +0xBFF8 mtime (64 бит, 100 МГц) — таймер для FreeRTOS и т. п.
//   0x8500_0000  QSPI flash (qspi_ctrl): +0 CTRL (CS), +4 TX байт, +8 RX (передать 0x00 и принять), +C QUAD (dummy / 4 байта по 4 линиям)
//
// Когерентность: D-кэш write-through, поэтому записи CPU видны DMA сразу
// (DMA ждёт, пока отложенная запись моста дойдёт до арбитра — hold). После
// записи DMA в DDR3 программа обязана сбросить D-кэш (soc.h: dcache_flush).
module vex_soc #(
    parameter FIRMWARE_FILE = "firmware.hex"
) (
    input  wire        clk,          // CLK100MHZ
    input  wire        reset,        // активный высокий

    output wire [3:0]  led,
    output wire        uart_tx,
    input  wire        uart_rx,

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

    // конфигурационная SPI flash (SCK — через STARTUPE2 в vex_top)
    output wire        qspi_sck,
    output wire        qspi_cs_n,
    output wire        qspi_mosi,
    output wire        qspi_oe,      // 1 - FPGA ведёт DQ0, DQ2, DQ3; 0 - все DQ входы (четырёхбитный приём)
    input  wire [3:0]  qspi_din,     // DQ3..DQ0

    // MIG native-интерфейс (домен ui_clk)
    input  wire          ui_clk,
    input  wire          ui_rst,
    input  wire          calib_done,
    output wire [27:0]   app_addr,
    output wire [2:0]    app_cmd,
    output wire          app_en,
    output wire [127:0]  app_wdf_data,
    output wire          app_wdf_end,
    output wire [15:0]   app_wdf_mask,
    output wire          app_wdf_wren,
    input  wire [127:0]  app_rd_data,
    input  wire          app_rd_data_valid,
    input  wire          app_rdy,
    input  wire          app_wdf_rdy
);
    localparam integer MEM_WORDS = 8192;
    localparam integer AW = 13;

    // CLINT -> ядро (логика ниже, в блоке IO)
    reg         clint_mtip = 1'b0;
    reg         clint_msip = 1'b0;
    reg         clint_ack  = 1'b0;
    reg  [31:0] clint_q    = 32'h0;

    // ---------------------------------------------------------------
    // Ядро
    // ---------------------------------------------------------------
    wire        i_cyc, i_stb, i_we;
    wire [29:0] i_adr;
    wire [31:0] i_dat_w;
    wire [3:0]  i_sel;
    wire [2:0]  i_cti;
    wire [1:0]  i_bte;
    wire        i_ack;
    wire [31:0] i_dat_r;

    wire        d_cyc, d_stb, d_we;
    wire [29:0] d_adr;
    wire [31:0] d_dat_w;
    wire [3:0]  d_sel;
    wire [2:0]  d_cti;
    wire [1:0]  d_bte;
    wire        d_ack;
    reg  [31:0] d_dat_r;

    VexRiscv u_cpu (
        .externalResetVector    (32'h0000_0000),
        .timerInterrupt         (clint_mtip),
        .softwareInterrupt      (clint_msip),
        .externalInterruptArray (32'h0),
        .iBusWishbone_CYC (i_cyc), .iBusWishbone_STB (i_stb), .iBusWishbone_ACK (i_ack),
        .iBusWishbone_WE  (i_we),  .iBusWishbone_ADR (i_adr), .iBusWishbone_DAT_MISO (i_dat_r),
        .iBusWishbone_DAT_MOSI (i_dat_w), .iBusWishbone_SEL (i_sel), .iBusWishbone_ERR (1'b0),
        .iBusWishbone_CTI (i_cti), .iBusWishbone_BTE (i_bte),
        .dBusWishbone_CYC (d_cyc), .dBusWishbone_STB (d_stb), .dBusWishbone_ACK (d_ack),
        .dBusWishbone_WE  (d_we),  .dBusWishbone_ADR (d_adr), .dBusWishbone_DAT_MISO (d_dat_r),
        .dBusWishbone_DAT_MOSI (d_dat_w), .dBusWishbone_SEL (d_sel), .dBusWishbone_ERR (1'b0),
        .dBusWishbone_CTI (d_cti), .dBusWishbone_BTE (d_bte),
        .clk (clk), .reset (reset)
    );

    // декодирование (адрес слова: байтовый [31:28] = adr[29:26])
    wire i_ddr = (i_adr[29:26] == 4'h1);
    wire d_io  =  d_adr[29];
    wire d_ddr = !d_io && (d_adr[29:26] == 4'h1);
    wire d_ram = !d_io && !d_ddr;

    // ---------------------------------------------------------------
    // BRAM: порт A — iBus, порт B — dBus
    // ---------------------------------------------------------------
    reg [31:0] mem [0:MEM_WORDS-1];
    initial if (FIRMWARE_FILE != "") $readmemh(FIRMWARE_FILE, mem);

    reg [31:0] mem_qa, mem_qb;
    reg        i_ram_ack = 1'b0, d_ram_ack = 1'b0;
    wire i_ram_req = i_cyc && i_stb && !i_ddr && !i_ram_ack;
    wire d_ram_req = d_cyc && d_stb && d_ram  && !d_ram_ack;

    always @(posedge clk) begin
        mem_qa    <= mem[i_adr[AW-1:0]];
        i_ram_ack <= i_ram_req && !reset;
    end
    integer b;
    always @(posedge clk) begin
        if (d_ram_req && d_we)
            for (b = 0; b < 4; b = b + 1)
                if (d_sel[b]) mem[d_adr[AW-1:0]][b*8 +: 8] <= d_dat_w[b*8 +: 8];
        mem_qb    <= mem[d_adr[AW-1:0]];
        d_ram_ack <= d_ram_req && !reset;
    end

    // ---------------------------------------------------------------
    // DDR3: iBus и dBus делят один мост (владелец держит его, пока CYC)
    // ---------------------------------------------------------------
    localparam O_NONE = 2'd0, O_I = 2'd1, O_D = 2'd2;
    reg [1:0] owner = O_NONE;
    wire i_ddr_req = i_cyc && i_stb && i_ddr;
    wire d_ddr_req = d_cyc && d_stb && d_ddr;
    always @(posedge clk) begin
        if (reset) owner <= O_NONE;
        else case (owner)
            O_NONE: if (d_ddr_req) owner <= O_D; else if (i_ddr_req) owner <= O_I;
            O_I:    if (!i_cyc) owner <= O_NONE;
            O_D:    if (!d_cyc) owner <= O_NONE;
            default: owner <= O_NONE;
        endcase
    end

    wire        br_cyc = (owner == O_I) ? (i_cyc && i_ddr) : (owner == O_D) ? (d_cyc && d_ddr) : 1'b0;
    wire        br_stb = (owner == O_I) ? i_stb : d_stb;
    wire        br_we  = (owner == O_I) ? 1'b0  : d_we;
    wire [29:0] br_adr = (owner == O_I) ? i_adr : d_adr;
    wire [2:0]  br_cti = (owner == O_I) ? i_cti : d_cti;
    wire        br_ack;
    wire [31:0] br_dat_r;
    wire        br_busy;

    wire [1:0]   rq_v, rq_r, rq_w, rs_v;
    wire [47:0]  rq_l;
    wire [255:0] rq_d;
    wire [31:0]  rq_m;
    wire [127:0] rs_d;

    ddr3_wb_bridge u_bridge (
        .clk (clk), .reset (reset),
        .wb_cyc (br_cyc), .wb_stb (br_stb), .wb_we (br_we), .wb_adr (br_adr),
        .wb_dat_w (d_dat_w), .wb_sel (d_sel), .wb_cti (br_cti),
        .wb_ack (br_ack), .wb_dat_r (br_dat_r),
        .busy (br_busy),
        .ui_clk (ui_clk), .ui_rst (ui_rst),
        .p_valid (rq_v[0]), .p_ready (rq_r[0]), .p_write (rq_w[0]),
        .p_line (rq_l[23:0]), .p_wdata (rq_d[127:0]), .p_wmask (rq_m[15:0]),
        .p_rsp_valid (rs_v[0]), .p_rsp_data (rs_d)
    );

    assign i_ack   = i_ram_ack || (owner == O_I && br_ack);
    assign i_dat_r = i_ram_ack ? mem_qa : br_dat_r;

    // ---------------------------------------------------------------
    // IO (бит 31 = 1): локальные регистры + периферия в стиле PicoRV32
    // ---------------------------------------------------------------
    wire [31:0] io_addr  = {1'b0, d_adr[28:0], 2'b00};
    wire        io_valid = d_cyc && d_stb && d_io;
    wire [3:0]  io_wstrb = d_we ? d_sel : 4'b0;

    // GPIO / UART / такты: 0x0200_0000..0x0200_000F
    wire        loc_sel = io_valid && (io_addr[31:4] == 28'h020_0000);
    wire [1:0]  loc_reg = io_addr[3:2];
    reg         loc_ack = 1'b0;
    reg  [31:0] loc_q   = 32'h0;
    wire        loc_req = loc_sel && !loc_ack;

    reg  [31:0] gpio_reg  = 32'h0;
    reg  [31:0] cycle_cnt = 32'h0;
    always @(posedge clk) cycle_cnt <= cycle_cnt + 1'b1;
    assign led = gpio_reg[3:0];

    wire [31:0] uart_div_do, uart_dat_do;
    wire        uart_dat_wait;
    wire        uart_dat_we = loc_req && loc_reg == 2'd2 &&  d_we && d_sel[0];
    wire        uart_dat_re = loc_req && loc_reg == 2'd2 && !d_we;

    simpleuart #(.DEFAULT_DIV(868)) u_uart (
        .clk (clk), .resetn (!reset), .ser_tx (uart_tx), .ser_rx (uart_rx),
        .reg_div_we ((loc_req && loc_reg == 2'd1 && d_we) ? d_sel : 4'b0),
        .reg_div_di (d_dat_w), .reg_div_do (uart_div_do),
        .reg_dat_we (uart_dat_we), .reg_dat_re (uart_dat_re),
        .reg_dat_di (d_dat_w), .reg_dat_do (uart_dat_do), .reg_dat_wait (uart_dat_wait)
    );

    always @(posedge clk) begin
        loc_ack <= 1'b0;
        if (reset) gpio_reg <= 32'h0;
        else if (loc_req) case (loc_reg)
            2'd0: begin
                if (d_we) for (b = 0; b < 4; b = b + 1)
                    if (d_sel[b]) gpio_reg[b*8 +: 8] <= d_dat_w[b*8 +: 8];
                loc_q <= gpio_reg; loc_ack <= 1'b1;
            end
            2'd1: begin loc_q <= uart_div_do; loc_ack <= 1'b1; end
            2'd2: if (!(uart_dat_we && uart_dat_wait)) begin loc_q <= uart_dat_do; loc_ack <= 1'b1; end
            2'd3: begin loc_q <= cycle_cnt; loc_ack <= 1'b1; end
        endcase
    end

    // Ethernet и DMA — модули из arty35t-picorv32 с их шиной valid/ready
    wire        eth_ready, dma_ready;
    wire [31:0] eth_rdata, dma_rdata;

    eth_periph u_eth (
        .CLK100MHZ (clk),
        .mem_valid (io_valid), .mem_addr (io_addr), .mem_wdata (d_dat_w),
        .mem_wstrb (io_wstrb), .mem_ready (eth_ready), .mem_rdata (eth_rdata),
        .eth_ref_clk (eth_ref_clk), .eth_rstn (eth_rstn),
        .eth_rx_clk (eth_rx_clk), .eth_rx_dv (eth_rx_dv), .eth_rxd (eth_rxd),
        .eth_tx_clk (eth_tx_clk), .eth_tx_en (eth_tx_en), .eth_txd (eth_txd),
        .eth_mdc (eth_mdc), .eth_mdio (eth_mdio)
    );

    ddr3_dma u_dma (
        .clk (clk), .resetn (!reset),
        .mem_valid (io_valid), .mem_addr (io_addr), .mem_wdata (d_dat_w),
        .mem_wstrb (io_wstrb), .mem_ready (dma_ready), .mem_rdata (dma_rdata),
        .hold (br_busy), .inv_all (), .c_hits (32'h0), .c_miss (32'h0),
        .ui_clk (ui_clk), .ui_clk_sync_rst (ui_rst),
        .p_valid (rq_v[1]), .p_ready (rq_r[1]), .p_write (rq_w[1]),
        .p_line (rq_l[47:24]), .p_wdata (rq_d[255:128]), .p_wmask (rq_m[31:16]),
        .p_rsp_valid (rs_v[1]), .p_rsp_data (rs_d)
    );

    // IO мимо всех устройств — отвечаем нулём, а не вешаем ядро
    wire eth_sel_w = io_addr[31:10] == 22'h008400;   // 0x0210_0000..0x0210_03FF
    wire dma_sel_w = io_addr[31:8]  == 24'h030000;   // 0x0300_0000..0x0300_00FF
    wire clint_sel_w = io_addr[31:16] == 16'h0400;     // 0x0400_0000..0x0400_FFFF
    wire qspi_sel_w  = io_addr[31:16] == 16'h0500;     // 0x0500_0000..0x0500_FFFF

    wire        qspi_ready;
    wire [31:0] qspi_rdata;
    qspi_ctrl u_qspi (
        .clk (clk), .reset (reset),
        .valid (io_valid && qspi_sel_w), .addr (io_addr[3:0]), .we (d_we), .wdata (d_dat_w),
        .ready (qspi_ready), .rdata (qspi_rdata),
        .sck (qspi_sck), .cs_n (qspi_cs_n), .mosi (qspi_mosi), .oe (qspi_oe), .din (qspi_din)
    );

    // CLINT: mtime считает такты CPU (100 МГц), mtimecmp при сбросе = все
    // единицы (прерывания нет, пока программа его не задаст). Прерывание
    // таймера — уровень (mtime >= mtimecmp), как требует спецификация;
    // снимается записью нового mtimecmp.
    reg  [63:0] mtime    = 64'h0;
    reg  [63:0] mtimecmp = {64{1'b1}};
    wire        clint_req = io_valid && clint_sel_w && !clint_ack;
    wire [15:0] clint_off = io_addr[15:0];
    always @(posedge clk) begin
        mtime      <= mtime + 1'b1;
        clint_mtip <= (mtime >= mtimecmp);
        clint_ack  <= 1'b0;
        if (reset) begin
            mtimecmp   <= {64{1'b1}};
            clint_msip <= 1'b0;
        end else if (clint_req) begin
            clint_ack <= 1'b1;
            case (clint_off)
                16'h0000: begin clint_q <= {31'h0, clint_msip}; if (d_we && d_sel[0]) clint_msip <= d_dat_w[0]; end
                16'h4000: begin clint_q <= mtimecmp[31:0];  if (d_we) mtimecmp[31:0]  <= d_dat_w; end
                16'h4004: begin clint_q <= mtimecmp[63:32]; if (d_we) mtimecmp[63:32] <= d_dat_w; end
                16'hBFF8: clint_q <= mtime[31:0];
                16'hBFFC: clint_q <= mtime[63:32];
                default:  clint_q <= 32'h0;
            endcase
        end
    end
    reg  nul_ack = 1'b0;
    always @(posedge clk)
        nul_ack <= io_valid && !loc_sel && !eth_sel_w && !dma_sel_w && !clint_sel_w && !qspi_sel_w && !nul_ack;

    // ---------------------------------------------------------------
    // Ответ dBus
    // ---------------------------------------------------------------
    assign d_ack = d_ram_ack || (owner == O_D && br_ack) || loc_ack || eth_ready || dma_ready || clint_ack || qspi_ready || nul_ack;
    always @* begin
        if      (owner == O_D && br_ack) d_dat_r = br_dat_r;
        else if (loc_ack)                d_dat_r = loc_q;
        else if (eth_ready)              d_dat_r = eth_rdata;
        else if (dma_ready)              d_dat_r = dma_rdata;
        else if (clint_ack)              d_dat_r = clint_q;
        else if (qspi_ready)             d_dat_r = qspi_rdata;
        else if (nul_ack)                d_dat_r = 32'h0;
        else                             d_dat_r = mem_qb;
    end

    // ---------------------------------------------------------------
    // Арбитр DDR3: порт 0 — CPU (мост), порт 1 — DMA
    // ---------------------------------------------------------------
    ddr3_arbiter #(.NPORTS(2), .MAX_RD(32)) u_arb (
        .clk (ui_clk), .rst (ui_rst), .calib_done (calib_done),
        .req_valid (rq_v), .req_ready (rq_r), .req_write (rq_w),
        .req_line (rq_l), .req_wdata (rq_d), .req_wmask (rq_m),
        .rsp_valid (rs_v), .rsp_data (rs_d),
        .app_addr (app_addr), .app_cmd (app_cmd), .app_en (app_en),
        .app_wdf_data (app_wdf_data), .app_wdf_end (app_wdf_end),
        .app_wdf_mask (app_wdf_mask), .app_wdf_wren (app_wdf_wren),
        .app_rd_data (app_rd_data), .app_rd_data_valid (app_rd_data_valid),
        .app_rdy (app_rdy), .app_wdf_rdy (app_wdf_rdy)
    );

endmodule
