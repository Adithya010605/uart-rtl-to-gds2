// uart_coverage.sv
// Functional coverage. It checks nothing; it only RECORDS which scenarios the
// random stimulus actually tried. A test can pass and still have tried almost
// nothing: coverage is how you find that out.
//
// The driver calls sample() for every transaction it sends.
class uart_coverage;

  // ---- What was sent, in both directions ----
  covergroup cg_traffic with function sample(bit is_rx, bit [7:0] data,
                                             bit [1:0] baud_sel, int unsigned gap);

    // Both directions exercised
    cp_dir: coverpoint is_rx {
      bins tx = {0};
      bins rx = {1};
    }

    // Corner bytes + the rest split in two halves
    cp_data: coverpoint data {
      bins all_zero = {8'h00};
      bins all_one  = {8'hFF};
      bins alt_55   = {8'h55};
      bins alt_AA   = {8'hAA};
      bins low      = {[8'h01:8'h7F]};
      bins high     = {[8'h80:8'hFE]};
    }

    // Every baud rate
    cp_baud: coverpoint baud_sel {
      bins b9600  = {0};
      bins b19200 = {1};
      bins b38400 = {2};
      bins b57600 = {3};
    }

    // Back-to-back frames, short idle, long idle (longer than a bit)
    cp_gap: coverpoint gap {
      bins back_to_back = {[0:2]};
      bins short_idle   = {[3:200]};
      bins long_idle    = {[201:12000]};
    }

    // Crosses: every combination of the two coverpoints must be seen
    x_dir_baud: cross cp_dir, cp_baud;   // TX and RX at every baud rate
    x_dir_data: cross cp_dir, cp_data;   // corner bytes in both directions
    x_dir_gap:  cross cp_dir, cp_gap;    // back-to-back in both directions
  endgroup

  // ---- RX only: how badly behaved the remote sender was ----
  covergroup cg_rx_sender with function sample(int rate_err, bit bad_stop);

    // Sender slower / exact / faster than us (units of 0.01 %)
    cp_rate_err: coverpoint rate_err {
      bins slow_big   = {[-200:-101]};
      bins slow_small = {[-100:-1]};
      bins exact      = {0};
      bins fast_small = {[1:100]};
      bins fast_big   = {[101:200]};
    }

    // Good and bad stop bit
    cp_stop: coverpoint bad_stop {
      bins good = {0};
      bins bad  = {1};
    }
  endgroup

  function new();
    cg_traffic   = new();
    cg_rx_sender = new();
  endfunction

  function void sample(uart_transaction tr);
    bit is_rx = (tr.dir == uart_transaction::RX);
    cg_traffic.sample(is_rx, tr.data, tr.baud_sel, tr.gap);
    if (is_rx) cg_rx_sender.sample(tr.rate_err, tr.bad_stop);
  endfunction

  function void report();
    $display("  coverage    : cg_traffic %0.1f %%, cg_rx_sender %0.1f %%",
             cg_traffic.get_inst_coverage(), cg_rx_sender.get_inst_coverage());
  endfunction
endclass
