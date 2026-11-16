// uart_monitor.sv
// Watches the DUT outputs and turns what it sees into transactions for the
// scoreboard (mon2scb). It never drives anything.
class uart_monitor;
  virtual uart_if             vif;
  mailbox #(uart_transaction) mon2scb;

  function new(virtual uart_if vif, mailbox #(uart_transaction) mon2scb);
    this.vif     = vif;
    this.mon2scb = mon2scb;
  endfunction

  task run();
    fork
      watch_txd();
      watch_rx_output();
    join
  endtask

  // Acts like an ideal UART receiver on txd: on the falling edge of the start
  // bit, sample each of the 10 bits in its middle at the exact baud rate.
  // If the DUT's bit timing is wrong, this reads wrong bits, just like a real
  // device on the other end of the wire would.
  task watch_txd();
    uart_transaction tr;
    bit [9:0]        frame;
    forever begin
      @(negedge vif.txd);
      if (vif.rst) continue;
      #(vif.bit_ns / 2);                 // middle of the start bit
      for (int i = 0; i < 10; i++) begin
        frame[i] = vif.txd;
        if (i < 9) #(vif.bit_ns);
      end
      tr           = new();
      tr.dir       = uart_transaction::TX;
      tr.data      = frame[8:1];
      tr.frame_err = (frame[0] != 1'b0) || (frame[9] != 1'b1);
      mon2scb.put(tr);
    end
  endtask

  // Captures every byte the receiver outputs (o_data_valid pulse).
  // Checked on every clock through the clocking block, so o_data and
  // o_data_valid are sampled exactly as the DUT flops see them.
  task watch_rx_output();
    uart_transaction tr;
    forever begin
      @(vif.mon_cb);
      if (vif.mon_cb.o_data_valid) begin
        tr      = new();
        tr.dir  = uart_transaction::RX;
        tr.data = vif.mon_cb.o_data;
        mon2scb.put(tr);
      end
    end
  endtask
endclass
