// Baud tick generator, 16x oversampling.
//
// Changes vs rtl/baud_rate_selector.v:
//  - Ticks at 16x the baud rate (was 1x). The transmitter and receiver count
//    16 ticks per bit, so the receiver can sample in the middle of each bit.
//  - Asynchronous reset, same as the transmitter and receiver (was sync).
//  - Overflow detected with a 25-bit carry instead of comparing with 2**24.
//
// M = round(16 * baud * 2^24 / 50 MHz)
//   9600 -> 51540    19200 -> 103079    38400 -> 206158    57600 -> 309238
module baud_sel_gen(input  [1:0]baud_sel,input clk,input rst,input enable_baud,output baud);

reg        baud_reg;
reg [23:0] accumulator;
reg [23:0] m;

always @(*) begin
    case(baud_sel)
        2'b00:   m = 24'd51540;
        2'b01:   m = 24'd103079;
        2'b10:   m = 24'd206158;
        2'b11:   m = 24'd309238;
        default: m = 24'd0;
    endcase
end

wire [24:0] sum = {1'b0, accumulator} + {1'b0, m};

always @(posedge clk or posedge rst) begin
    if (rst) begin
        accumulator <= 24'd0;
        baud_reg    <= 1'b0;
    end
    else if (enable_baud) begin
        accumulator <= sum[23:0];
        baud_reg    <= sum[24];      // carry out = one tick
    end
    else begin
        baud_reg    <= 1'b0;
    end
end

assign baud = baud_reg;

endmodule
