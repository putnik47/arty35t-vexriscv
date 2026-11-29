`timescale 1ns / 1ps

// SoC для Linux: VexRiscv SMP-кластер из LiteX (1 ядро, RV32IMA, MMU Sv32,
// режимы M/S/U, I$/D$ по 4 КБ, строка 64 байта, встроенные CLINT и PLIC) +
// BRAM с загрузчиком + DDR3 через ddr3_wb_bridge (PKTS = 4) и ddr3_arbiter +
// UART, совместимый с LiteUART + QSPI flash + светодиоды.
//
// Карта памяти повторяет LiteX — под неё собран OpenSBI (litex/vexriscv:
// UART 0xF000_1000, CLINT 0xF001_0000, PLIC 0xF0C0_0000, прошивка с
// 0x40F0_0000) и пишется device tree:
//   0x0000_0000  BRAM 32 КБ (загрузчик lboot.c; сброс ядра — сюда)
//   0x4000_0000  DDR3 256 МБ (main_ram), кэшируемая
//   0xF000_1000  UART (liteuart.v)
//   0xF000_2000  GPIO: +0 светодиоды [3:0]
//   0xF000_3000  QSPI flash (qspi_ctrl.v)
//   0xF001_0000  CLINT кластера (64 КБ)
//   0xF0C0_0000  PLIC кластера (4 МБ)
// Адреса с битом 31 = 1 ядро не кэширует. Обращение мимо всех устройств
// получает ACK с нулём (а не зависание).
//
// Шина кластера — одна (peripheral, Wishbone, адрес слова): по ней идут и
// память, и устройства (вариант «_Wm»). Строки кэша читаются бёрстами
// CTI = 010 ... 111 по 16 слов.
module linux_soc #(
    parameter FIRMWARE_FILE = "lboot.hex",
    parameter integer UART_DIV = 868          // 115200 при 100 МГц (в симуляции — меньше)
) (
    input  wire        clk,             // 100 МГц
    input  wire        reset,

    output reg  [3:0]  led = 4'h0,
    output wire        uart_tx,
    input  wire        uart_rx,

    output wire        qspi_sck,
    output wire        qspi_cs_n,
    output wire        qspi_mosi,
    output wire        qspi_oe,
    input  wire [3:0]  qspi_din,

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
    // ---------------------------------------------------------------
    // Кластер VexRiscv SMP
    // ---------------------------------------------------------------
    wire        p_cyc, p_stb, p_we;
    wire [29:0] p_adr;
    wire [31:0] p_dat_w;
    wire [3:0]  p_sel;
    wire [2:0]  p_cti;
    wire [1:0]  p_bte;
    reg         p_ack;
    reg  [31:0] p_dat_r;

    wire        clint_ack, plic_ack;
    wire [31:0] clint_dat, plic_dat;
    wire        uart_irq;

    wire [31:0] badr = {p_adr, 2'b00};
    wire s_ram   = badr[31:15] == 17'h0;                 // 0x0000_0000..0x0000_7FFF
    wire s_ddr   = badr[31:28] == 4'h4;                  // 0x4000_0000..0x4FFF_FFFF
    wire s_uart  = badr[31:8]  == 24'hF00010;
    wire s_gpio  = badr[31:8]  == 24'hF00020;
    wire s_qspi  = badr[31:8]  == 24'hF00030;
    wire s_clint = badr[31:16] == 16'hF001;
    wire s_plic  = badr[31:22] == 10'b1111_0000_11;      // 0xF0C0_0000..0xF0FF_FFFF
    wire s_none  = !(s_ram || s_ddr || s_uart || s_gpio || s_qspi || s_clint || s_plic);
    wire req     = p_cyc && p_stb;

    VexRiscvLitexSmpCluster_Cc1_Iw32Is4096Iy1_Dw32Ds4096Dy1_ITs4DTs4_Ood_Wm u_cpu (
        .debugCd_external_clk   (clk),
        .debugCd_external_reset (reset),
        .interrupts             ({30'h0, uart_irq, 1'b0}),   // источник PLIC 1 — UART
        .debugPort_tdi (1'b0), .debugPort_enable (1'b0), .debugPort_capture (1'b0),
        .debugPort_shift (1'b0), .debugPort_update (1'b0), .debugPort_reset (1'b0),
        .debugPort_tdo (),
        .jtag_clk (1'b0),

        .clintWishbone_CYC (p_cyc && s_clint), .clintWishbone_STB (p_stb && s_clint),
        .clintWishbone_ACK (clint_ack), .clintWishbone_WE (p_we),
        .clintWishbone_ADR (p_adr[13:0]), .clintWishbone_DAT_MISO (clint_dat),
        .clintWishbone_DAT_MOSI (p_dat_w),

        .plicWishbone_CYC (p_cyc && s_plic), .plicWishbone_STB (p_stb && s_plic),
        .plicWishbone_ACK (plic_ack), .plicWishbone_WE (p_we),
        .plicWishbone_ADR (p_adr[19:0]), .plicWishbone_DAT_MISO (plic_dat),
        .plicWishbone_DAT_MOSI (p_dat_w),

        .peripheral_CYC (p_cyc), .peripheral_STB (p_stb), .peripheral_ACK (p_ack),
        .peripheral_WE (p_we), .peripheral_ADR (p_adr),
        .peripheral_DAT_MISO (p_dat_r), .peripheral_DAT_MOSI (p_dat_w),
        .peripheral_SEL (p_sel), .peripheral_ERR (1'b0),
        .peripheral_CTI (p_cti), .peripheral_BTE (p_bte)
    );

    // ---------------------------------------------------------------
    // BRAM 32 КБ: ACK через такт после запроса (бёрст — слово за 2 такта)
    // ---------------------------------------------------------------
    localparam integer MEM_WORDS = 8192;
    reg [31:0] mem [0:MEM_WORDS-1];
    initial if (FIRMWARE_FILE != "") $readmemh(FIRMWARE_FILE, mem);
    reg        ram_ack = 1'b0;
    reg [31:0] ram_q;
    always @(posedge clk) begin
        ram_ack <= 1'b0;
        if (req && s_ram && !ram_ack) begin
            ram_ack <= 1'b1;
            ram_q   <= mem[p_adr[12:0]];
            if (p_we) begin
                if (p_sel[0]) mem[p_adr[12:0]][7:0]   <= p_dat_w[7:0];
                if (p_sel[1]) mem[p_adr[12:0]][15:8]  <= p_dat_w[15:8];
                if (p_sel[2]) mem[p_adr[12:0]][23:16] <= p_dat_w[23:16];
                if (p_sel[3]) mem[p_adr[12:0]][31:24] <= p_dat_w[31:24];
            end
        end
    end

    // ---------------------------------------------------------------
    // DDR3: мост (строка 64 байта = 4 пакета) -> арбитр -> MIG
    // ---------------------------------------------------------------
    wire        br_ack;
    wire [31:0] br_dat;
    wire [1:0]  rq_v, rq_r, rq_w;
    wire [47:0] rq_l;
    wire [255:0] rq_d;
    wire [31:0] rq_m;
    wire [1:0]  rs_v;
    wire [127:0] rs_d;

    ddr3_wb_bridge #(.PKTS(4)) u_bridge (
        .clk (clk), .reset (reset),
        .wb_cyc (p_cyc && s_ddr), .wb_stb (p_stb && s_ddr), .wb_we (p_we), .wb_adr (p_adr),
        .wb_dat_w (p_dat_w), .wb_sel (p_sel), .wb_cti (p_cti),
        .wb_ack (br_ack), .wb_dat_r (br_dat),
        .busy (),
        .ui_clk (ui_clk), .ui_rst (ui_rst),
        .p_valid (rq_v[0]), .p_ready (rq_r[0]), .p_write (rq_w[0]),
        .p_line (rq_l[23:0]), .p_wdata (rq_d[127:0]), .p_wmask (rq_m[15:0]),
        .p_rsp_valid (rs_v[0]), .p_rsp_data (rs_d)
    );
    // порт 1 арбитра свободен (место для DMA)
    assign rq_v[1] = 1'b0; assign rq_w[1] = 1'b0;
    assign rq_l[47:24] = 24'h0; assign rq_d[255:128] = 128'h0; assign rq_m[31:16] = 16'h0;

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

    // ---------------------------------------------------------------
    // Устройства
    // ---------------------------------------------------------------
    wire        uart_ready;
    wire [31:0] uart_dat;
    liteuart #(.DIV(UART_DIV)) u_uart (
        .clk (clk), .reset (reset),
        .valid (req && s_uart), .addr (badr[4:0]), .we (p_we), .wdata (p_dat_w), .sel (p_sel),
        .ready (uart_ready), .rdata (uart_dat),
        .tx (uart_tx), .rx (uart_rx), .irq (uart_irq)
    );

    wire        qspi_ready;
    wire [31:0] qspi_dat;
    qspi_ctrl u_qspi (
        .clk (clk), .reset (reset),
        .valid (req && s_qspi), .addr (badr[3:0]), .we (p_we), .wdata (p_dat_w),
        .ready (qspi_ready), .rdata (qspi_dat),
        .sck (qspi_sck), .cs_n (qspi_cs_n), .mosi (qspi_mosi), .oe (qspi_oe), .din (qspi_din)
    );

    reg misc_ack = 1'b0;                 // GPIO и «пустые» адреса
    always @(posedge clk) begin
        misc_ack <= 1'b0;
        if (req && (s_gpio || s_none) && !misc_ack) begin
            misc_ack <= 1'b1;
            if (s_gpio && p_we && p_sel[0]) led <= p_dat_w[3:0];
        end
    end

    always @(*) begin
        p_ack   = ram_ack || br_ack || uart_ready || qspi_ready || misc_ack ||
                  (s_clint && clint_ack) || (s_plic && plic_ack);
        p_dat_r = ram_ack    ? ram_q :
                  br_ack     ? br_dat :
                  uart_ready ? uart_dat :
                  qspi_ready ? qspi_dat :
                  s_clint    ? clint_dat :
                  s_plic     ? plic_dat :
                  (misc_ack && s_gpio) ? {28'h0, led} : 32'h0;
    end
endmodule
