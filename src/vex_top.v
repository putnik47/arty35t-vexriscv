`timescale 1ns / 1ps

// Прототип SoC на VexRiscv (Arty A7-35T, 100 МГц): ядро + 32 КБ BRAM + UART
// + светодиоды. Задача прототипа — честно сравнить ядро с PicoRV32 на той же
// частоте и тех же программах, прежде чем переносить DDR3 и периферию.
//
// VexRiscv (third_party/vexriscv/VexRiscv.v — вариант «standard» из LiteX):
// RV32IM, 5-стадийный конвейер, I-кэш и D-кэш по 4 КБ (строка 32 байта,
// D-кэш write-through), шины Wishbone: iBus — только чтение, бёрсты по 8
// слов; dBus — чтение строк бёрстами + одиночные записи и некэшируемые
// обращения. Некэшируемая (IO) область ядра — адреса с битом 31 = 1.
//
// Карта адресов:
//   0x0000_0000  BRAM 32 КБ: 0x0000 загрузчик, 0x0100.. программа, стек сверху
//   0x8000_0000  GPIO -> led[3:0]
//   0x8000_0004  UART делитель   } simpleuart, как в arty35t-picorv32
//   0x8000_0008  UART данные     }
//   0x8000_000C  счётчик тактов (32 бит, только чтение) — у этого варианта
//                ядра CSR cycle/mcycle читаются как 0
//
// BRAM двухпортовая: порт A — iBus, порт B — dBus, поэтому выборка
// инструкций и данные не мешают друг другу. Ответ Wishbone — классический,
// ACK через такт после STB (2 такта на слово бёрста); это влияет только на
// промахи кэшей.
module vex_top #(
    parameter FIRMWARE_FILE = "firmware.hex"
) (
    input  wire       CLK100MHZ,
    input  wire       ck_rst,        // кнопка RESET платы, активна в 0
    output wire [3:0] led,
    output wire       uart_rxd_out,  // TX FPGA -> USB-UART
    input  wire       uart_txd_in    // RX FPGA <- USB-UART
);
    localparam integer MEM_WORDS = 8192;
    localparam integer AW = 13;

    wire clk = CLK100MHZ;

    // сброс: после конфигурации и по кнопке
    reg [7:0] rst_cnt = 8'h0;
    reg       rst_btn_q1 = 1'b1, rst_btn_q2 = 1'b1;
    always @(posedge clk) begin
        rst_btn_q1 <= ck_rst;
        rst_btn_q2 <= rst_btn_q1;
        if (!rst_btn_q2)          rst_cnt <= 8'h0;
        else if (rst_cnt != 8'hFF) rst_cnt <= rst_cnt + 1'b1;
    end
    wire reset = (rst_cnt != 8'hFF);

    // ---------------------------------------------------------------
    // Ядро
    // ---------------------------------------------------------------
    wire        i_cyc, i_stb, i_we;
    wire [29:0] i_adr;
    wire [31:0] i_dat_w;
    wire [3:0]  i_sel;
    wire [2:0]  i_cti;
    wire [1:0]  i_bte;
    reg         i_ack = 1'b0;
    wire [31:0] i_dat_r;

    wire        d_cyc, d_stb, d_we;
    wire [29:0] d_adr;
    wire [31:0] d_dat_w;
    wire [3:0]  d_sel;
    wire [2:0]  d_cti;
    wire [1:0]  d_bte;
    reg         d_ack = 1'b0;
    reg  [31:0] d_dat_r;

    VexRiscv u_cpu (
        .externalResetVector    (32'h0000_0000),
        .timerInterrupt         (1'b0),
        .softwareInterrupt      (1'b0),
        .externalInterruptArray (32'h0),
        .iBusWishbone_CYC      (i_cyc),
        .iBusWishbone_STB      (i_stb),
        .iBusWishbone_ACK      (i_ack),
        .iBusWishbone_WE       (i_we),
        .iBusWishbone_ADR      (i_adr),
        .iBusWishbone_DAT_MISO (i_dat_r),
        .iBusWishbone_DAT_MOSI (i_dat_w),
        .iBusWishbone_SEL      (i_sel),
        .iBusWishbone_ERR      (1'b0),
        .iBusWishbone_CTI      (i_cti),
        .iBusWishbone_BTE      (i_bte),
        .dBusWishbone_CYC      (d_cyc),
        .dBusWishbone_STB      (d_stb),
        .dBusWishbone_ACK      (d_ack),
        .dBusWishbone_WE       (d_we),
        .dBusWishbone_ADR      (d_adr),
        .dBusWishbone_DAT_MISO (d_dat_r),
        .dBusWishbone_DAT_MOSI (d_dat_w),
        .dBusWishbone_SEL      (d_sel),
        .dBusWishbone_ERR      (1'b0),
        .dBusWishbone_CTI      (d_cti),
        .dBusWishbone_BTE      (d_bte),
        .clk                   (clk),
        .reset                 (reset)
    );

    // ---------------------------------------------------------------
    // BRAM: порт A — iBus (чтение), порт B — dBus
    // ---------------------------------------------------------------
    reg [31:0] mem [0:MEM_WORDS-1];
    initial if (FIRMWARE_FILE != "") $readmemh(FIRMWARE_FILE, mem);

    reg [31:0] mem_qa, mem_qb;

    wire i_req = i_cyc && i_stb && !i_ack;
    always @(posedge clk) begin
        mem_qa <= mem[i_adr[AW-1:0]];
        i_ack  <= i_req && !reset;
    end
    assign i_dat_r = mem_qa;

    wire d_req   = d_cyc && d_stb && !d_ack;
    wire d_io    = d_adr[29];                 // байтовый адрес[31]
    wire d_ram   = !d_io;
    integer b;
    always @(posedge clk) begin
        if (d_req && d_ram && d_we)
            for (b = 0; b < 4; b = b + 1)
                if (d_sel[b]) mem[d_adr[AW-1:0]][b*8 +: 8] <= d_dat_w[b*8 +: 8];
        mem_qb <= mem[d_adr[AW-1:0]];
    end

    // ---------------------------------------------------------------
    // IO: GPIO и UART
    // ---------------------------------------------------------------
    wire [1:0] io_reg  = d_adr[1:0];           // 0 GPIO, 1 UART div, 2 UART data, 3 такты
    wire io_gpio = d_io && io_reg == 2'd0;
    wire io_div  = d_io && io_reg == 2'd1;
    wire io_dat  = d_io && io_reg == 2'd2;

    reg  [31:0] gpio_reg = 32'h0;
    reg  [31:0] cycle_cnt = 32'h0;
    always @(posedge clk) cycle_cnt <= cycle_cnt + 1'b1;
    assign led = gpio_reg[3:0];

    wire [31:0] uart_div_do, uart_dat_do;
    wire        uart_dat_wait;
    wire        uart_dat_we = d_req && io_dat &&  d_we && d_sel[0];
    wire        uart_dat_re = d_req && io_dat && !d_we;

    simpleuart #(.DEFAULT_DIV(868)) u_uart (       // 100 МГц / 115200
        .clk          (clk),
        .resetn       (!reset),
        .ser_tx       (uart_rxd_out),
        .ser_rx       (uart_txd_in),
        .reg_div_we   ((d_req && io_div && d_we) ? d_sel : 4'b0),
        .reg_div_di   (d_dat_w),
        .reg_div_do   (uart_div_do),
        .reg_dat_we   (uart_dat_we),
        .reg_dat_re   (uart_dat_re),
        .reg_dat_di   (d_dat_w),
        .reg_dat_do   (uart_dat_do),
        .reg_dat_wait (uart_dat_wait)
    );

    reg        d_from_io = 1'b0;
    reg [31:0] io_q      = 32'h0;
    always @(posedge clk) begin
        d_ack <= 1'b0;
        if (reset) begin
            gpio_reg <= 32'h0;
        end else if (d_req) begin
            d_from_io <= d_io;
            if (d_ram) begin
                d_ack <= 1'b1;
            end else begin
                case (io_reg)
                    2'd0: begin
                        if (d_we) for (b = 0; b < 4; b = b + 1)
                            if (d_sel[b]) gpio_reg[b*8 +: 8] <= d_dat_w[b*8 +: 8];
                        io_q  <= gpio_reg;
                        d_ack <= 1'b1;
                    end
                    2'd1: begin io_q <= uart_div_do; d_ack <= 1'b1; end
                    2'd2: if (!(uart_dat_we && uart_dat_wait)) begin
                              io_q  <= uart_dat_do;   // значение до снятия recv_buf_valid
                              d_ack <= 1'b1;
                          end
                    default: begin io_q <= cycle_cnt; d_ack <= 1'b1; end
                endcase
            end
        end
    end
    always @* d_dat_r = d_from_io ? io_q : mem_qb;

endmodule
