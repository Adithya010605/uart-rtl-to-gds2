// uart_transaction.sv
// One transaction = one byte sent through the UART, in one direction:
//   TX : the testbench gives the byte to the transmitter (trans_data +
//        tran_start) and checks the serial frame that comes out on txd.
//   RX : the testbench sends a serial frame on rxd and checks the byte that
//        comes out on o_data.
class uart_transaction;
  typedef enum {TX, RX} dir_e;

  rand dir_e        dir;
  rand bit [7:0]    data;
  rand bit [1:0]    baud_sel;  // 0: 9600, 1: 19200, 2: 38400, 3: 57600
  rand int unsigned gap;       // idle clocks before this transaction
  rand int          rate_err;  // RX only: sender baud error, in 0.01 % units
  rand bit          bad_stop;  // RX only: send a 0 stop bit (byte must be dropped)

  // Filled in by the monitor: start bit was not 0 or stop bit was not 1.
  bit frame_err;

  // Knobs the test sets (through the generator) before randomize().
  bit allow_tx     = 1;
  bit allow_rx     = 1;
  bit allow_errors = 0;

  // Explicit 50/50 weights: the solver is NOT uniform unless you say so.
  constraint c_dir {
    if (allow_tx && allow_rx) dir dist { TX := 50, RX := 50 };
    else if (allow_tx)        dir == TX;
    else                      dir == RX;
  }

  // Corner values get extra weight, everything else is spread evenly.
  // ':=' gives the weight to each value, ':/' splits it over the range.
  constraint c_data {
    data dist { 8'h00 := 10, 8'hFF := 10, 8'h55 := 10, 8'hAA := 10,
                [8'h01:8'hFE] :/ 60 };
  }

  // Mostly short gaps (back-to-back frames), sometimes long idle times.
  // Long gaps matter: software can write at ANY moment, not in step with
  // the baud tick, so the gap must be able to reach a few bit times.
  constraint c_gap {
    gap dist { [0:2] :/ 30, [3:200] :/ 50, [201:12000] :/ 20 };
  }

  // A real sender is never exactly on rate. UARTs are expected to cope with
  // about +-2 %, so every RX frame gets a random rate error in that range.
  constraint c_rate {
    if (dir == TX) rate_err == 0;
    else           rate_err dist { 0 := 10, [-200:-1] :/ 45, [1:200] :/ 45 };
  }

  constraint c_bad_stop {
    if (dir == TX || !allow_errors) bad_stop == 0;
    else                            bad_stop dist { 0 := 80, 1 := 20 };
  }

  // One bit time in ns for this transaction's baud rate.
  function real bit_ns();
    int rates[4] = '{9600, 19200, 38400, 57600};
    return 1.0e9 / rates[baud_sel];
  endfunction

  function string to_string();
    return $sformatf("%s data=0x%02h baud_sel=%0d gap=%0d rate_err=%0d.%02d%% bad_stop=%0b",
                     dir.name(), data, baud_sel, gap, rate_err / 100,
                     (rate_err < 0 ? -rate_err : rate_err) % 100, bad_stop);
  endfunction
endclass
