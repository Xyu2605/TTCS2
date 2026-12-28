`timescale 1ns / 1ps

module uart_logger #(
    parameter integer CLK_FREQ_HZ = 100_000_000,
    parameter integer REPEAT_SEC  = 2
)(
    input  wire       clk,
    input  wire       rst,

    // Events from scanner
    input  wire       scan_start,
    input  wire       found_valid,
    input  wire [6:0] found_addr,
    input  wire       scan_done,
    input  wire [6:0] device_count,

    // Events from LCD controller
    input  wire       lcd_done,
    input  wire       lcd_error,
    input  wire [5:0] lcd_err_index,
    input  wire       lcd_err_addr_ack,
    input  wire       lcd_err_data_ack,

    // Interface to uart_tx
    output reg        tx_start,
    output reg  [7:0] tx_data,
    input  wire       tx_busy
);

    // Message IDs
    localparam [2:0] MSG_NONE    = 3'd0;
    localparam [2:0] MSG_START   = 3'd1; // "I2C SCAN START\r\n" (16)
    localparam [2:0] MSG_FOUND   = 3'd2; // "FOUND: 0xXX\r\n"    (13)
    localparam [2:0] MSG_DONE    = 3'd3; // "DONE N=XXX LAST=XX\r\n" (20)
    localparam [2:0] MSG_LCD_OK  = 3'd4; // "LCD OK\r\n"         (8)
    localparam [2:0] MSG_LCD_ERR = 3'd5; // "LCD ERR XX A\r\n"   (14)

    // Sender FSM
    localparam [1:0] ST_IDLE      = 2'd0;
    localparam [1:0] ST_SEND      = 2'd1;
    localparam [1:0] ST_WAIT_BUSY = 2'd2;
    localparam [1:0] ST_WAIT_FREE = 2'd3;

    reg [1:0] state;
    reg [2:0] cur_msg;
    reg [4:0] char_idx;

    // 16-entry FIFO for found I2C addresses
    reg [6:0] addr_fifo [0:15];
    reg [3:0] fifo_wr_ptr;
    reg [3:0] fifo_rd_ptr;
    reg [4:0] fifo_count;

    wire fifo_empty = (fifo_count == 5'd0);
    wire fifo_full  = (fifo_count == 5'd16);

    reg [6:0] cur_addr;

    // Pending event flags
    reg       ev_start;
    reg       ev_done;
    reg       ev_lcd_ok;
    reg       ev_lcd_err;

    // Periodic re-send timer so terminal always sees status after opening COM port
    localparam integer REPEAT_CYCLES = CLK_FREQ_HZ * REPEAT_SEC;
    reg [27:0] rep_cnt;
    reg        scan_done_seen;

    // Ensure lcd_done / lcd_error logged only once per level assertion
    reg       lcd_done_seen;
    reg       lcd_err_seen;

    // Snapshot data for DONE and LCD ERR messages
    reg [6:0] done_count_latched;
    reg [6:0] done_last_latched;
    reg [5:0] err_idx_latched;
    reg       err_addr_ack_latched;

    function [7:0] hex_ascii;
        input [3:0] val;
        begin
            if (val < 4'd10)
                hex_ascii = 8'h30 + val;
            else
                hex_ascii = 8'h41 + (val - 4'd10);
        end
    endfunction

    reg [4:0] msg_len;
    reg [7:0] msg_char;

    always @(*) begin
        msg_len  = 5'd0;
        msg_char = 8'h20;

        case (cur_msg)
            // "I2C SCAN START\r\n"
            MSG_START: begin
                msg_len = 5'd16;
                case (char_idx)
                    5'd0:  msg_char = "I";
                    5'd1:  msg_char = "2";
                    5'd2:  msg_char = "C";
                    5'd3:  msg_char = " ";
                    5'd4:  msg_char = "S";
                    5'd5:  msg_char = "C";
                    5'd6:  msg_char = "A";
                    5'd7:  msg_char = "N";
                    5'd8:  msg_char = " ";
                    5'd9:  msg_char = "S";
                    5'd10: msg_char = "T";
                    5'd11: msg_char = "A";
                    5'd12: msg_char = "R";
                    5'd13: msg_char = "T";
                    5'd14: msg_char = 8'h0D;
                    5'd15: msg_char = 8'h0A;
                    default: msg_char = " ";
                endcase
            end

            // "FOUND: 0xXX\r\n"
            MSG_FOUND: begin
                msg_len = 5'd13;
                case (char_idx)
                    5'd0:  msg_char = "F";
                    5'd1:  msg_char = "O";
                    5'd2:  msg_char = "U";
                    5'd3:  msg_char = "N";
                    5'd4:  msg_char = "D";
                    5'd5:  msg_char = ":";
                    5'd6:  msg_char = " ";
                    5'd7:  msg_char = "0";
                    5'd8:  msg_char = "x";
                    5'd9:  msg_char = hex_ascii({1'b0, cur_addr[6:4]});
                    5'd10: msg_char = hex_ascii(cur_addr[3:0]);
                    5'd11: msg_char = 8'h0D;
                    5'd12: msg_char = 8'h0A;
                    default: msg_char = " ";
                endcase
            end

            // "DONE N=XXX LAST=XX\r\n"
            MSG_DONE: begin
                msg_len = 5'd20;
                case (char_idx)
                    5'd0:  msg_char = "D";
                    5'd1:  msg_char = "O";
                    5'd2:  msg_char = "N";
                    5'd3:  msg_char = "E";
                    5'd4:  msg_char = " ";
                    5'd5:  msg_char = "N";
                    5'd6:  msg_char = "=";
                    5'd7:  msg_char = 8'h30 + (done_count_latched / 100);
                    5'd8:  msg_char = 8'h30 + ((done_count_latched / 10) % 10);
                    5'd9:  msg_char = 8'h30 + (done_count_latched % 10);
                    5'd10: msg_char = " ";
                    5'd11: msg_char = "L";
                    5'd12: msg_char = "A";
                    5'd13: msg_char = "S";
                    5'd14: msg_char = "T";
                    5'd15: msg_char = "=";
                    5'd16: msg_char = hex_ascii({1'b0, done_last_latched[6:4]});
                    5'd17: msg_char = hex_ascii(done_last_latched[3:0]);
                    5'd18: msg_char = 8'h0D;
                    5'd19: msg_char = 8'h0A;
                    default: msg_char = " ";
                endcase
            end

            // "LCD OK\r\n"
            MSG_LCD_OK: begin
                msg_len = 5'd8;
                case (char_idx)
                    5'd0: msg_char = "L";
                    5'd1: msg_char = "C";
                    5'd2: msg_char = "D";
                    5'd3: msg_char = " ";
                    5'd4: msg_char = "O";
                    5'd5: msg_char = "K";
                    5'd6: msg_char = 8'h0D;
                    5'd7: msg_char = 8'h0A;
                    default: msg_char = " ";
                endcase
            end

            // "LCD ERR XX A\r\n" (A = Address NACK, D = Data NACK)
            MSG_LCD_ERR: begin
                msg_len = 5'd14;
                case (char_idx)
                    5'd0:  msg_char = "L";
                    5'd1:  msg_char = "C";
                    5'd2:  msg_char = "D";
                    5'd3:  msg_char = " ";
                    5'd4:  msg_char = "E";
                    5'd5:  msg_char = "R";
                    5'd6:  msg_char = "R";
                    5'd7:  msg_char = " ";
                    5'd8:  msg_char = hex_ascii({2'b00, err_idx_latched[5:4]});
                    5'd9:  msg_char = hex_ascii(err_idx_latched[3:0]);
                    5'd10: msg_char = " ";
                    5'd11: msg_char = err_addr_ack_latched ? "D" : "A";
                    5'd12: msg_char = 8'h0D;
                    5'd13: msg_char = 8'h0A;
                    default: msg_char = " ";
                endcase
            end

            default: begin
                msg_len  = 5'd0;
                msg_char = " ";
            end
        endcase
    end

    wire fifo_push = found_valid && !fifo_full;
    wire fifo_pop  = (state == ST_IDLE) && !ev_start && !fifo_empty;

    always @(posedge clk) begin
        if (rst) begin
            state                <= ST_IDLE;
            cur_msg              <= MSG_NONE;
            char_idx             <= 5'd0;
            tx_start             <= 1'b0;
            tx_data              <= 8'd0;

            fifo_wr_ptr          <= 4'd0;
            fifo_rd_ptr          <= 4'd0;
            fifo_count           <= 5'd0;
            cur_addr             <= 7'd0;

            ev_start             <= 1'b0;
            ev_done              <= 1'b0;
            ev_lcd_ok            <= 1'b0;
            ev_lcd_err           <= 1'b0;
            scan_done_seen       <= 1'b0;
            rep_cnt              <= 28'd0;
            lcd_done_seen        <= 1'b0;
            lcd_err_seen         <= 1'b0;

            done_count_latched   <= 7'd0;
            done_last_latched    <= 7'd0;
            err_idx_latched      <= 6'd0;
            err_addr_ack_latched <= 1'b0;
        end
        else begin
            tx_start <= 1'b0;

            // Capture incoming events
            if (scan_start)
                ev_start <= 1'b1;

            if (fifo_push) begin
                addr_fifo[fifo_wr_ptr] <= found_addr;
                fifo_wr_ptr            <= fifo_wr_ptr + 1'b1;
            end

            if (scan_done) begin
                ev_done            <= 1'b1;
                scan_done_seen     <= 1'b1;
                rep_cnt            <= 28'd0;
                done_count_latched <= device_count;
                done_last_latched  <= found_addr;
            end
            else if (scan_done_seen) begin
                if (rep_cnt == REPEAT_CYCLES - 1) begin
                    rep_cnt <= 28'd0;
                    ev_done <= 1'b1;
                    if (lcd_done_seen)
                        ev_lcd_ok <= 1'b1;
                    else if (lcd_err_seen)
                        ev_lcd_err <= 1'b1;
                end
                else begin
                    rep_cnt <= rep_cnt + 1'b1;
                end
            end

            if (lcd_done && !lcd_done_seen) begin
                ev_lcd_ok     <= 1'b1;
                lcd_done_seen <= 1'b1;
            end

            if (lcd_error && !lcd_err_seen) begin
                ev_lcd_err           <= 1'b1;
                lcd_err_seen         <= 1'b1;
                err_idx_latched      <= lcd_err_index;
                err_addr_ack_latched <= lcd_err_addr_ack;
            end

            // Sender FSM
            case (state)
                ST_IDLE: begin
                    char_idx <= 5'd0;
                    if (ev_start) begin
                        ev_start <= 1'b0;
                        cur_msg  <= MSG_START;
                        state    <= ST_SEND;
                    end
                    else if (!fifo_empty) begin
                        cur_addr    <= addr_fifo[fifo_rd_ptr];
                        fifo_rd_ptr <= fifo_rd_ptr + 1'b1;
                        cur_msg     <= MSG_FOUND;
                        state       <= ST_SEND;
                    end
                    else if (ev_done) begin
                        ev_done <= 1'b0;
                        cur_msg <= MSG_DONE;
                        state   <= ST_SEND;
                    end
                    else if (ev_lcd_ok) begin
                        ev_lcd_ok <= 1'b0;
                        cur_msg   <= MSG_LCD_OK;
                        state     <= ST_SEND;
                    end
                    else if (ev_lcd_err) begin
                        ev_lcd_err <= 1'b0;
                        cur_msg    <= MSG_LCD_ERR;
                        state      <= ST_SEND;
                    end
                end

                ST_SEND: begin
                    if (!tx_busy) begin
                        tx_data  <= msg_char;
                        tx_start <= 1'b1;
                        state    <= ST_WAIT_BUSY;
                    end
                end

                ST_WAIT_BUSY: begin
                    if (tx_busy) begin
                        state <= ST_WAIT_FREE;
                    end
                end

                ST_WAIT_FREE: begin
                    if (!tx_busy) begin
                        if (char_idx + 1'b1 >= msg_len) begin
                            char_idx <= 5'd0;
                            cur_msg  <= MSG_NONE;
                            state    <= ST_IDLE;
                        end
                        else begin
                            char_idx <= char_idx + 1'b1;
                            state    <= ST_SEND;
                        end
                    end
                end

                default: begin
                    state <= ST_IDLE;
                end
            endcase

            // Update FIFO count safely even on simultaneous push & pop
            case ({fifo_push, fifo_pop})
                2'b10:   fifo_count <= fifo_count + 1'b1;
                2'b01:   fifo_count <= fifo_count - 1'b1;
                default: fifo_count <= fifo_count;
            endcase
        end
    end

endmodule
