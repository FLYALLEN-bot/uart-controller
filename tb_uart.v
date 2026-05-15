`timescale 1ns / 1ps

module tb_uart;

    parameter CLK_FREQ = 50_000_000;
    parameter UART_BPS = 5_000_000;
    parameter BPS_CNT  = CLK_FREQ / UART_BPS;
    parameter FIFO_DEPTH = 16;

    reg        clk;
    reg        rst_n;
    reg  [7:0] ctrl;

    reg        tx_wr_en;
    reg  [7:0] tx_data;
    wire       tx_full;
    wire       tx_empty;

    wire       uart_serial;
    wire       tx_busy;

    reg        rx_rd_en;
    wire [7:0] rx_data;
    wire       rx_empty;
    wire       rx_full;
    wire [4:0] rx_level;
    wire       rx_done;
    wire       rx_err;
    wire       rx_int;

    // Parity error reporting
    wire [7:0]  rx_err_data;
    wire        rx_err_parity;
    wire [15:0] parity_err_cnt;
    reg         err_filter_bypass;

    // ---- DUT Instances ----
    uart_tx #(
        .CLK_FREQ  (CLK_FREQ),
        .UART_BPS  (UART_BPS),
        .FIFO_DEPTH(FIFO_DEPTH)
    ) u_uart_tx (
        .clk      (clk),
        .rst_n    (rst_n),
        .ctrl     (ctrl),
        .tx_wr_en (tx_wr_en),
        .tx_data  (tx_data),
        .tx_full  (tx_full),
        .tx_empty (tx_empty),
        .tx_pin   (uart_serial),
        .tx_busy  (tx_busy)
    );

    uart_rx #(
        .CLK_FREQ  (CLK_FREQ),
        .UART_BPS  (UART_BPS),
        .FIFO_DEPTH(FIFO_DEPTH),
        .INT_THRESH(1)
    ) u_uart_rx (
        .clk      (clk),
        .rst_n    (rst_n),
        .ctrl     (ctrl),
        .rx_pin   (uart_serial),
        .rx_rd_en (rx_rd_en),
        .rx_data  (rx_data),
        .rx_empty (rx_empty),
        .rx_full  (rx_full),
        .rx_level (rx_level),
        .rx_done  (rx_done),
        .rx_err   (rx_err),
        .rx_int   (rx_int),
        .rx_err_data    (rx_err_data),
        .rx_err_parity  (rx_err_parity),
        .parity_err_cnt (parity_err_cnt),
        .err_filter_bypass(err_filter_bypass)
    );

    // ---- Clock ----
    initial begin
        clk = 0;
        forever #10 clk = ~clk;
    end

    // ---- FSDB dump ----
    initial begin
        $fsdbDumpfile("tb_uart.fsdb");
        $fsdbDumpvars(0, tb_uart);
    end

    // ---- Timeout watchdog ----
    integer timeout;
    initial begin
        timeout = 0;
        forever begin
            #1000;
            timeout = timeout + 1;
        end
    end

    // ---- Random seed for reproducibility ----
    integer rand_seed;

    // ---- Helper: get data mask from ctrl ----
    function [7:0] get_data_mask;
        input [7:0] c;
        begin
            case (c[1:0])
                2'b00:   get_data_mask = 8'h07;  // 3-bit
                2'b01:   get_data_mask = 8'h1F;  // 5-bit
                default: get_data_mask = 8'hFF;  // 8-bit
            endcase
        end
    endfunction

    // ---- Helper: get data bit count from ctrl ----
    function [3:0] get_data_bits;
        input [7:0] c;
        begin
            case (c[1:0])
                2'b00:   get_data_bits = 4'd3;
                2'b01:   get_data_bits = 4'd5;
                default: get_data_bits = 4'd8;
            endcase
        end
    endfunction

    // ---- Tasks ----

    task tx_write;
        input [7:0] data;
        begin
            while (tx_full) @(posedge clk);
            tx_wr_en = 1'b1;
            tx_data = data;
            @(posedge clk);
            tx_wr_en = 1'b0;
        end
    endtask

    task tx_wait_done;
        integer t;
        begin
            t = timeout;
            while (!tx_empty || tx_busy) begin
                @(posedge clk);
                if (timeout > t + 200) begin
                    $display("TIMEOUT: tx_wait_done waited too long");
                    disable tx_wait_done;
                end
            end
        end
    endtask

    task rx_read_verify;
        input [7:0] expected;
        output      pass;
        reg [7:0]   rdata;
        integer     t;
        begin
            pass = 1'b0;
            t = timeout;
            while (!rx_int) begin
                @(posedge clk);
                if (timeout > t + 200) begin
                    $display("TIMEOUT: rx_int never asserted");
                    disable rx_read_verify;
                end
            end
            rdata = rx_data;
            rx_rd_en = 1'b1;
            @(posedge clk);
            rx_rd_en = 1'b0;
            if (rdata == expected) begin
                $display("  RX: 0x%02h PASS (expected 0x%02h)", rdata, expected);
                pass = 1'b1;
            end else begin
                $display("  RX: 0x%02h FAIL (expected 0x%02h)", rdata, expected);
            end
        end
    endtask

    // ---- Test Statistics ----
    integer total_tests;
    integer pass_count;
    integer fail_count;

    // =========================================================
    //  Test 1: Random single-byte with random config
    // =========================================================
    task test_random_single;
        integer i;
        integer num_tests;
        reg [7:0] rand_ctrl;
        reg [7:0] rand_data;
        reg [7:0] masked_data;
        reg       pass;
        begin
            num_tests = 20;
            $display("\n========================================");
            $display("  Test 1: Random Single Byte (%0d rounds)", num_tests);
            $display("========================================");

            for (i = 0; i < num_tests; i = i + 1) begin
                // Generate random valid ctrl:
                //   [1:0] = data bits (00=3, 01=5, 10=8)
                //   [2]   = stop bits (0=1, 1=2)
                //   [3]   = parity en
                //   [4]   = parity type
                //   [7:5] = reserved, keep 0
                rand_ctrl[1:0] = $urandom_range(0, 2);  // 0,1,2 -> 3/5/8 bits
                rand_ctrl[2]   = $urandom_range(0, 1);  // stop bits
                rand_ctrl[3]   = $urandom_range(0, 1);  // parity enable
                rand_ctrl[4]   = $urandom_range(0, 1);  // parity type
                rand_ctrl[7:5] = 3'b000;

                // Generate random data
                rand_data = $urandom & 8'hFF;

                // Mask data to match configured width
                masked_data = rand_data & get_data_mask(rand_ctrl);

                ctrl = rand_ctrl;
                repeat(2) @(posedge clk);

                $display("\n  [%0d] cfg=0x%02h (bits=%0d, stop=%0d, par=%0b/%0b) data=0x%02h -> masked=0x%02h",
                    i, rand_ctrl, get_data_bits(rand_ctrl),
                    rand_ctrl[2] ? 2 : 1, rand_ctrl[3], rand_ctrl[4],
                    rand_data, masked_data);

                tx_write(masked_data);
                tx_wait_done();
                repeat(10) @(posedge clk);

                rx_read_verify(masked_data, pass);
                total_tests = total_tests + 1;
                if (pass) pass_count = pass_count + 1;
                else      fail_count = fail_count + 1;
            end
        end
    endtask

    // =========================================================
    //  Test 2: Random burst (random count, random data)
    // =========================================================
    task test_random_burst;
        integer i, j;
        integer num_rounds;
        integer burst_count;
        reg [7:0] rand_ctrl;
        reg [7:0] rand_data;
        reg [7:0] masked_data;
        reg [7:0] exp_buf [0:FIFO_DEPTH-1];
        reg       pass;
        reg       all_pass;
        begin
            num_rounds = 10;
            $display("\n========================================");
            $display("  Test 2: Random Burst (%0d rounds)", num_rounds);
            $display("========================================");

            for (i = 0; i < num_rounds; i = i + 1) begin
                // Random config (8-bit mode only for burst to keep it simple)
                rand_ctrl[1:0] = 2'b10;  // 8 data bits
                rand_ctrl[2]   = $urandom_range(0, 1);
                rand_ctrl[3]   = $urandom_range(0, 1);
                rand_ctrl[4]   = $urandom_range(0, 1);
                rand_ctrl[7:5] = 3'b000;

                // Random burst count: 1 to FIFO_DEPTH
                burst_count = $urandom_range(1, FIFO_DEPTH);

                ctrl = rand_ctrl;
                repeat(2) @(posedge clk);

                $display("\n  Burst [%0d] cfg=0x%02h count=%0d", i, rand_ctrl, burst_count);

                // Generate and store expected data
                for (j = 0; j < burst_count; j = j + 1) begin
                    exp_buf[j] = $urandom & 8'hFF;
                end

                // Write all bytes to TX FIFO
                for (j = 0; j < burst_count; j = j + 1)
                    tx_write(exp_buf[j]);

                tx_wait_done();
                repeat(10) @(posedge clk);

                // Read and verify all bytes
                all_pass = 1'b1;
                for (j = 0; j < burst_count; j = j + 1) begin
                    rx_read_verify(exp_buf[j], pass);
                    total_tests = total_tests + 1;
                    if (pass) pass_count = pass_count + 1;
                    else begin
                        fail_count = fail_count + 1;
                        all_pass = 1'b0;
                    end
                end

                if (all_pass)
                    $display("  Burst %0d bytes: ALL PASS", burst_count);
                else
                    $display("  Burst %0d bytes: SOME FAIL", burst_count);
            end
        end
    endtask

    // =========================================================
    //  Test 3: Random multi-config stress (mixed configs)
    // =========================================================
    task test_random_mixed;
        integer i;
        integer num_tests;
        reg [7:0] rand_ctrl;
        reg [7:0] rand_data;
        reg [7:0] masked_data;
        reg       pass;
        begin
            num_tests = 15;
            $display("\n========================================");
            $display("  Test 3: Random Mixed Config Stress (%0d rounds)", num_tests);
            $display("========================================");

            for (i = 0; i < num_tests; i = i + 1) begin
                // Fully random config
                rand_ctrl = $urandom & 8'h1F;

                // Ensure data bits encoding is valid (00, 01, 10)
                if (rand_ctrl[1:0] == 2'b11) rand_ctrl[1:0] = 2'b10;

                rand_data = $urandom & 8'hFF;
                masked_data = rand_data & get_data_mask(rand_ctrl);

                ctrl = rand_ctrl;
                repeat(2) @(posedge clk);

                $display("\n  [%0d] cfg=0x%02h (bits=%0d, stop=%0d, par=%0b/%0b) data=0x%02h",
                    i, rand_ctrl, get_data_bits(rand_ctrl),
                    rand_ctrl[2] ? 2 : 1, rand_ctrl[3], rand_ctrl[4],
                    masked_data);

                tx_write(masked_data);
                tx_wait_done();
                repeat(10) @(posedge clk);

                rx_read_verify(masked_data, pass);
                total_tests = total_tests + 1;
                if (pass) pass_count = pass_count + 1;
                else      fail_count = fail_count + 1;
            end
        end
    endtask

    // =========================================================
    //  Test 4: Exhaustive config with random data
    // =========================================================
    task test_exhaustive_config;
        integer d, s, p, pt;
        integer i;
        reg [7:0] cfg;
        reg [7:0] data_val;
        reg [7:0] masked;
        reg       pass;
        begin
            $display("\n========================================");
            $display("  Test 4: Exhaustive Config x Random Data");
            $display("========================================");

            // Iterate all valid configs: 3 data modes x 2 stop x 2 parity x 2 patype = 24
            for (d = 0; d < 3; d = d + 1) begin
                for (s = 0; s < 2; s = s + 1) begin
                    for (p = 0; p < 2; p = p + 1) begin
                        for (pt = 0; pt < 2; pt = pt + 1) begin
                            cfg[1:0] = d[1:0];
                            cfg[2]   = s[0];
                            cfg[3]   = p[0];
                            cfg[4]   = pt[0];
                            cfg[7:5] = 3'b000;

                            // 3 random data per config
                            for (i = 0; i < 3; i = i + 1) begin
                                data_val = $urandom & 8'hFF;
                                masked = data_val & get_data_mask(cfg);

                                ctrl = cfg;
                                repeat(2) @(posedge clk);

                                $display("\n  cfg=0x%02h (bits=%0d stop=%0d par=%0b/%0b) data=0x%02h",
                                    cfg, get_data_bits(cfg), cfg[2]?2:1, cfg[3], cfg[4], masked);

                                tx_write(masked);
                                tx_wait_done();
                                repeat(10) @(posedge clk);

                                rx_read_verify(masked, pass);
                                total_tests = total_tests + 1;
                                if (pass) pass_count = pass_count + 1;
                                else      fail_count = fail_count + 1;
                            end
                        end
                    end
                end
            end
        end
    endtask

    // ---- Main Test ----
    initial begin
        rst_n    = 0;
        ctrl     = 8'h02;
        tx_wr_en = 0;
        tx_data  = 8'd0;
        rx_rd_en = 0;
        err_filter_bypass = 1'b0;

        total_tests = 0;
        pass_count  = 0;
        fail_count  = 0;

        #200;
        rst_n = 1;
        #100;

        $display("\n");
        $display("=============================================");
        $display("  UART Random Verification                  ");
        $display("=============================================");
        $display("CLK=%0d Hz, BPS=%0d, BPS_CNT=%0d", CLK_FREQ, UART_BPS, BPS_CNT);
        $display("FIFO_DEPTH=%0d", FIFO_DEPTH);

        // Run all test phases
        test_random_single;       // 20 random single-byte tests
        test_random_burst;        // 10 random burst tests
        test_random_mixed;        // 15 random mixed-config tests
        test_exhaustive_config;   // 24 configs x 3 data = 72 tests

        // ---- Summary ----
        $display("\n");
        $display("=============================================");
        $display("  Verification Summary                      ");
        $display("=============================================");
        $display("  Total Tests     : %0d", total_tests);
        $display("  Passed          : %0d", pass_count);
        $display("  Failed          : %0d", fail_count);
        $display("  Pass Rate       : %0d%%", (pass_count * 100) / total_tests);
        $display("  Parity Errors   : %0d", parity_err_cnt);
        $display("=============================================\n");

        if (fail_count == 0)
            $display("  >>> ALL TESTS PASSED <<<");
        else
            $display("  >>> SOME TESTS FAILED <<<");

        #500;
        $finish;
    end

endmodule
