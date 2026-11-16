// uart_driver.sv
// Takes transactions from the generator and turns them into pin activity.
// It also tells the scoreboard what output to expect (drv2scb) and the
// coverage collector what was sent.
class uart_driver;
  virtual uart_if             vif;
  mailbox #(uart_transaction) gen2drv;
  mailbox #(uart_transaction) drv2scb;
  uart_coverage               cov;
  int                         num_done = 0;

  function new(virtual uart_if vif,
               mailbox #(uart_transaction) gen2drv,
               mailbox #(uart_transaction) drv2scb,
               uart_coverage cov);
    this.vif     = vif;
    this.gen2drv = gen2drv;
    this.drv2scb = drv2scb;
    this.cov     = cov;
  endfunction

  task run();
    uart_transaction tr;
    forever begin
      gen2drv.get(tr);
      $display("%t DRV  %s", $realtime, tr.to_string());
      // Sync to a clock edge first: after an RX frame (timed in ns) we may
      // be in the middle of a clock cycle.
      @(vif.drv_cb);
      set_baud(tr);
      repeat (tr.gap) @(vif.drv_cb);
      cov.sample(tr);
      if (tr.dir == uart_transaction::TX) drive_tx(tr);
      else                                drive_rx(tr);
      num_done++;
    end
  endtask

  // Change the baud rate only here, between transactions, when both TX and
  // RX are idle. Then keep the line idle for 2 bits at the new rate, like a
  // real system would after reconfiguring.
  task set_baud(uart_transaction tr);
    if (tr.baud_sel == vif.baud_sel) return;
    vif.baud_sel = tr.baud_sel;
    vif.bit_ns   = tr.bit_ns();
    #(2 * vif.bit_ns);
    @(vif.drv_cb);
  endtask

  // TX: give the byte to the transmitter, then wait until the frame is out.
  task drive_tx(uart_transaction tr);
    while (vif.drv_cb.tx_busy) @(vif.drv_cb);      // only start when idle

    vif.drv_cb.trans_data <= tr.data;
    vif.drv_cb.tran_start <= 1'b1;
    @(vif.drv_cb);
    vif.drv_cb.tran_start <= 1'b0;
    drv2scb.put(tr);                               // expect this byte on txd

    do @(vif.drv_cb); while (!vif.drv_cb.tx_busy); // accepted
    do @(vif.drv_cb); while (vif.drv_cb.tx_busy);  // frame finished
  endtask

  // RX: play the part of a remote UART and send a serial frame on rxd.
  // This is timed in ns, not clocks: a real sender has its own clock.
  task drive_rx(uart_transaction tr);
    // +rate_err means a faster sender, so shorter bits
    real      bit_ns = vif.bit_ns * (1.0 - tr.rate_err / 10000.0);
    bit [9:0] frame  = {~tr.bad_stop, tr.data, 1'b0};  // {stop, D7..D0, start}

    if (!tr.bad_stop) drv2scb.put(tr);   // a bad frame must NOT come out

    #3;                                  // step away from the clock edge
    for (int i = 0; i < 10; i++) begin   // bit 0 (start) goes first
      vif.rxd = frame[i];
      #(bit_ns);
    end
    vif.rxd = 1'b1;
    #(vif.bit_ns);                       // 1 idle bit before the next frame
  endtask
endclass
