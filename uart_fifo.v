module uart_fifo #(
    parameter DEPTH = 16,
    parameter WIDTH = 8
)(
    input  wire             clk,
    input  wire             rst_n,
    // Write
    input  wire             wr_en,
    input  wire [WIDTH-1:0] wr_data,
    // Read
    input  wire             rd_en,
    output       [WIDTH-1:0] rd_data,
    // Flags
    output wire             full,
    output wire             empty,
    output reg  [4:0]       level    // 0 ~ DEPTH
);

    localparam ADDR_W = (DEPTH <= 2)  ? 1 :
                         (DEPTH <= 4)  ? 2 :
                         (DEPTH <= 8)  ? 3 :
                         (DEPTH <= 16) ? 4 : 5;

    reg [WIDTH-1:0] mem [0:DEPTH-1];
    reg [ADDR_W:0]  wr_ptr;   // extra bit for full/empty detection
    reg [ADDR_W:0]  rd_ptr;

    wire            wr_active;
    wire            rd_active;

    assign wr_active = wr_en && !full;
    assign rd_active = rd_en && !empty;

    assign empty = (wr_ptr == rd_ptr);
    assign full  = (wr_ptr[ADDR_W] != rd_ptr[ADDR_W]) && (wr_ptr[ADDR_W-1:0] == rd_ptr[ADDR_W-1:0]);

    // write
    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr <= 0;
            for (i = 0; i < DEPTH; i = i + 1) mem[i] <= 0;
        end else if (wr_active) begin
            mem[wr_ptr[ADDR_W-1:0]] <= wr_data;
            wr_ptr <= wr_ptr + 1;
        end
    end

    // combinational read data (avoids NBA race with consumer)
    assign rd_data = mem[rd_ptr[ADDR_W-1:0]];

    // read pointer
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_ptr <= 0;
        end else if (rd_active) begin
            rd_ptr <= rd_ptr + 1;
        end
    end

    // level
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            level <= 0;
        end else begin
            if (wr_active && !rd_active)
                level <= level + 1;
            else if (!wr_active && rd_active)
                level <= level - 1;
        end
    end

endmodule
