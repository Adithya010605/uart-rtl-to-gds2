// uart_env.sv
// Builds the generator, driver, monitor and scoreboard, connects them with
// mailboxes, resets the DUT and runs everything in parallel.
//
//   generator --gen2drv--> driver ----pins----> DUT
//                            |  \                |
//                         drv2scb  coverage    monitor
//                            |                   |
//                            +--> scoreboard <---+ mon2scb
class uart_env;
  virtual uart_if             vif;
  mailbox #(uart_transaction) gen2drv;
  mailbox #(uart_transaction) drv2scb;
  mailbox #(uart_transaction) mon2scb;
  uart_generator              gen;
  uart_driver                 drv;
  uart_monitor                mon;
  uart_scoreboard             scb;
  uart_coverage               cov;

  function new(virtual uart_if vif);
    this.vif = vif;
    gen2drv  = new();
    drv2scb  = new();
    mon2scb  = new();
    cov      = new();
    gen      = new(gen2drv);
    drv      = new(vif, gen2drv, drv2scb, cov);
    mon      = new(vif, mon2scb);
    scb      = new(drv2scb, mon2scb);
  endfunction

  task reset();
    vif.rst         = 1'b1;
    vif.enable_baud = 1'b0;
    vif.tran_start  = 1'b0;
    vif.trans_data  = 8'h00;
    vif.rxd         = 1'b1;    // idle line is high
    vif.baud_sel    = 2'd0;    // start at 9600, the driver changes it
    vif.bit_ns      = 1.0e9 / 9600;
    repeat (5) @(posedge vif.clk);
    #1;
    vif.rst         = 1'b0;
    vif.enable_baud = 1'b1;
  endtask

  task run();
    bit timed_out = 0;

    reset();
    fork
      gen.run();
      drv.run();
      mon.run();
      scb.run();
    join_none

    // Wait until the driver has sent everything, or give up if the DUT hangs
    // (per transaction: 14 bit times at the slowest rate + the longest gap,
    // plus 1 ms of slack).
    fork
      wait (drv.num_done == gen.num_trans);
      begin
        #(gen.num_trans * (14 * 1.0e9 / 9600 + 12000 * 20.0) + 1.0e6);
        timed_out = 1;
      end
    join_any

    if (timed_out)
      scb.error($sformatf("TIMEOUT: only %0d of %0d transactions finished",
                          drv.num_done, gen.num_trans));
    #(2 * vif.bit_ns);           // let the last outputs come out
    scb.report(vif.assert_fails, cov);
  endtask
endclass
