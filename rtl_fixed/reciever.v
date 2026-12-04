// UART receiver, 8N1, LSB first, 16x oversampling.
//
// Changes vs rtl/reciever.v:
//  - Samples every bit in its MIDDLE (16 ticks apart, starting half a bit
//    after the falling edge). The original sampled wherever the free-running
//    tick happened to land, often right at a bit edge, so a small baud
//    mismatch between sender and receiver gave wrong bytes.
//  - The start bit is checked again at its middle: a short glitch on an
//    idle line no longer starts a frame.
//  - After a bad (low) stop bit, waits for the line to go high before
//    looking for the next start bit. The original could take the low stop
//    bit as a new start bit and output a garbage byte.
//  - 2-flop synchronizer on rxd (it comes from outside, asynchronous to clk).
//  - The unused STATE_START_BIT of the original is now actually used.
module reciever(
    input  wire       clk,
    input  wire       rst,
    input  wire       rxd,
    input  wire       baud_tick,     // 16x tick, 1 clk wide
    output reg  [7:0] o_data,
    output reg        o_data_valid
);

    localparam [2:0] STATE_IDLE      = 3'd0;
    localparam [2:0] STATE_START_BIT = 3'd1;
    localparam [2:0] STATE_DATA_BITS = 3'd2;
    localparam [2:0] STATE_STOP_BIT  = 3'd3;
    localparam [2:0] STATE_WAIT_IDLE = 3'd4;

    reg [2:0] r_state;
    reg [3:0] r_tick_cnt;
    reg [2:0] r_bit_count;
    reg [7:0] r_data_buffer;
    reg       rxd_meta, rxd_sync;

    // 2-flop synchronizer, reset to the idle (high) line level
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            rxd_meta <= 1'b1;
            rxd_sync <= 1'b1;
        end else begin
            rxd_meta <= rxd;
            rxd_sync <= rxd_meta;
        end
    end

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            r_state       <= STATE_IDLE;
            r_tick_cnt    <= 4'd0;
            r_bit_count   <= 3'd0;
            r_data_buffer <= 8'd0;
            o_data        <= 8'd0;
            o_data_valid  <= 1'b0;
        end else begin
            o_data_valid <= 1'b0;

            case (r_state)
                STATE_IDLE: begin
                    if (baud_tick && !rxd_sync) begin
                        r_tick_cnt <= 4'd0;
                        r_state    <= STATE_START_BIT;
                    end
                end

                // Check the line again ~half a bit after the falling edge.
                STATE_START_BIT: begin
                    if (baud_tick) begin
                        if (r_tick_cnt == 4'd6) begin
                            r_tick_cnt  <= 4'd0;
                            r_bit_count <= 3'd0;
                            r_state     <= rxd_sync ? STATE_IDLE : STATE_DATA_BITS;
                        end else
                            r_tick_cnt <= r_tick_cnt + 4'd1;
                    end
                end

                // From the middle of the start bit, every 16 ticks is the
                // middle of the next bit.
                STATE_DATA_BITS: begin
                    if (baud_tick) begin
                        if (r_tick_cnt == 4'd15) begin
                            r_tick_cnt    <= 4'd0;
                            r_data_buffer <= {rxd_sync, r_data_buffer[7:1]};
                            if (r_bit_count == 3'd7)
                                r_state <= STATE_STOP_BIT;
                            else
                                r_bit_count <= r_bit_count + 3'd1;
                        end else
                            r_tick_cnt <= r_tick_cnt + 4'd1;
                    end
                end

                STATE_STOP_BIT: begin
                    if (baud_tick) begin
                        if (r_tick_cnt == 4'd15) begin
                            r_tick_cnt <= 4'd0;
                            if (rxd_sync) begin
                                o_data       <= r_data_buffer;
                                o_data_valid <= 1'b1;
                                r_state      <= STATE_IDLE;
                            end else
                                r_state      <= STATE_WAIT_IDLE;  // framing error: drop byte
                        end else
                            r_tick_cnt <= r_tick_cnt + 4'd1;
                    end
                end

                STATE_WAIT_IDLE: begin
                    if (rxd_sync) r_state <= STATE_IDLE;
                end

                default: r_state <= STATE_IDLE;
            endcase
        end
    end

endmodule
