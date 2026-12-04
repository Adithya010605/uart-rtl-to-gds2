// UART transmitter, 8N1, LSB first, driven by a 16x baud tick.
//
// Changes vs rtl/transmitter.v:
//  - Every bit, including the start bit, lasts 16 ticks = 1 bit time. In the
//    original, the start bit ended on the NEXT tick after tran_start, so it
//    could be anywhere from 1 clock to 1 bit long and every later bit came
//    early (a real receiver then reads wrong data).
//  - txd comes straight from a flip-flop, so the pin cannot glitch (it was
//    decoded combinationally from the state and counter).
//  - The byte is shifted out of tx_buffer instead of indexed by counter.
module transmitter(
    input           clk,
    input           rst,
    input   [7:0]   trans_data,
    input           tran_start,
    input           baud,        // 16x tick, 1 clk wide
    output  reg     txd,
    output          tx_busy
);

  localparam [1:0] IDLE  = 2'd0,
                   START = 2'd1,
                   DATA  = 2'd2,
                   STOP  = 2'd3;

  reg [1:0] state;
  reg [3:0] tick_cnt;   // 0..15 ticks inside one bit
  reg [2:0] counter;    // which data bit, 0..7
  reg [7:0] tx_buffer;

  assign tx_busy = (state != IDLE);

  always @(posedge clk or posedge rst) begin
    if (rst) begin
      state     <= IDLE;
      tick_cnt  <= 4'd0;
      counter   <= 3'd0;
      tx_buffer <= 8'd0;
      txd       <= 1'b1;
    end else begin
      case (state)
        IDLE: begin
          txd <= 1'b1;
          if (tran_start) begin
            tx_buffer <= trans_data;
            tick_cnt  <= 4'd0;
            txd       <= 1'b0;            // start bit begins now
            state     <= START;
          end
        end

        START: begin
          if (baud) begin
            if (tick_cnt == 4'd15) begin
              tick_cnt  <= 4'd0;
              counter   <= 3'd0;
              txd       <= tx_buffer[0];  // D0
              tx_buffer <= {1'b0, tx_buffer[7:1]};
              state     <= DATA;
            end else
              tick_cnt <= tick_cnt + 4'd1;
          end
        end

        DATA: begin
          if (baud) begin
            if (tick_cnt == 4'd15) begin
              tick_cnt <= 4'd0;
              if (counter == 3'd7) begin
                txd   <= 1'b1;            // stop bit
                state <= STOP;
              end else begin
                counter   <= counter + 3'd1;
                txd       <= tx_buffer[0];
                tx_buffer <= {1'b0, tx_buffer[7:1]};
              end
            end else
              tick_cnt <= tick_cnt + 4'd1;
          end
        end

        STOP: begin
          if (baud) begin
            if (tick_cnt == 4'd15) begin
              tick_cnt <= 4'd0;
              state    <= IDLE;
            end else
              tick_cnt <= tick_cnt + 4'd1;
          end
        end
      endcase
    end
  end

endmodule
