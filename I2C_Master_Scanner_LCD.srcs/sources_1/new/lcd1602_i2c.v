
`timescale 1ns / 1ps

module lcd1602_i2c #(
    parameter integer CLK_FREQ_HZ = 100_000_000,
    parameter [6:0] PCF8574_ADDR = 7'h27,
    parameter integer USE_FOUND_ADDR = 1
)(
    input  wire       clk,
    input  wire       rst,

    // Scanner status
    input  wire       scan_done,
    input  wire [6:0] device_count,
    input  wire [6:0] last_found_addr,

    // Interface to shared I2C Master
    output reg        master_start,
    output wire [6:0] master_addr,
    output reg  [7:0] tx_data,

    input  wire       master_busy,
    input  wire       master_done,
    input  wire       master_ack,
    input  wire       master_data_ack,

    // Status outputs for logging
    output reg        lcd_done,
    output reg        lcd_error,
    output reg  [5:0] lcd_err_index,
    output reg        lcd_err_addr_ack,
    output reg        lcd_err_data_ack
);

    assign master_addr =
        (USE_FOUND_ADDR && (device_count != 7'd0))
        ? last_found_addr
        : PCF8574_ADDR;

    // =====================================
    // DELAY PARAMETERS
    // =====================================

    localparam [31:0] POWER_ON_DELAY =
        CLK_FREQ_HZ / 50;       // 20 ms

    localparam [31:0] INIT_LONG_DELAY =
        CLK_FREQ_HZ / 200;      // 5 ms

    localparam [31:0] INIT_SHORT_DELAY =
        CLK_FREQ_HZ / 5000;     // 200 us

    localparam [31:0] CLEAR_DELAY =
        CLK_FREQ_HZ / 500;      // 2 ms


    // =====================================
    // FSM STATES
    // =====================================

    localparam ST_WAIT_SCAN   = 3'd0;
    localparam ST_DELAY       = 3'd1;
    localparam ST_PREPARE     = 3'd2;
    localparam ST_WAIT_ACCEPT = 3'd3;
    localparam ST_WAIT_DONE   = 3'd4;
    localparam ST_DONE        = 3'd5;
    localparam ST_ERROR       = 3'd6;

    reg [2:0] state;

    reg [5:0] operation_index;
    reg [2:0] operation_step;

    reg [31:0] delay_counter;
    reg [31:0] delay_target;


    // =====================================
    // LCD OPERATION DATA
    // =====================================

    reg [7:0] operation_byte;
    reg       operation_rs;
    reg       operation_single;

    reg [31:0] operation_delay;


    // Convert hexadecimal digit to ASCII
    function [7:0] hex_ascii;
        input [3:0] value;
        begin
            if (value < 4'd10)
                hex_ascii = 8'h30 + value;
            else
                hex_ascii = 8'h41 + (value - 4'd10);
        end
    endfunction


    // =====================================
    // OPERATION TABLE
    // =====================================

    always @(*) begin

        operation_byte   = 8'h00;
        operation_rs     = 1'b0;
        operation_single = 1'b0;
        operation_delay  = 32'd0;

        case (operation_index)

            // LCD 4-bit initialization
            6'd0, 6'd1, 6'd2: begin
                operation_byte   = 8'h03;
                operation_single = 1'b1;
            end

            6'd3: begin
                operation_byte   = 8'h02;
                operation_single = 1'b1;
            end

            // LCD commands
            6'd4: operation_byte = 8'h28;
            6'd5: operation_byte = 8'h0C;
            6'd6: operation_byte = 8'h06;
            6'd7: operation_byte = 8'h01;
            6'd8: operation_byte = 8'h80;

            // First LCD line: I2C SCAN DONE
            6'd9:  begin operation_byte = 8'h49; operation_rs = 1'b1; end
            6'd10: begin operation_byte = 8'h32; operation_rs = 1'b1; end
            6'd11: begin operation_byte = 8'h43; operation_rs = 1'b1; end
            6'd12: begin operation_byte = 8'h20; operation_rs = 1'b1; end
            6'd13: begin operation_byte = 8'h53; operation_rs = 1'b1; end
            6'd14: begin operation_byte = 8'h43; operation_rs = 1'b1; end
            6'd15: begin operation_byte = 8'h41; operation_rs = 1'b1; end
            6'd16: begin operation_byte = 8'h4E; operation_rs = 1'b1; end
            6'd17: begin operation_byte = 8'h20; operation_rs = 1'b1; end
            6'd18: begin operation_byte = 8'h44; operation_rs = 1'b1; end
            6'd19: begin operation_byte = 8'h4F; operation_rs = 1'b1; end
            6'd20: begin operation_byte = 8'h4E; operation_rs = 1'b1; end
            6'd21: begin operation_byte = 8'h45; operation_rs = 1'b1; end

            // Move cursor to second line
            6'd22: operation_byte = 8'hC0;

            // Second LCD line: N=xxx LAST=xx
            6'd23: begin operation_byte = 8'h4E; operation_rs = 1'b1; end
            6'd24: begin operation_byte = 8'h3D; operation_rs = 1'b1; end

            6'd25: begin
                operation_byte = 8'h30 + (device_count / 100);
                operation_rs = 1'b1;
            end

            6'd26: begin
                operation_byte = 8'h30 + ((device_count / 10) % 10);
                operation_rs = 1'b1;
            end

            6'd27: begin
                operation_byte = 8'h30 + (device_count % 10);
                operation_rs = 1'b1;
            end

            6'd28: begin operation_byte = 8'h20; operation_rs = 1'b1; end
            6'd29: begin operation_byte = 8'h4C; operation_rs = 1'b1; end
            6'd30: begin operation_byte = 8'h41; operation_rs = 1'b1; end
            6'd31: begin operation_byte = 8'h53; operation_rs = 1'b1; end
            6'd32: begin operation_byte = 8'h54; operation_rs = 1'b1; end
            6'd33: begin operation_byte = 8'h3D; operation_rs = 1'b1; end

            6'd34: begin
                operation_byte = hex_ascii({1'b0, last_found_addr[6:4]});
                operation_rs = 1'b1;
            end

            6'd35: begin
                operation_byte = hex_ascii(last_found_addr[3:0]);
                operation_rs = 1'b1;
            end

            default: begin
                operation_byte = 8'h20;
            end

        endcase

        // Delay after initialization operations
        case (operation_index)
            6'd0: operation_delay = INIT_LONG_DELAY;
            6'd1, 6'd2, 6'd3:
                 operation_delay = INIT_SHORT_DELAY;
            6'd7: operation_delay = CLEAR_DELAY;
            default: operation_delay = 32'd0;
        endcase

    end


    // =====================================
    // PCF8574 DATA GENERATION
    //
    // P7..P4 = LCD D7..D4
    // P3     = Backlight
    // P2     = Enable
    // P1     = Read/Write
    // P0     = Register Select
    // =====================================

    wire [3:0] lcd_nibble;

    assign lcd_nibble =
        operation_single
        ? operation_byte[3:0]
        : (operation_step < 2
           ? operation_byte[7:4]
           : operation_byte[3:0]);

    wire lcd_enable = ~operation_step[0];

    wire [7:0] pcf_data = {
        lcd_nibble,
        1'b1,          // Backlight ON
        lcd_enable,
        1'b0,          // RW = Write
        operation_rs
    };

    wire operation_last_step =
        operation_single
        ? (operation_step == 3'd1)
        : (operation_step == 3'd3);


    // =====================================
    // MAIN LCD CONTROLLER FSM
    // =====================================

    always @(posedge clk) begin

        if (rst) begin

            state           <= ST_WAIT_SCAN;

            operation_index <= 0;
            operation_step  <= 0;

            delay_counter   <= 0;
            delay_target    <= 0;

            master_start    <= 0;
            tx_data         <= 0;

            lcd_done         <= 1'b0;
            lcd_error        <= 1'b0;
            lcd_err_index    <= 6'd0;
            lcd_err_addr_ack <= 1'b0;
            lcd_err_data_ack <= 1'b0;

        end

        else begin

            case (state)

                // Wait until scanner finishes
                ST_WAIT_SCAN: begin

                    master_start <= 0;

                    if (scan_done) begin

                        operation_index <= 0;
                        operation_step  <= 0;

                        delay_counter <= 0;
                        delay_target  <= POWER_ON_DELAY;

                        state <= ST_DELAY;

                    end

                end


                // Power-on and LCD command delays
                ST_DELAY: begin

                    if (delay_counter >= delay_target - 1'b1) begin

                        delay_counter <= 0;
                        delay_target  <= 0;

                        state <= ST_PREPARE;

                    end

                    else begin

                        delay_counter <= delay_counter + 1'b1;

                    end

                end


                // Prepare one PCF8574 byte transaction
                ST_PREPARE: begin

                    tx_data      <= pcf_data;
                    master_start <= 1'b1;

                    state <= ST_WAIT_ACCEPT;

                end


                // Wait for I2C Master to accept request
                ST_WAIT_ACCEPT: begin

                    if (master_busy) begin

                        master_start <= 1'b0;

                        state <= ST_WAIT_DONE;

                    end

                end


                // Wait for I2C transaction completion
                ST_WAIT_DONE: begin

                    if (master_done) begin

                        master_start <= 1'b0;

                        // Check address ACK and data ACK
                        if (!master_ack || !master_data_ack) begin

                            lcd_error        <= 1'b1;
                            lcd_err_index    <= operation_index;
                            lcd_err_addr_ack <= master_ack;
                            lcd_err_data_ack <= master_data_ack;

                            state <= ST_ERROR;

                        end

                        else if (operation_last_step) begin

                            operation_step <= 0;

                            if (operation_index == 6'd35) begin

                                lcd_done <= 1'b1;
                                state <= ST_DONE;

                            end

                            else begin

                                operation_index <= operation_index + 1'b1;

                                if (operation_delay != 0) begin

                                    delay_counter <= 0;
                                    delay_target  <= operation_delay;

                                    state <= ST_DELAY;

                                end

                                else begin

                                    state <= ST_PREPARE;

                                end

                            end

                        end

                        else begin

                            operation_step <= operation_step + 1'b1;

                            state <= ST_PREPARE;

                        end

                    end

                end


                ST_DONE: begin
                    master_start <= 0;
                end


                ST_ERROR: begin
                    master_start <= 0;
                end


                default: begin
                    state <= ST_WAIT_SCAN;
                    master_start <= 0;
                end

            endcase

        end

    end

endmodule
