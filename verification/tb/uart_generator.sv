// uart_generator.sv
// Makes num_trans random transactions and puts them in the gen2drv mailbox.
// It decides WHAT to send, never touches pins.
class uart_generator;
  mailbox #(uart_transaction) gen2drv;

  int num_trans    = 100;
  bit allow_tx     = 1;
  bit allow_rx     = 1;
  bit allow_errors = 0;

  function new(mailbox #(uart_transaction) gen2drv);
    this.gen2drv = gen2drv;
  endfunction

  task run();
    uart_transaction tr;
    repeat (num_trans) begin
      tr = new();
      tr.allow_tx     = allow_tx;
      tr.allow_rx     = allow_rx;
      tr.allow_errors = allow_errors;
      if (!tr.randomize())
        $fatal(1, "generator: randomize() failed");
      gen2drv.put(tr);
    end
  endtask
endclass
