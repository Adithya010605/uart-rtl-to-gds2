// uart_if.sv
// The interface groups every DUT pin in one place. The classes never touch
// the DUT directly: they get a "virtual" handle to this interface.
interface uart_if (input logic clk);

  // DUT inputs
  logic       rst;
  logic       enable_baud;
  logic [1:0] baud_sel;
  logic       tran_start;
  logic [7:0] trans_data;
  logic       rxd;

  // DUT outputs
  logic       txd;
  logic       tx_busy;
  logic [7:0] o_data;
  logic       o_data_valid;

  // One bit time in ns for the current baud rate (set by the driver).
  real bit_ns;

  // Number of assertion failures (incremented by uart_assertions).
  int  assert_fails = 0;

  // Clocking blocks avoid races between the testbench and the DUT:
  //  - inputs are sampled just BEFORE the clock edge (#1step), i.e. the same
  //    value the DUT flip-flops see on that edge
  //  - outputs are driven 1 ns AFTER the edge, so the DUT sees them cleanly
  //    on the next edge
  // txd and rxd are not in here on purpose: they are serial lines timed in
  // nanoseconds (bit times), not in clock cycles.
  clocking drv_cb @(posedge clk);
    default input #1step output #1;
    output tran_start, trans_data;
    input  tx_busy;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input o_data, o_data_valid;
  endclocking

endinterface
