// uart_assertions.sv
// SystemVerilog Assertions (SVA). The scoreboard only checks the final byte;
// these check the protocol on every clock. They only look at the DUT pins,
// so they work on any version of the RTL.
module uart_assertions (uart_if vif);

  localparam real CLK_NS = 20.0;   // 50 MHz

  // Clocks since txd last changed level. Reset counts as a long idle time.
  int unsigned run_len;
  logic        txd_q;
  always @(posedge vif.clk) begin
    txd_q <= vif.txd;
    if (vif.rst)                 run_len <= 32'd1_000_000;
    else if (vif.txd !== txd_q)  run_len <= 1;
    else                         run_len <= run_len + 1;
  end

  // Shortest legal level on txd: a bit time, minus 1/8 for tick granularity.
  function automatic int unsigned min_bit_clks();
    return int'(vif.bit_ns / CLK_NS * 0.875);
  endfunction

  default clocking @(posedge vif.clk); endclocking
  default disable iff (vif.rst);

  // 1. When the transmitter is idle, the line must be high.
  A_IDLE_LINE_HIGH: assert property (!vif.tx_busy |-> vif.txd)
    else fail("txd is low while tx_busy = 0");

  // 2. A start request while idle must be accepted on the next clock.
  A_START_ACCEPTED: assert property (vif.tran_start && !vif.tx_busy |=> vif.tx_busy)
    else fail("tran_start while idle did not set tx_busy");

  // 3. A frame begins with the start bit: when tx_busy rises, txd is low.
  A_START_BIT_LOW: assert property ($rose(vif.tx_busy) |-> !vif.txd)
    else fail("frame did not begin with a start bit");

  // 4. A frame ends with the stop bit: txd is high in the last busy clock.
  A_STOP_BIT_HIGH: assert property ($fell(vif.tx_busy) |-> $past(vif.txd))
    else fail("frame did not end with a stop bit");

  // 5. Every level on txd lasts at least one bit time. A short pulse means
  //    the bit timing is wrong (for example a start bit that is cut short).
  A_BIT_WIDTH: assert property ($changed(vif.txd) |-> run_len >= min_bit_clks())
    else fail($sformatf("txd level lasted %0d clks, a bit is ~%0d clks",
                        run_len, int'(vif.bit_ns / CLK_NS)));

  // 6. o_data_valid is a single-clock pulse.
  A_VALID_ONE_CLK: assert property (vif.o_data_valid |=> !vif.o_data_valid)
    else fail("o_data_valid high for more than 1 clock");

  // 7. Outputs are never X or Z after reset.
  A_NO_X: assert property (!$isunknown({vif.txd, vif.tx_busy, vif.o_data_valid}))
    else fail("X/Z on an output");

  function void fail(string msg);
    vif.assert_fails++;
    $display("%t SVA  FAIL %s", $realtime, msg);
  endfunction

endmodule
