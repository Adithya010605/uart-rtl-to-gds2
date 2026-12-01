// uart_test.sv
// A test sets the generator knobs and runs the environment. Each test below
// only changes the knobs (= which constraints are active).
//
//   random_test : TX and RX mixed               (base test)
//   tx_test     : transmitter only
//   rx_test     : receiver only
//   error_test  : TX and RX, plus RX frames with a bad stop bit
class uart_test;
  uart_env env;

  function new(virtual uart_if vif);
    env = new(vif);
  endfunction

  // Derived tests override this to change the knobs.
  virtual function void configure();
  endfunction

  task run();
    int n;
    if ($value$plusargs("N=%d", n)) env.gen.num_trans = n;
    configure();
    $display("TEST: %0d transactions", env.gen.num_trans);
    env.run();
  endtask
endclass

class random_test extends uart_test;
  function new(virtual uart_if vif);
    super.new(vif);
  endfunction
endclass

class tx_test extends uart_test;
  function new(virtual uart_if vif);
    super.new(vif);
  endfunction
  virtual function void configure();
    env.gen.allow_rx = 0;
  endfunction
endclass

class rx_test extends uart_test;
  function new(virtual uart_if vif);
    super.new(vif);
  endfunction
  virtual function void configure();
    env.gen.allow_tx = 0;
  endfunction
endclass

class error_test extends uart_test;
  function new(virtual uart_if vif);
    super.new(vif);
  endfunction
  virtual function void configure();
    env.gen.allow_errors = 1;
  endfunction
endclass
