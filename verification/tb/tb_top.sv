// tb_top.sv
// Top module: clock, interface, DUT, assertions, and test selection.
// The class files are included here in dependency order (a class must be
// declared before it is used). uart_coverage comes after uart_generator
// because Verilator stops finding `mailbox` if a covergroup comes first.
`timescale 1ns/1ps

`include "uart_transaction.sv"
`include "uart_generator.sv"
`include "uart_coverage.sv"
`include "uart_driver.sv"
`include "uart_monitor.sv"
`include "uart_scoreboard.sv"
`include "uart_env.sv"
`include "uart_test.sv"

module tb_top;

  logic clk = 0;
  always #10 clk = ~clk;          // 50 MHz (the baud M values assume this)

  uart_if vif (clk);

  uart dut (
    .clk          (clk),
    .rst          (vif.rst),
    .baud_sel     (vif.baud_sel),
    .tran_start   (vif.tran_start),
    .enable_baud  (vif.enable_baud),
    .trans_data   (vif.trans_data),
    .rxd          (vif.rxd),
    .txd          (vif.txd),
    .tx_busy      (vif.tx_busy),
    .o_data       (vif.o_data),
    .o_data_valid (vif.o_data_valid)
  );

  uart_assertions sva (vif);

  initial begin
    string    name;
    uart_test test;

    $timeformat(-6, 2, " us", 12);
    if ($test$plusargs("WAVES")) begin
      $dumpfile("waves.fst");
      $dumpvars(0, tb_top);
    end

    if (!$value$plusargs("TEST=%s", name)) name = "random_test";
    case (name)
      "random_test": begin random_test t = new(vif); test = t; end
      "tx_test":     begin tx_test     t = new(vif); test = t; end
      "rx_test":     begin rx_test     t = new(vif); test = t; end
      "error_test":  begin error_test  t = new(vif); test = t; end
      default:       $fatal(1, "unknown test '%s'", name);
    endcase

    $display("Running %s", name);
    test.run();
    $finish;
  end

endmodule
