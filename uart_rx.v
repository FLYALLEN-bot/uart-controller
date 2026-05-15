module uart_rx #(
    parameter CLK_FREQ   = 50_000_000,
    parameter UART_BPS   = 115200,
    parameter FIFO_DEPTH = 16,
    parameter INT_THRESH = 1         // interrupt when FIFO level >= this
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] ctrl,          // Control register
    input  wire       rx_pin,        // Serial input pin
    // RX FIFO read interface
    input  wire       rx_rd_en,      // Read from RX FIFO
    output wire [7:0] rx_data,       // FIFO read data output
    output wire       rx_empty,      // RX FIFO empty
    output wire       rx_full,       // RX FIFO full (overflow warning)
    output wire [4:0] rx_level,      // RX FIFO fill level
    // Status
    output reg        rx_done,       // Pulse: one byte received into FIFO
    output reg        rx_err,        // Parity or Framing error on last byte
    output wire       rx_int,        // Interrupt: FIFO has data to read
    // Parity error reporting & correction control
    output reg  [7:0] rx_err_data,   // Data captured on parity error
    output reg        rx_err_parity, // Expected parity bit on error
    output reg  [15:0] parity_err_cnt, // Cumulative parity error count
    input  wire       err_filter_bypass // 1=write all data to FIFO even on error
);

    localparam BPS_CNT = CLK_FREQ / UART_BPS;

    // --- RX FIFO Signals ---
    wire        fifo_wr_en;
    wire [7:0]  fifo_wr_data;
    wire [7:0]  fifo_rd_data;
    wire        fifo_full;
    wire        fifo_empty;

    // --- RX FIFO Instance ---
    uart_fifo #(
        .DEPTH(FIFO_DEPTH),
        .WIDTH(8)
    ) u_rx_fifo (
        .clk     (clk),
        .rst_n   (rst_n),
        .wr_en   (fifo_wr_en),
        .wr_data (fifo_wr_data),
        .rd_en   (rx_rd_en),
        .rd_data (fifo_rd_data),
        .full    (fifo_full),
        .empty   (fifo_empty),
        .level   (rx_level)
    );

    assign rx_data  = fifo_rd_data;
    assign rx_empty = fifo_empty;
    assign rx_full  = fifo_full;

    // --- Interrupt Generation ---
    // Level-sensitive: high while FIFO has data above threshold
    assign rx_int = (rx_level >= INT_THRESH);

    // --- Control Register Decoding ---
    wire [3:0] data_limit = (ctrl[1:0] == 2'b00) ? 4'd3 :
                            (ctrl[1:0] == 2'b01) ? 4'd5 : 4'd8;
    wire [1:0] stop_limit = ctrl[2] ? 2'd2 : 2'd1;
    wire       parity_en  = ctrl[3];
    wire       parity_type = ctrl[4];

    // --- Synchronization & Edge Detection ---
    reg rx_d0, rx_d1, rx_d2;
    wire rx_negedge;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_d0 <= 1'b1;
            rx_d1 <= 1'b1;
            rx_d2 <= 1'b1;
        end else begin
            rx_d0 <= rx_pin;
            rx_d1 <= rx_d0;
            rx_d2 <= rx_d1;
        end
    end

    assign rx_negedge = rx_d2 & ~rx_d1;

    // --- State Machine ---
    localparam S_IDLE   = 3'd0;
    localparam S_START  = 3'd1;
    localparam S_DATA   = 3'd2;
    localparam S_PARITY = 3'd3;
    localparam S_STOP   = 3'd4;

    reg [2:0]  state;
    reg [15:0] clk_cnt;
    reg [3:0]  bit_cnt;
    reg [7:0]  rx_reg;
    reg        parity_err_flag;

    // Parity Calculation
    reg  [7:0] data_mask;

    always @(*) begin
        case (data_limit)
            4'd3: data_mask = 8'b0000_0111;
            4'd5: data_mask = 8'b0001_1111;
            4'd8: data_mask = 8'b1111_1111;
            default: data_mask = 8'b1111_1111;
        endcase
    end

    wire [7:0] masked_rx_reg   = rx_reg & data_mask;
    wire       expected_parity = (parity_type == 1'b1) ? (^masked_rx_reg) : ~(^masked_rx_reg);

    // FIFO write: write valid frames; if err_filter_bypass, also write errored data
    assign fifo_wr_en   = rx_done && (!rx_err || err_filter_bypass);
    assign fifo_wr_data = rx_reg;

    // --- Main RX Logic ---
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state           <= S_IDLE;
            clk_cnt         <= 16'd0;
            bit_cnt         <= 4'd0;
            rx_reg          <= 8'd0;
            rx_done         <= 1'b0;
            rx_err          <= 1'b0;
            parity_err_flag <= 1'b0;
            rx_err_data     <= 8'd0;
            rx_err_parity   <= 1'b0;
            parity_err_cnt  <= 16'd0;
        end else begin
            rx_done <= 1'b0;
            rx_err  <= 1'b0;

            case (state)
                S_IDLE: begin
                    clk_cnt <= 16'd0;
                    bit_cnt <= 4'd0;
                    parity_err_flag <= 1'b0;
                    if (rx_negedge) begin
                        state <= S_START;
                    end
                end

                S_START: begin
                    if (clk_cnt < BPS_CNT - 1) begin
                        clk_cnt <= clk_cnt + 1'b1;
                        if (clk_cnt == BPS_CNT / 2) begin
                            if (rx_d2 != 1'b0) state <= S_IDLE;
                        end
                    end else begin
                        clk_cnt <= 16'd0;
                        state   <= S_DATA;
                    end
                end

                S_DATA: begin
                    if (clk_cnt < BPS_CNT - 1) begin
                        clk_cnt <= clk_cnt + 1'b1;
                        if (clk_cnt == BPS_CNT / 2) begin
                            rx_reg[bit_cnt] <= rx_d2;
                        end
                    end else begin
                        clk_cnt <= 16'd0;
                        if (bit_cnt < data_limit - 1) begin
                            bit_cnt <= bit_cnt + 1'b1;
                        end else begin
                            bit_cnt <= 4'd0;
                            state   <= parity_en ? S_PARITY : S_STOP;
                            rx_reg  <= rx_reg & data_mask;
                        end
                    end
                end

                S_PARITY: begin
                    if (clk_cnt < BPS_CNT - 1) begin
                        clk_cnt <= clk_cnt + 1'b1;
                        if (clk_cnt == BPS_CNT / 2) begin
                            if (rx_d2 != expected_parity) begin
                                parity_err_flag <= 1'b1;
                            end
                        end
                    end else begin
                        clk_cnt <= 16'd0;
                        state   <= S_STOP;
                        bit_cnt <= 4'd0;
                    end
                end

                S_STOP: begin
                    if (clk_cnt < BPS_CNT - 1) begin
                        clk_cnt <= clk_cnt + 1'b1;
                        if (clk_cnt == BPS_CNT / 2 && bit_cnt == 0) begin
                            if (rx_d2 != 1'b1) parity_err_flag <= 1'b1;
                        end
                    end else begin
                        clk_cnt <= 16'd0;
                        if (bit_cnt < stop_limit - 1) begin
                            bit_cnt <= bit_cnt + 1'b1;
                        end else begin
                            state   <= S_IDLE;
                            rx_done <= 1'b1;
                            if (parity_err_flag) begin
                                rx_err        <= 1'b1;
                                rx_err_data   <= rx_reg & data_mask;  // capture corrupted data
                                rx_err_parity <= expected_parity;      // what parity should have been
                                parity_err_cnt <= parity_err_cnt + 1'b1;
                            end
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
