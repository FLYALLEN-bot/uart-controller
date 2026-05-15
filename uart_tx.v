module uart_tx #(
    parameter CLK_FREQ  = 50_000_000,
    parameter UART_BPS  = 115200,
    parameter FIFO_DEPTH = 16
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] ctrl,          // Control register
    input  wire       tx_wr_en,      // Write to TX FIFO (pulse)
    input  wire [7:0] tx_data,       // Data to enqueue
    output wire       tx_full,       // TX FIFO full flag
    output wire       tx_empty,      // TX FIFO empty flag
    output reg        tx_pin,        // Serial output pin
    output reg        tx_busy        // Currently transmitting
);

    localparam BPS_CNT = CLK_FREQ / UART_BPS;

    // --- FIFO Signals ---
    wire        fifo_rd_en;
    wire [7:0]  fifo_rd_data;
    wire [4:0]  fifo_level;

    // --- TX FIFO Instance ---
    uart_fifo #(
        .DEPTH(FIFO_DEPTH),
        .WIDTH(8)
    ) u_tx_fifo (
        .clk     (clk),
        .rst_n   (rst_n),
        .wr_en   (tx_wr_en),
        .wr_data (tx_data),
        .rd_en   (fifo_rd_en),
        .rd_data (fifo_rd_data),
        .full    (tx_full),
        .empty   (tx_empty),
        .level   (fifo_level)
    );

    // --- Control Register Decoding ---
    wire [3:0] data_limit = (ctrl[1:0] == 2'b00) ? 4'd3 :
                            (ctrl[1:0] == 2'b01) ? 4'd5 : 4'd8;
    wire [1:0] stop_limit = ctrl[2] ? 2'd2 : 2'd1;
    wire       parity_en  = ctrl[3];
    wire       parity_type = ctrl[4];

    // --- Parity Calculation ---
    reg  [7:0] data_mask;
    wire [7:0] masked_data;
    wire       actual_parity;

    always @(*) begin
        case (data_limit)
            4'd3: data_mask = 8'b0000_0111;
            4'd5: data_mask = 8'b0001_1111;
            4'd8: data_mask = 8'b1111_1111;
            default: data_mask = 8'b1111_1111;
        endcase
    end

  

    // --- State Machine ---
    localparam S_IDLE   = 3'd0;
    localparam S_START  = 3'd1;
    localparam S_DATA   = 3'd2;
    localparam S_PARITY = 3'd3;
    localparam S_STOP   = 3'd4;

    reg [2:0]  state;
    reg [15:0] clk_cnt;
    reg [3:0]  bit_cnt;
    reg [7:0]  tx_reg;

    assign masked_data   = tx_reg & data_mask;
    assign actual_parity = (parity_type == 1'b1) ? (^masked_data) : ~(^masked_data);
    // fifo_rd_en: auto-dequeue when FSM starts a new byte
    assign fifo_rd_en = (state == S_IDLE) && !tx_empty;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state   <= S_IDLE;
            tx_pin  <= 1'b1;
            tx_busy <= 1'b0;
            clk_cnt <= 16'd0;
            bit_cnt <= 4'd0;
            tx_reg  <= 8'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    tx_pin  <= 1'b1;
                    tx_busy <= 1'b0;
                    clk_cnt <= 16'd0;
                    if (!tx_empty) begin
                        // fifo_rd_en strobes high; data appears on fifo_rd_data
                        // in the same cycle but we latch it next posedge.
                        // fifo_rd_en is combinatorial so we use it to gate transition
                        tx_reg  <= fifo_rd_data;
                        tx_busy <= 1'b1;
                        state   <= S_START;
                    end
                end

                S_START: begin
                    tx_pin <= 1'b0;
                    if (clk_cnt < BPS_CNT - 1) begin
                        clk_cnt <= clk_cnt + 1'b1;
                    end else begin
                        clk_cnt <= 16'd0;
                        state   <= S_DATA;
                        bit_cnt <= 4'd0;
                    end
                end

                S_DATA: begin
                    tx_pin <= tx_reg[bit_cnt];
                    if (clk_cnt < BPS_CNT - 1) begin
                        clk_cnt <= clk_cnt + 1'b1;
                    end else begin
                        clk_cnt <= 16'd0;
                        if (bit_cnt < data_limit - 1) begin
                            bit_cnt <= bit_cnt + 1'b1;
                        end else begin
                            bit_cnt <= 4'd0;
                            state   <= parity_en ? S_PARITY : S_STOP;
                        end
                    end
                end

                S_PARITY: begin
                    tx_pin <= actual_parity;
                    if (clk_cnt < BPS_CNT - 1) begin
                        clk_cnt <= clk_cnt + 1'b1;
                    end else begin
                        clk_cnt <= 16'd0;
                        state   <= S_STOP;
                        bit_cnt <= 4'd0;
                    end
                end

                S_STOP: begin
                    tx_pin <= 1'b1;
                    if (clk_cnt < BPS_CNT - 1) begin
                        clk_cnt <= clk_cnt + 1'b1;
                    end else begin
                        clk_cnt <= 16'd0;
                        if (bit_cnt < stop_limit - 1) begin
                            bit_cnt <= bit_cnt + 1'b1;
                        end else begin
                            // Back to IDLE, auto-start next byte if FIFO not empty
                            state   <= S_IDLE;
                            tx_busy <= 1'b0;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
