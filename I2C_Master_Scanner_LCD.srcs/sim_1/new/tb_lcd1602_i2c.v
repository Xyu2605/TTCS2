
`timescale 1ns / 1ps

module tb_lcd1602_i2c;

    reg clk;
    reg rst;

    reg scan_done;
    reg [6:0] device_count;
    reg [6:0] last_found_addr;

    wire master_start;
    wire [6:0] master_addr;
    wire [7:0] tx_data;

    reg master_busy;
    reg master_done;
    reg master_ack;
    reg master_data_ack;

    integer transaction_count;
    reg [3:0] wait_count;

    // =====================================
    // CLOCK 100 MHz
    // =====================================

    initial clk = 0;
    always #5 clk = ~clk;

    // =====================================
    // LCD CONTROLLER
    // =====================================

    lcd1602_i2c #(
        .CLK_FREQ_HZ(100_000),
        .PCF8574_ADDR(7'h27),
        .USE_FOUND_ADDR(0)
    ) dut (

        .clk(clk),
        .rst(rst),

        .scan_done(scan_done),
        .device_count(device_count),
        .last_found_addr(last_found_addr),

        .master_start(master_start),
        .master_addr(master_addr),
        .tx_data(tx_data),

        .master_busy(master_busy),
        .master_done(master_done),
        .master_ack(master_ack),
        .master_data_ack(master_data_ack)

    );

    // =====================================
    // SIMULATE I2C MASTER RESPONSE
    // =====================================

    always @(posedge clk) begin

        if (rst) begin

            master_busy <= 0;
            master_done <= 0;

            master_ack <= 0;
            master_data_ack <= 0;

            wait_count <= 0;
            transaction_count <= 0;

        end

        else begin

            master_done <= 0;

            // Accept LCD request
            if (master_start && !master_busy) begin

                master_busy <= 1;
                wait_count <= 3;

                transaction_count <=
                    transaction_count + 1;

                if (master_addr != 7'h27) begin
                    $display("ERROR: Wrong LCD address!");
                end

                // Print transmitted PCF8574 byte
                if (transaction_count < 5 ||
                    transaction_count >= 131) begin

                    $display(
                        "I2C WRITE: ADDR=%h DATA=%h",
                        master_addr,
                        tx_data
                    );

                end

            end

            // Complete simulated transaction
            else if (master_busy) begin

                if (wait_count == 0) begin

                    master_busy <= 0;
                    master_done <= 1;

                    // Simulated slave ACK
                    master_ack <= 1;
                    master_data_ack <= 1;

                end

                else begin

                    wait_count <= wait_count - 1'b1;

                end

            end

        end

    end

    // =====================================
    // TEST SEQUENCE
    // =====================================

    initial begin

        rst = 1;

        scan_done = 0;

        device_count = 7'd3;
        last_found_addr = 7'h50;

        $display("--------------------------------");
        $display("LCD1602 I2C TEST START");
        $display("--------------------------------");

        repeat (10) @(posedge clk);

        rst = 0;

        repeat (10) @(posedge clk);

        // Scanner finishes
        scan_done = 1;

        @(posedge clk);
        scan_done = 0;

        // Wait for 136 PCF8574 writes
        wait(transaction_count == 136);

        wait(master_done == 1);

        repeat (5) @(posedge clk);

        $display("--------------------------------");
        $display("TOTAL I2C WRITES = %0d",
                 transaction_count);

        if (transaction_count == 136) begin

            $display("LCD TEST PASSED");

        end

        else begin

            $display("LCD TEST FAILED");

        end

        $display("--------------------------------");

        $finish;

    end

    // Simulation timeout
    initial begin

        #1000000;

        $display("ERROR: SIMULATION TIMEOUT");

        $finish;

    end

endmodule
