# UART Verification

A plain class-based SystemVerilog testbench for the UART, run with Verilator:
- constrained random stimulus
- an interface with clocking blocks
- a self-checking scoreboard
- SVA assertions
- functional coverage

There are no packages, config classes, Makefile or scripts.

**New to this? Read [GUIDE.md](GUIDE.md).** It explains how every piece works
and connects. This page is the quick reference.

## Files (`tb/`)

| File | What it is |
|---|---|
| `uart_if.sv` | **Interface**: all DUT pins + `drv_cb` / `mon_cb` **clocking blocks** |
| `uart_transaction.sv` | **Transaction**: one byte + how to send it, with the **constraints** |
| `uart_generator.sv` | Randomizes N transactions → `gen2drv` mailbox |
| `uart_coverage.sv` | **Functional coverage**: 2 covergroups |
| `uart_driver.sv` | Transaction → pin activity. Sends the expected result to the scoreboard and samples coverage |
| `uart_monitor.sv` | Watches outputs: decodes `txd` like a real receiver, captures `o_data` |
| `uart_scoreboard.sv` | **Self-checking**: expected vs actual, prints the summary |
| `uart_env.sv` | Creates and connects everything, resets, runs |
| `uart_test.sv` | 4 tests, each only changes generator knobs |
| `uart_assertions.sv` | **SVA**: 7 protocol checks on every clock |
| `tb_top.sv` | Clock, interface, DUT, assertions, picks the test |

## Run

From this folder. Build once (again only after editing a `.sv` or `.v`), then run.

```bash
# original RTL (../rtl)
verilator --binary --timing --assert --coverage-user --trace-fst --no-sched-zero-delay -j 0 \
  -Wno-fatal -Wno-lint -Wno-style --top-module tb_top -Itb \
  ../rtl/*.v tb/uart_if.sv tb/uart_assertions.sv tb/tb_top.sv -o sim
./obj_dir/sim +TEST=random_test +verilator+seed+1

# fixed RTL (../rtl_fixed): same command, other folder, other build dir
verilator --binary --timing --assert --coverage-user --trace-fst --no-sched-zero-delay -j 0 \
  -Wno-fatal -Wno-lint -Wno-style --top-module tb_top -Itb \
  ../rtl_fixed/*.v tb/uart_if.sv tb/uart_assertions.sv tb/tb_top.sv --Mdir obj_fixed -o sim
./obj_fixed/sim +TEST=random_test +verilator+seed+1
```

| Run option | Meaning |
|---|---|
| `+TEST=name` | `random_test` (default), `tx_test`, `rx_test`, `error_test` |
| `+N=200` | number of transactions (default 100) |
| `+verilator+seed+7` | random seed: different seed, different stimulus |
| `+WAVES` | write `waves.fst`, view with `gtkwave waves.fst` |

**See which coverage bins were hit** (each run writes `coverage.dat`):

```bash
verilator_coverage --annotate-min 1 --annotate cov_report coverage.dat
less cov_report/uart_coverage.sv       # lines marked '%000000' are holes
```

Needs `z3` installed (Verilator uses it for `randomize()`).

## Tests

| Test | What it does | Coverage you can expect |
|---|---|---|
| `random_test` | TX and RX mixed | 100 % traffic, RX bad-stop bin never hit |
| `tx_test` | transmitter only | RX bins never hit |
| `rx_test` | receiver only | TX bins never hit |
| `error_test` | mixed + ~20 % of RX frames with a bad stop bit | 100 % / 100 % |

Random in every transaction:
- direction
- the data byte (`00`, `FF`, `55`, `AA` weighted up)
- the **baud rate** (it changes between transactions)
- the idle gap before it (0 to 12000 clocks)
- for RX, the sender's baud error (±2 %) and, in `error_test`, a bad stop bit

## Results (3 seeds each)

| | `rtl/` (original) | `rtl_fixed/` |
|---|---|---|
| `tx_test` | FAIL (scoreboard + `A_BIT_WIDTH`) | PASS |
| `rx_test` | FAIL (wrong / lost bytes) | PASS |
| `random_test` | FAIL | PASS |
| `error_test` | FAIL | PASS, 100 % coverage |

The bugs and their fixes are explained in [GUIDE.md, Part 9](GUIDE.md#part-9-what-the-testbench-found).
