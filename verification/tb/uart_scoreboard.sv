// uart_scoreboard.sv
// The self-checking part. The driver says what SHOULD come out (drv2scb),
// the monitor says what DID come out (mon2scb). Each direction keeps its own
// queue of expected bytes, compared in order.
class uart_scoreboard;
  mailbox #(uart_transaction) drv2scb;
  mailbox #(uart_transaction) mon2scb;
  uart_transaction            exp_tx[$];
  uart_transaction            exp_rx[$];
  int                         num_pass = 0;
  int                         num_fail = 0;

  function new(mailbox #(uart_transaction) drv2scb,
               mailbox #(uart_transaction) mon2scb);
    this.drv2scb = drv2scb;
    this.mon2scb = mon2scb;
  endfunction

  task run();
    uart_transaction exp, act;
    fork
      forever begin
        drv2scb.get(exp);
        if (exp.dir == uart_transaction::TX) exp_tx.push_back(exp);
        else                                 exp_rx.push_back(exp);
      end
      forever begin
        mon2scb.get(act);
        check(act);
      end
    join
  endtask

  function void check(uart_transaction act);
    uart_transaction exp;
    string           where = (act.dir == uart_transaction::TX) ? "txd" : "o_data";

    if (act.dir == uart_transaction::TX) begin
      if (exp_tx.size() == 0) begin
        error($sformatf("unexpected frame on txd: 0x%02h", act.data));
        return;
      end
      exp = exp_tx.pop_front();
    end else begin
      if (exp_rx.size() == 0) begin
        error($sformatf("unexpected byte on o_data: 0x%02h", act.data));
        return;
      end
      exp = exp_rx.pop_front();
    end

    if (act.data == exp.data && !act.frame_err) begin
      num_pass++;
      $display("%t SCB  PASS %s 0x%02h", $realtime, where, act.data);
    end else
      error($sformatf("%s: expected 0x%02h, got 0x%02h%s", where, exp.data,
                      act.data, act.frame_err ? " (bad start/stop bit)" : ""));
  endfunction

  // Only the first 10 failures are printed. Once one byte is lost, every
  // later comparison is shifted, so the FIRST failure is the one to debug.
  function void error(string msg);
    num_fail++;
    if (num_fail <= 10)
      $display("%t SCB  FAIL %s", $realtime, msg);
    else if (num_fail == 11)
      $display("%t SCB  (more failures not printed)", $realtime);
  endfunction

  // Called at the end. Anything still expected never came out.
  function void report(int assert_fails, uart_coverage cov);
    foreach (exp_tx[i]) error($sformatf("txd: 0x%02h never sent", exp_tx[i].data));
    foreach (exp_rx[i]) error($sformatf("o_data: 0x%02h never received", exp_rx[i].data));

    $display("");
    $display("==================== SUMMARY ====================");
    $display("  scoreboard  : %0d passed, %0d failed", num_pass, num_fail);
    $display("  assertions  : %0d failures", assert_fails);
    cov.report();
    if (num_fail == 0 && assert_fails == 0 && num_pass > 0)
      $display("  TEST PASSED");
    else
      $display("  TEST FAILED");
    $display("=================================================");
  endfunction
endclass
