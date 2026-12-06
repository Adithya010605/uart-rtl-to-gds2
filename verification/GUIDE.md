# How the UART Testbench Works: a Guide from Zero

This guide teaches you the testbench in `verification/tb/`. It assumes you
know Verilog but have never built a class-based SystemVerilog testbench.

Read it in order. Every part builds on the one before.

| Part | What you learn |
|---|---|
| [0](#part-0-what-a-testbench-is-for) | What a testbench has to do, in 5 jobs |
| [1](#part-1-the-dut-in-one-page) | The UART you are testing, just enough |
| [2](#part-2-the-map-who-talks-to-whom) | The map: every file, who talks to whom |
| [3](#part-3-time-zero-how-the-simulation-starts) | What happens at time 0, from `tb_top` down |
| [4](#part-4-the-life-of-one-tx-byte) | One TX byte followed through every file |
| [5](#part-5-the-life-of-one-rx-byte) | One RX byte followed through every file |
| [6](#part-6-the-systemverilog-ideas-one-by-one) | The SystemVerilog ideas, one by one |
| [7](#part-7-assertions) | Assertions: every property explained |
| [8](#part-8-functional-coverage) | Functional coverage: bins, crosses, holes |
| [9](#part-9-what-the-testbench-found) | The real bugs it found, with real log lines |
| [10](#part-10-running-reading-debugging) | Running, reading the output, debugging |
| [11](#part-11-how-to-extend-it) | How to add a test, constraint, assertion, coverpoint |
| [12](#part-12-cheat-sheet-and-interview-questions) | Cheat sheet + interview questions |

File references look like `tb/uart_driver.sv:51`, meaning file `tb/uart_driver.sv`, line 51.

---

# Part 0: What a testbench is for

You wrote a UART in Verilog. **Verification answers one question: does it do
what the spec says, in every situation that can happen?**

You can't check that by looking at waveforms. You write a second program, the
**testbench**, that does 5 jobs automatically:

| # | Job | Question it answers | Who does it here |
|---|---|---|---|
| 1 | **Stimulus** | *What* should we send? | `uart_transaction` + `uart_generator` (constrained random) |
| 2 | **Drive** | *How* do the pins wiggle? | `uart_driver` |
| 3 | **Observe** | What came *out*? | `uart_monitor` |
| 4 | **Check** | Was it right? | `uart_scoreboard` (final data) + `uart_assertions` (every clock) |
| 5 | **Measure** | Did we try *enough* situations? | `uart_coverage` |

Keep this table in mind. Every file in `tb/` is one of those 5 jobs, or the
glue that connects them (`uart_if`, `uart_env`, `uart_test`, `tb_top`).

### Why "constrained random"?

You *could* write `send(8'h55); send(8'hAA); ...` by hand. That's a
**directed** test. It only checks what you thought of. Bugs live in the cases
you didn't think of: a start request that lands just before a baud tick, a
sender running 1.7 % fast, two frames back to back at different baud rates.

So instead we describe the **space of legal inputs** (the *constraints*),
let the simulator pick random points in that space, and run hundreds of them.
Two things make that safe:

- **Self-checking.** Nobody reads 100 waveforms. The scoreboard and assertions
  decide PASS/FAIL by themselves.
- **Coverage.** Random means you don't know what was tried. Coverage records it,
  so you can prove the important cases were actually hit.

---

# Part 1: The DUT in one page

The DUT (design under test) is `uart` in `rtl/UART.v`. It contains 3 blocks:

```
            ┌───────────────────────── uart ─────────────────────────┐
baud_sel ──►│ baud_sel_gen ──baud──┬──────────────┐                  │
enable_baud►│  (tick generator)    │              │                  │
            │                      ▼              ▼                  │
trans_data ►│              ┌─────────────┐  ┌───────────┐           │
tran_start ►│              │ transmitter │  │ reciever  │◄──────────│◄── rxd
            │              └─────────────┘  └───────────┘           │
            │                 │       │        │        │           │
            └─────────────────│───────│────────│────────│───────────┘
                              ▼       ▼        ▼        ▼
                             txd   tx_busy   o_data  o_data_valid
```

Two **independent** paths, which the testbench checks separately:

- **TX path:** you put a byte on `trans_data` and pulse `tran_start` for 1 clock.
  The transmitter sends it on `txd` as a serial frame. `tx_busy` is 1 while it's
  sending.
- **RX path:** a remote device sends a serial frame on `rxd`. The receiver
  decodes it and outputs the byte on `o_data` with a 1-clock `o_data_valid` pulse.

### The serial frame (8N1)

```
 idle ──┐     ┌────┬────┬────┬────┬────┬────┬────┬────┐ ┌──── idle
   1    │start│ D0 │ D1 │ D2 │ D3 │ D4 │ D5 │ D6 │ D7 │ │stop   1
        └─────┴────┴────┴────┴────┴────┴────┴────┴────┘─┘
        ◄─ T ─►                 each bit lasts T = 1/baud
```

- The line idles high (1).
- The **start bit** is 0. Its falling edge tells the receiver a byte is coming.
- Then 8 data bits, **LSB first**.
- The **stop bit** is 1.
- 10 bits in total. At 9600 baud, T = 104.17 µs = 5208 clocks of the 50 MHz clock.

There is **no clock wire**. Both ends must agree on the rate, and a good receiver
samples each bit in its **middle**, so it tolerates a small rate mismatch.

### Baud rates

`baud_sel` picks the rate:

| `baud_sel` | rate | bit time T | clocks per bit |
|---|---|---|---|
| 0 | 9600 | 104 167 ns | 5208 |
| 1 | 19200 | 52 083 ns | 2604 |
| 2 | 38400 | 26 042 ns | 1302 |
| 3 | 57600 | 17 361 ns | 868 |

That's all you need to know about the DUT. The testbench only talks to these
pins. It never looks inside the DUT, which is why the same testbench runs on
`rtl/` and on `rtl_fixed/` unchanged.

---

# Part 2: The map: who talks to whom

```
                         tb_top (module)
   ┌──────────────────────────────────────────────────────────────────┐
   │  clk generator          uart_if vif  ◄──── the pins live here    │
   │                           ▲   ▲   ▲                              │
   │  uart dut ◄───────────────┘   │   └──────── uart_assertions sva  │
   │                               │ virtual interface handle         │
   │  ┌────────────────────────────┼─── CLASSES (created at run time) │
   │  │ uart_test (picks knobs)    │                                  │
   │  │   └── uart_env             │                                  │
   │  │        ├── uart_generator ─┼──gen2drv──┐                      │
   │  │        ├── uart_driver ◄───┼───────────┘                      │
   │  │        │      │  │  └──── cov.sample() ───► uart_coverage     │
   │  │        │      │  └─── drv2scb ──┐                             │
   │  │        │      ▼                 ▼                             │
   │  │        │    pins          uart_scoreboard ◄── mon2scb ──┐     │
   │  │        └── uart_monitor ◄── pins ─────────────────────────┘   │
   │  └───────────────────────────────────────────────────────────────│
   └──────────────────────────────────────────────────────────────────┘
```

| Component | Kind | Gets from | Gives to | Touches pins? |
|---|---|---|---|---|
| `uart_if` | interface | (it *is* the pins) | DUT, classes, assertions | is the pins |
| `uart_transaction` | class (data) | - | - | no |
| `uart_generator` | class | test knobs | `gen2drv` mailbox | **no** |
| `uart_driver` | class | `gen2drv` | pins, `drv2scb`, coverage | **drives** inputs |
| `uart_monitor` | class | pins | `mon2scb` | **reads** outputs |
| `uart_scoreboard` | class | `drv2scb`, `mon2scb` | the PASS/FAIL summary | no |
| `uart_coverage` | class | `sample()` calls from the driver | coverage % | no |
| `uart_env` | class | - | creates and connects all the above | only for reset |
| `uart_test` | class | `+TEST`, `+N` | knobs, then `env.run()` | no |
| `uart_assertions` | **module** | pins, every clock | failure count in `vif` | **reads** |
| `tb_top` | **module** | `+TEST` | creates clock, DUT, interface, test | wires them |

Three rules make this design clean. Remember them:

1. **Only the driver writes pins. Only the monitor (and assertions) read them.**
   The generator and scoreboard work on transactions, never on pins.
2. **Components talk through mailboxes**, not by calling each other.
   The generator doesn't know the driver exists; it just puts into a mailbox.
3. **The scoreboard gets the expected value from the driver and the actual value
   from the monitor.** These are two independent paths, so a bug can't hide by
   being "consistently wrong" in one place.

---

# Part 3: Time zero: how the simulation starts

Follow the code from the very top.

### Step 1: `tb_top` builds the static world (`tb/tb_top.sv`)

```systemverilog
logic clk = 0;
always #10 clk = ~clk;          // 50 MHz              (line 20)

uart_if vif (clk);              // the interface        (line 22)

uart dut ( .clk(clk), .rst(vif.rst), ... .txd(vif.txd), ... );   // (line 24)

uart_assertions sva (vif);      // assertions, also on the interface (line 38)
```

- Modules and interfaces are **static**: they exist from time 0 to the end,
  created by the compiler. That's why the DUT, the interface and the
  assertions are here.
- `timescale 1ns/1ps` makes `#10` mean 10 ns. A 20 ns period is 50 MHz, the
  clock the baud generator's constants were computed for.
- Every DUT port is wired to a signal *inside the interface*: `vif.rst`, `vif.txd`, …

### Step 2: the `initial` block picks a test (`tb/tb_top.sv:40`)

```systemverilog
if (!$value$plusargs("TEST=%s", name)) name = "random_test";
case (name)
  "random_test": begin random_test t = new(vif); test = t; end
  "tx_test":     begin tx_test     t = new(vif); test = t; end
  ...
endcase
test.run();
$finish;
```

- `$value$plusargs("TEST=%s", name)` reads `+TEST=tx_test` from the command
  line. That lets you pick a test without recompiling.
- `test` has type `uart_test` (the base class), but holds a `tx_test` object.
  That's **polymorphism**: when `run()` calls `configure()`, the `tx_test`
  version runs. See [Part 6.3](#63-classes-handles-inheritance-virtual-methods).
- `new(vif)` passes the interface into the class world. This is how classes
  reach the pins. See [Part 6.1](#61-interface-and-virtual-interface).

### Step 3: the test constructor builds the environment (`tb/uart_test.sv:12`)

`uart_test.new()` calls `env = new(vif)`, and `uart_env.new()`
(`tb/uart_env.sv:21`) builds everything and connects it:

```systemverilog
gen2drv = new();  drv2scb = new();  mon2scb = new();   // 3 mailboxes
cov     = new();
gen     = new(gen2drv);                       // generator puts into gen2drv
drv     = new(vif, gen2drv, drv2scb, cov);    // driver gets from gen2drv, puts into drv2scb
mon     = new(vif, mon2scb);                  // monitor puts into mon2scb
scb     = new(drv2scb, mon2scb);              // scoreboard gets from both
```

The **same mailbox object** is handed to two components: that's the
connection. The generator and driver both hold a handle to the one `gen2drv`.

### Step 4: `test.run()` → `configure()` → `env.run()` (`tb/uart_test.sv:20`)

```systemverilog
if ($value$plusargs("N=%d", n)) env.gen.num_trans = n;
configure();          // tx_test sets env.gen.allow_rx = 0, etc.
env.run();
```

### Step 5: `env.run()` resets the DUT and starts everything (`tb/uart_env.sv:47`)

```systemverilog
reset();                 // rst=1 for 5 clocks, idle values on all inputs
fork
  gen.run();             // all 4 run in parallel, forever
  drv.run();
  mon.run();
  scb.run();
join_none                // ...and we don't wait for them
```

`fork … join_none` starts 4 parallel threads and continues immediately. They
keep running in the background. Then `env.run` waits for the end:

```systemverilog
fork
  wait (drv.num_done == gen.num_trans);       // normal end: all sent
  begin #(...); timed_out = 1; end            // safety: DUT hung
join_any                                      // whichever happens first
#(2 * vif.bit_ns);                            // let the last output arrive
scb.report(vif.assert_fails, cov);            // print SUMMARY
```

Then control returns to `tb_top`, which calls `$finish`. The whole run is
those 5 steps. Everything else happens inside the 4 parallel threads.

---

# Part 4: The life of one TX byte

Let's follow one transaction, **TX, data = 0x55, baud_sel = 1, gap = 13**,
through every file. Times are approximate.

### 4.1 Generator: create and randomize (`tb/uart_generator.sv:18`)

```systemverilog
tr = new();
tr.allow_tx = allow_tx;  tr.allow_rx = allow_rx;  tr.allow_errors = allow_errors;
if (!tr.randomize()) $fatal(1, "generator: randomize() failed");
gen2drv.put(tr);
```

- `randomize()` fills **every `rand` field** (`dir`, `data`, `baud_sel`,
  `gap`, `rate_err`, `bad_stop`) with values that satisfy **all constraints**
  in `uart_transaction.sv`. Here it picked `dir=TX, data=0x55, baud_sel=1, gap=13`.
  Because `dir==TX`, constraint `c_rate` forced `rate_err=0` and `c_bad_stop`
  forced `bad_stop=0`.
- The knobs (`allow_*`) are **not** `rand`. They're copied in *before*
  `randomize()` and the constraints read them. That's how a test steers the
  randomness without touching the transaction class.
- `put()` puts the handle in the mailbox. If you created an unbounded mailbox
  (`new()` with no size), `put` never blocks, so the generator dumps all 100
  transactions at time 0 and finishes. That's fine: the driver takes them one by one.

### 4.2 Driver: get, sync, set baud, wait the gap (`tb/uart_driver.sv:22`)

```systemverilog
gen2drv.get(tr);              // blocks until a transaction is available
@(vif.drv_cb);                // line up with a clock edge
set_baud(tr);                 // baud_sel 0 -> 1: change, then 2 idle bits
repeat (tr.gap) @(vif.drv_cb);// 13 idle clocks
cov.sample(tr);               // tell coverage what we're about to send
drive_tx(tr);
```

`set_baud` (`line 42`) only does something when the rate changes: it writes
`vif.baud_sel` (the DUT's input) **and** `vif.bit_ns` (which the monitor and
assertions use to know how long a bit is). Then it leaves the line idle for 2
bit times, as a real system would after reconfiguring.

### 4.3 Driver: hand the byte to the transmitter (`tb/uart_driver.sv:51`)

```systemverilog
while (vif.drv_cb.tx_busy) @(vif.drv_cb);      // wait until idle

vif.drv_cb.trans_data <= tr.data;              // 0x55
vif.drv_cb.tran_start <= 1'b1;
@(vif.drv_cb);                                 // one clock later...
vif.drv_cb.tran_start <= 1'b0;                 // ...end the pulse
drv2scb.put(tr);                               // EXPECTED: 0x55 on txd

do @(vif.drv_cb); while (!vif.drv_cb.tx_busy); // DUT accepted it
do @(vif.drv_cb); while (vif.drv_cb.tx_busy);  // frame finished
```

Everything goes **through the clocking block** (`vif.drv_cb.…`):

- Reading `vif.drv_cb.tx_busy` gives the value **just before** the clock edge.
- Writing `vif.drv_cb.tran_start <= 1` changes the pin **1 ns after** the edge.

So the DUT sees a clean `tran_start = 1` at exactly one rising edge.
[Part 6.2](#62-clocking-blocks-the-race-killer) explains why this matters.

Notice where `drv2scb.put(tr)` is: **right after the request is accepted**.
The scoreboard now knows "a 0x55 should appear on `txd`".

The last two loops make the driver wait until the frame is completely out,
so transactions never overlap. That keeps the testbench simple: one
transaction at a time.

### 4.4 The DUT does its thing

The transmitter FSM goes IDLE → START → DATA×8 → STOP → IDLE and `txd` shows
`0, 1,0,1,0,1,0,1,0, 1`: start, 0x55 LSB first, stop. The testbench doesn't
know or care how. It only watches pins.

### 4.5 Monitor: decode `txd` like a real receiver (`tb/uart_monitor.sv:24`)

```systemverilog
@(negedge vif.txd);                  // start bit begins
#(vif.bit_ns / 2);                   // go to the MIDDLE of the start bit
for (int i = 0; i < 10; i++) begin
  frame[i] = vif.txd;                // sample start, D0..D7, stop
  if (i < 9) #(vif.bit_ns);          // jump one exact bit time
end
tr.data      = frame[8:1];
tr.frame_err = (frame[0] != 0) || (frame[9] != 1);
mon2scb.put(tr);                     // ACTUAL: what the wire carried
```

This is an **ideal UART receiver** written in 10 lines. It samples at
0.5 T, 1.5 T, … 9.5 T after the falling edge, using the exact bit time
for the spec rate. A real chip on the other end of the wire does the same.
So if the DUT's timing is off, this monitor reads wrong bits, exactly as a
real device would. That's the point: we check the DUT **against the spec**,
not against itself.

It uses plain `#delays` in ns and `@(negedge vif.txd)`, *not* the clocking
block, because a serial line is timed in bit times, not clock cycles.

### 4.6 Scoreboard: compare (`tb/uart_scoreboard.sv:19`)

The scoreboard runs two loops in parallel:

```systemverilog
fork
  forever begin                          // loop 1: collect expectations
    drv2scb.get(exp);
    if (exp.dir == TX) exp_tx.push_back(exp); else exp_rx.push_back(exp);
  end
  forever begin                          // loop 2: check every actual
    mon2scb.get(act);
    check(act);
  end
join
```

`check()` (`line 34`) pops the **oldest** expected TX byte and compares:

```systemverilog
exp = exp_tx.pop_front();
if (act.data == exp.data && !act.frame_err)  num_pass++;   // "SCB PASS txd 0x55"
else                                         error(...);    // "SCB FAIL ..."
```

- **Queues** (`exp_tx[$]`) keep the order: UART bytes come out in the order
  they went in, so the first expected is compared with the first actual.
- **Separate queues per direction**, because TX and RX are independent paths.
- An actual with **no expected** waiting is an error ("unexpected byte").
- At the end, `report()` flags any expected **that never came out** ("never
  sent / never received"). A DUT that silently drops data can't pass.

### 4.7 Meanwhile, every clock: assertions and coverage

While all that happened, `uart_assertions` evaluated its 7 properties on
**every rising clock edge**: is `txd` high when idle? Did `tx_busy` rise one
clock after `tran_start`? Did every level on `txd` last a full bit? See [Part 7](#part-7-assertions).

And back in step 4.2, `cov.sample(tr)` recorded "TX, data = alt_55, 19200 baud,
short gap". See [Part 8](#part-8-functional-coverage).

**That's the whole loop.** One transaction:
generator → mailbox → driver → pins → DUT → pins → monitor → mailbox →
scoreboard, with the expected value going driver → mailbox → scoreboard on
the side.

---

# Part 5: The life of one RX byte

Now **RX, data = 0xAA, baud_sel = 0, rate_err = +0.26 %, bad_stop = 0**.
Here the testbench plays the remote device, and the DUT is the receiver.

### 5.1 Driver: send a serial frame on `rxd` (`tb/uart_driver.sv:66`)

```systemverilog
real      bit_ns = vif.bit_ns * (1.0 - tr.rate_err / 10000.0);  // 0.26 % shorter bits
bit [9:0] frame  = {~tr.bad_stop, tr.data, 1'b0};             // {stop, D7..D0, start}

if (!tr.bad_stop) drv2scb.put(tr);   // EXPECTED: 0xAA on o_data

#3;                                  // step off the clock edge
for (int i = 0; i < 10; i++) begin
  vif.rxd = frame[i];                // bit 0 = start goes first
  #(bit_ns);
end
vif.rxd = 1'b1;
#(vif.bit_ns);                       // 1 idle bit
```

- The frame is built as one 10-bit vector. `frame[0]` is the start bit (0),
  `frame[8:1]` the data, `frame[9]` the stop bit. Sending `frame[0]` first
  gives LSB first for free.
- **`rate_err`** makes the sender's bits slightly shorter or longer than
  the receiver expects. Real crystals are never exact, and a UART must cope
  with about ±2 %. The original receiver couldn't (see [Part 9](#part-9-what-the-testbench-found)).
- **`bad_stop`**: if the stop bit is 0, the frame is broken and the receiver
  must **drop** it. So the driver puts **no expected value**. If the DUT
  outputs something anyway, the scoreboard reports "unexpected byte".
- `rxd` is driven with plain `=` and `#delays`, not the clocking block: a remote
  device has its own clock and doesn't care about ours. `#3` makes sure the
  first edge doesn't land exactly on our clock edge.

### 5.2 Monitor: catch `o_data_valid` (`tb/uart_monitor.sv:46`)

```systemverilog
forever begin
  @(vif.mon_cb);                       // every clock edge
  if (vif.mon_cb.o_data_valid) begin   // value just before the edge
    tr.dir  = RX;
    tr.data = vif.mon_cb.o_data;
    mon2scb.put(tr);                   // ACTUAL
  end
end
```

`o_data` and `o_data_valid` are synchronous outputs (they change on the clock),
so here we **do** use the clocking block. It gives exactly the values the
DUT's flip-flops hold at that edge.

### 5.3 Scoreboard: same as TX

Pop the oldest expected RX byte, compare with the actual. Done.

---

# Part 6: The SystemVerilog ideas, one by one

## 6.1 Interface and virtual interface

**Problem:** classes are created at run time with `new()`. Modules and ports
are fixed at compile time. A class **cannot** have ports or instantiate a
module, so how does it reach the DUT's pins?

**Answer:** put all the pins in an `interface` (`tb/uart_if.sv`), instantiate
it once in `tb_top`, and give classes a **handle** to it:

```systemverilog
// tb_top.sv
uart_if vif (clk);                 // the real, static interface
random_test t = new(vif);          // pass it into the class world

// uart_driver.sv
virtual uart_if vif;               // a HANDLE (pointer) to an interface
vif.drv_cb.tran_start <= 1'b1;     // reaches the real signal
```

`virtual uart_if` means "a reference to some instance of `uart_if`". Every
class that needs pins (driver, monitor, env) stores the same handle.

The interface also holds two testbench-only variables:
- `bit_ns` (the current bit time) is written by the driver and read by the
  monitor and the assertions.
- `assert_fails` is incremented by the assertions and read by the scoreboard.

A shared place like this is simpler than a config class.

## 6.2 Clocking blocks: the race killer

**The problem: races.** At a rising clock edge, the DUT's flip-flops sample
their inputs, and the testbench may change those same inputs. Both happen
"at the same time". Which goes first? Depending on the simulator's ordering,
the DUT may see the old value or the new one. That's a **race**, and it gives
results that change between simulators or after harmless edits.

**The fix: a clocking block** declares *when* the testbench samples and drives,
relative to the clock (`tb/uart_if.sv:33`):

```systemverilog
clocking drv_cb @(posedge clk);
  default input #1step output #1;
  output tran_start, trans_data;   // driven 1 ns AFTER the edge
  input  tx_busy;                  // sampled just BEFORE the edge
endclocking
```

```
            edge N                    edge N+1
clk     ____/‾‾‾‾‾‾‾‾‾\_______________/‾‾‾‾‾‾‾‾\____
             ▲  ▲                      ▲
             │  └ #1: testbench outputs change here (1 ns after)
             └ #1step: testbench inputs sampled here (just before)

tran_start  ____________/‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾\_____
                      changed at N+1ns       DUT samples a clean 1 at N+1
```

- `input #1step` reads the value **just before** the edge, the same value the
  DUT's flip-flops capture. The testbench and the DUT agree on what happened.
- `output #1` changes the pin **1 ns after** the edge, far from the next
  edge. The DUT sees a clean, stable value one edge later.
- `@(vif.drv_cb)` waits for the clocking block's edge (= posedge clk).

**Two real bugs this testbench had while being written** (both are now fixed,
and both are classic mistakes worth knowing):

1. **The monitor read stale data.** Version 1 did
   `@(posedge vif.o_data_valid); @(vif.mon_cb); data = vif.mon_cb.o_data;`.
   The `@(mon_cb)` fired *in the same time step* as the valid edge, so the
   clocking block returned the value from *before* that edge: the previous
   byte. Every RX check was off by one. Fix: wait on `@(vif.mon_cb)` every
   clock and test `vif.mon_cb.o_data_valid`. Then data and valid are always
   sampled together (`tb/uart_monitor.sv:49`).
2. **A lost `tran_start` pulse.** After an RX frame (timed in ns), the
   driver was in the *middle* of a clock cycle. With `gap = 0`, it wrote
   `tran_start <= 1`, then `@(drv_cb)`, then `tran_start <= 0`. Both writes
   were scheduled for the **same** next edge, so the 1 was overwritten and
   the DUT never saw a start. Fix: always `@(vif.drv_cb)` first to line up with
   an edge (`tb/uart_driver.sv:29`). **Rule: start clocking-block driving from
   a clock edge.**

**Why `txd` and `rxd` are not in a clocking block:** they're asynchronous
serial lines measured in bit times (thousands of clocks). The monitor waits
`#(bit_ns)` in nanoseconds, the way a real receiver with its own clock
would.

## 6.3 Classes, handles, inheritance, virtual methods

```systemverilog
uart_transaction tr;      // a HANDLE, currently null. No object yet.
tr = new();               // NOW an object exists, tr points to it
gen2drv.put(tr);          // the mailbox stores the HANDLE, not a copy
```

- A class variable is a **handle** (like a pointer). Two handles can point to
  the same object. That's why the driver and the scoreboard can both see the
  same transaction.
- **Always create a new object for every transaction** (`tr = new()` inside
  the loop, `uart_generator.sv:19`). If you reused one object and only
  re-randomized it, every handle in the mailbox would point to the same
  object, and they would all show the *last* values.

**Inheritance** lets the tests share everything and differ in one place
(`tb/uart_test.sv`):

```systemverilog
class uart_test;
  virtual function void configure(); endfunction   // empty: change nothing
  task run();  ...  configure();  env.run();  endtask
endclass

class tx_test extends uart_test;
  virtual function void configure();
    env.gen.allow_rx = 0;                           // the ONLY difference
  endfunction
endclass
```

`virtual` on `configure()` is what makes `test.run()` call the `tx_test`
version even though `test` is declared as `uart_test`. Without `virtual`,
the base (empty) version would run and every test would be the same.

`super.new(vif)` in each child constructor runs the parent constructor, which
builds the environment.

## 6.4 Mailboxes

A mailbox is a **thread-safe FIFO between two parallel threads**.

```systemverilog
mailbox #(uart_transaction) gen2drv = new();   // typed, unbounded
gen2drv.put(tr);    // add to the back (never blocks when unbounded)
gen2drv.get(tr);    // take from the front; BLOCKS until something is there
```

The blocking `get()` is what makes the driver "wait for work" with no polling
loop. The `#(uart_transaction)` parameter makes it type-safe: you can't put a
wrong type in.

Why mailboxes instead of `drv.drive(tr)` calls? **Decoupling.** The generator
doesn't need a handle to the driver, doesn't care how long driving takes, and
could be swapped for a different generator without touching the driver.

## 6.5 `fork` … `join` / `join_any` / `join_none`

| Form | Starts the threads, then… | Used in |
|---|---|---|
| `fork … join` | waits for **all** to finish | `uart_monitor.run` (two `forever` loops: never returns, which is intended) |
| `fork … join_any` | waits for the **first** to finish | `uart_env.run`: "all sent" **or** "timeout" |
| `fork … join_none` | doesn't wait at all | `uart_env.run`: start gen/drv/mon/scb in the background |

## 6.6 Constrained random

All in `tb/uart_transaction.sv`.

```systemverilog
rand bit [7:0] data;                 // 'rand' = randomize() may change it
bit allow_errors = 0;                // no 'rand' = a knob, randomize() reads it
```

**Constraints** are rules every solution must obey:

```systemverilog
constraint c_data {
  data dist { 8'h00 := 10, 8'hFF := 10, 8'h55 := 10, 8'hAA := 10,
              [8'h01:8'hFE] :/ 60 };
}
```

`dist` sets **weights** (relative, not percentages):

- `8'h00 := 10`: the value 0x00 has weight 10.
- `[8'h01:8'hFE] :/ 60`: the **whole range** shares weight 60, so each of the
  254 values gets 60/254.
- `:=` gives the weight to **each** value. `:/` **divides** it across the range.
  With `[1:254] := 60`, every value would get 60, so the corners would almost
  never come up.

Total weight = 100, so: 0x00 10 %, 0xFF 10 %, 0x55 10 %, 0xAA 10 %, anything else 60 %.
Why push corners? All-zeros, all-ones and alternating bits are where bit-order
and timing bugs show up first.

**Conditional constraints** let one field depend on another or on a knob:

```systemverilog
constraint c_rate {
  if (dir == TX) rate_err == 0;                          // TX: not used
  else           rate_err dist { 0 := 10, [-200:-1] :/ 45, [1:200] :/ 45 };
}
constraint c_bad_stop {
  if (dir == TX || !allow_errors) bad_stop == 0;         // knob turns it on
  else                            bad_stop dist { 0 := 80, 1 := 20 };
}
```

**Seeds.** The same seed gives the same "random" sequence, so a failure can always
be reproduced: `+verilator+seed+5` reruns exactly the run that failed. A
different seed explores different values. A real project runs many seeds every
night (a **regression**).

**A Verilator-specific lesson (found by coverage, see Part 8):** with no `dist`,
the solver is *not* guaranteed to be uniform. The first version had no weight
on `dir` and produced 4 TX against 26 RX. Also, in Verilator, a `dist` acts like
a hard pick. `dir dist {TX:=50, RX:=50}` next to `if (!allow_tx) dir == RX` made
`randomize()` fail half the time, so the weights now only apply when both
directions are allowed (`line 26`). Always check `randomize()`'s return value
(`uart_generator.sv:23`): that's how this was caught instantly.

## 6.7 Scoreboard design

The general recipe for any scoreboard:

1. Get the **expected** result from somewhere independent of the DUT. Here:
   the driver knows what it sent, and for a UART, output = input. In bigger
   designs a **reference model** computes it.
2. Get the **actual** result from the monitor.
3. Match them (here: in order, per direction) and compare.
4. At the end, anything left unmatched is an error. Missing outputs are bugs too.

Because one lost byte shifts every later comparison by one, the scoreboard
only prints the first 10 failures. **The first failure is the one to debug.**

---

# Part 7: Assertions

The scoreboard checks the **final byte**. Assertions check **how the DUT
behaves, on every clock**. You need both. Part 9 shows a bug only an assertion
caught.

## 7.1 Anatomy of a concurrent assertion

```systemverilog
A_START_ACCEPTED: assert property (vif.tran_start && !vif.tx_busy |=> vif.tx_busy)
                  else fail("tran_start while idle did not set tx_busy");
//  ▲ label                        ▲ antecedent (trigger)         ▲ consequent
```

Read it as: **"on every clock, IF the antecedent is true, THEN the consequent
must be true"**. If the antecedent is false, the property passes trivially
(it's "vacuous").

| Operator / function | Meaning |
|---|---|
| `a \|-> b` | if `a` this clock, then `b` **the same clock** |
| `a \|=> b` | if `a` this clock, then `b` **the next clock** |
| `$rose(x)` | `x` was 0 last clock and is 1 now |
| `$fell(x)` | `x` was 1 last clock and is 0 now |
| `$changed(x)` | `x` is different from last clock |
| `$past(x)` | the value of `x` one clock ago |
| `$isunknown(x)` | `x` has any X or Z bit |

Two lines at the top apply to every assertion in the module (`tb/uart_assertions.sv:24`):

```systemverilog
default clocking @(posedge vif.clk); endclocking   // evaluate on every rising edge
default disable iff (vif.rst);                     // ignore everything during reset
```

All signals in an assertion are **sampled just before the clock edge**, the same
idea as `#1step` in clocking blocks. No races.

The `else` part is the **action block**. Here it calls `fail()`, which prints
`SVA FAIL ...` and increments `vif.assert_fails`. The scoreboard reads that
count, so an assertion failure fails the test.

The assertion module connects to `vif` only, never to DUT internals. That
makes it a **black-box** checker that works on any implementation of the same
pins.

## 7.2 The 7 assertions

| # | Name | Property | What bug it catches |
|---|---|---|---|
| 1 | `A_IDLE_LINE_HIGH` | `!tx_busy \|-> txd` | Line left low when idle. A receiver would see a start bit that isn't there |
| 2 | `A_START_ACCEPTED` | `tran_start && !tx_busy \|=> tx_busy` | Request ignored or accepted late |
| 3 | `A_START_BIT_LOW` | `$rose(tx_busy) \|-> !txd` | Frame doesn't begin with a start bit |
| 4 | `A_STOP_BIT_HIGH` | `$fell(tx_busy) \|-> $past(txd)` | Frame ends without a stop bit |
| 5 | `A_BIT_WIDTH` | `$changed(txd) \|-> run_len >= min_bit_clks()` | **Any level on `txd` shorter than a bit**: a short start bit, a glitch, a wrong bit time |
| 6 | `A_VALID_ONE_CLK` | `o_data_valid \|=> !o_data_valid` | Valid stuck high, which would make the user read the same byte twice |
| 7 | `A_NO_X` | `!$isunknown({txd, tx_busy, o_data_valid})` | Missing reset or uninitialized flops |

### How `A_BIT_WIDTH` works (helper logic)

Some rules are hard to express with operators alone, so you add a little
**helper logic** in the assertion module (`tb/uart_assertions.sv:10`):

```systemverilog
always @(posedge vif.clk) begin
  txd_q <= vif.txd;
  if (vif.rst)                run_len <= 1_000_000;  // reset = long idle
  else if (vif.txd !== txd_q) run_len <= 1;          // level changed: restart count
  else                        run_len <= run_len + 1;
end
```

`run_len` counts how many clocks `txd` has stayed at its current level. When
`txd` changes, the property checks the **old** run was at least 7/8 of a bit
(`min_bit_clks()`). In a correct UART every high or low stretch is a whole
number of bits, so it's always ≥ 1 bit. The 1/8 tolerance allows for the fixed
design's 16-tick granularity.

`min_bit_clks()` is a **function** on purpose: an `always @(*)` that reads
`vif.bit_ns` (a `real` in an interface) didn't re-evaluate when the driver
changed the rate in Verilator, so the limit stayed 0 and the assertion could
never fail. If an assertion never fires, check that it **can** fire.

---

# Part 8: Functional coverage

## 8.1 Why

All tests PASS on `rtl_fixed/`. **So what?** Maybe the random stimulus never sent
`0xFF` at 57600 baud. Maybe no RX frame ever had a bad stop bit. A PASS only
covers what was actually tried. **Coverage records what was tried**, so you
can show the important cases happened.

> **Code coverage** ("did every RTL line run?") is automatic. **Functional
> coverage** ("did every *scenario in the spec* happen?") you write yourself,
> from the verification plan. That's what `uart_coverage.sv` is.

## 8.2 The parts of a covergroup

```systemverilog
covergroup cg_traffic with function sample(bit is_rx, bit [7:0] data,
                                           bit [1:0] baud_sel, int unsigned gap);
  cp_data: coverpoint data {             // a COVERPOINT watches one value
    bins all_zero = {8'h00};             // a BIN is one "box" to tick
    bins alt_55   = {8'h55};
    bins low      = {[8'h01:8'h7F]};     // a range in one bin
    ...
  }
  x_dir_baud: cross cp_dir, cp_baud;     // a CROSS = every combination
endgroup
```

- **covergroup:** a container. `with function sample(...)` means *you* call
  `cg.sample(...)` with the values. Here the driver does it once per
  transaction (`tb/uart_driver.sv:32` → `uart_coverage.sample`).
- **coverpoint:** one variable to watch.
- **bin:** one box. It's "hit" when a sampled value falls inside it. Coverage %
  = bins hit / total bins.
- **cross:** every combination of two coverpoints' bins. `cp_dir` (2 bins)
  × `cp_baud` (4 bins) = 8 cross bins: "TX at 9600", "RX at 9600", … A cross
  catches "we tested every rate, but only for TX".

## 8.3 The bins in this testbench

**`cg_traffic`** (every transaction):

| Coverpoint | Bins | Why |
|---|---|---|
| `cp_dir` | tx, rx | both paths exercised |
| `cp_data` | 00, FF, 55, AA, low, high | corner patterns + general values |
| `cp_baud` | 9600, 19200, 38400, 57600 | every rate |
| `cp_gap` | back_to_back (0–2), short_idle (3–200), long_idle (201–12000) | back-to-back frames *and* random start times (needed for the TX bug, Part 9) |
| `x_dir_baud` | 8 | every rate in both directions |
| `x_dir_data` | 12 | corner bytes in both directions |
| `x_dir_gap` | 6 | back-to-back in both directions |

**`cg_rx_sender`** (RX transactions only):

| Coverpoint | Bins | Why |
|---|---|---|
| `cp_rate_err` | slow_big, slow_small, exact, fast_small, fast_big | receiver tolerance on both sides |
| `cp_stop` | good, bad | the framing-error path |

## 8.4 Reading coverage

At the end of each run:

```
  coverage    : cg_traffic 100.0 %, cg_rx_sender 85.7 %
```

Typical numbers, and why they make sense:

| Test | cg_traffic | cg_rx_sender | Why |
|---|---|---|---|
| `tx_test` | 65.9 % | 0 % | no RX at all, so every RX bin is empty |
| `rx_test` | 65.9 % | 85.7 % | no TX; `bad` stop bin needs `error_test` |
| `random_test` | 100 % | 85.7 % | the `bad` stop bin needs `error_test` |
| `error_test` | 100 % | 100 % | covers everything |

**Coverage below 100 % is not automatically bad.** It's a question: "is this
hole expected?" `tx_test` not covering RX is expected. If `error_test` showed
`bad = 0`, that would be a real hole: the knob is broken.

**To find the exact holes**, every run writes `coverage.dat` (because of
`--coverage-user` in the build command):

```bash
verilator_coverage --annotate-min 1 --annotate cov_report coverage.dat
less cov_report/uart_coverage.sv
```

Each bin line gets its hit count. `%000000` means **never hit**:

```
 000015       bins good = {0};
%000000       bins bad  = {1};          <- the hole (random_test)
```

## 8.5 Coverage found a real testbench problem

The first version had no weight on `dir` and a plain `rate_err inside {[-200:200]}`.
The annotated report showed:

```
 000004       bins tx = {0};           <- only 4 TX out of 30!
 000026       bins rx = {1};
%000000       bins exact = {0};        <- 1 value out of 401: never hit
```

The fix was two `dist` constraints (`uart_transaction.sv:27` and `:50`). This
is the **coverage-closure loop** every DV engineer runs:

```
run tests → read coverage → find a hole → fix the constraint (or add a test) → run again
```

---

# Part 9: What the testbench found

The same testbench, unchanged, on both RTL versions:

| | `rtl/` (original) | `rtl_fixed/` |
|---|---|---|
| `tx_test` | FAIL | PASS |
| `rx_test` | FAIL | PASS |
| `random_test` | FAIL | PASS |
| `error_test` | FAIL | PASS, 100 % coverage |

## Bug 1: TX start bit too short (found by assertion **and** scoreboard)

```
  3611.35 us DRV  TX data=0xe9 baud_sel=1 gap=8656 ...
  3923.73 us SVA  FAIL txd level lasted 1751 clks, a bit is ~2604 clks
  4383.48 us SCB  PASS txd 0xe9                        <- scoreboard happy!
```

**Why:** the original baud generator ticks once per bit, all the time. The
transmitter enters START and leaves it on the **next** tick, which can come
anywhere from 1 clock to 1 bit later. So the start bit is 0–1 bit long, and
every later bit is early by the same amount.

**Look at the log:** the start bit was 0.67 bit. The ideal receiver (monitor)
samples at the middle of each bit, still landed inside the right bits, and the
scoreboard said PASS. **Only the assertion caught it.** With a shorter
start bit, the scoreboard also fails:

```
 17794.99 us DRV  TX data=0xff baud_sel=1 gap=11968 ...
 18159.47 us SVA  FAIL txd level lasted 1044 clks, a bit is ~2604 clks
 18633.36 us SCB  FAIL txd: expected 0xff, got 0xff (bad start/stop bit)
```

0.4 bit: by the middle of the start bit, the line was already high again.

**Why random stimulus mattered:** the bug only shows when `tran_start` lands
at a random point between ticks. With short gaps only, the start request came
right after the previous frame's last tick and the start bit was almost full
length. Widening the gap range to "several bit times" (`c_gap`) exposed it.

**Fix (`rtl_fixed/transmitter.v`):**
- The baud generator ticks at 16× the rate.
- The transmitter starts the start bit immediately and counts 16 ticks for
  every bit.
- `txd` is now a flip-flop, so it can't glitch.

## Bug 2: RX samples at the bit edge (found by scoreboard)

```
 29756.18 us DRV  RX data=0xaa baud_sel=0 gap=1 rate_err=0.26% ...
 31006.11 us SCB  FAIL o_data: expected 0xaa, got 0xd5
```

`0xAA = 1010_1010`, `0xD5 = 1101_0101`: the bits are shifted by one position.
The receiver samples whenever the free-running tick happens to come, which can
be right at a bit **edge**. Even a 0.26 % rate error then drifts the sample
into the neighbouring bit.

**Fix (`rtl_fixed/reciever.v`):** 16× oversampling. Find the start bit's
falling edge, wait half a bit, check it's still low, then sample every 16
ticks, which is the **middle** of each bit. That tolerates more than ±2 %.

## Bug 3: garbage byte after a bad stop bit (found by scoreboard, `error_test`)

When the stop bit is 0, the original receiver returns to IDLE while the line
is **still low**. The next tick sees "low" and takes it as a new start bit, so
it outputs a byte that was never sent: `SCB FAIL unexpected byte on o_data`.
**Fix:** after a bad stop bit, wait until the line goes high again.

## Also fixed (found by design review, not by a test)

| Problem | Fix |
|---|---|
| `rxd` goes straight into FSM logic (metastability risk) | 2-flop synchronizer |
| An idle-line glitch can start a frame | Re-check the start bit at its middle |
| `txd` is decoded combinationally (can glitch) | `txd` is a register |
| Baud generator has a sync reset, the rest async | async everywhere |

`rtl/` is unchanged (it matches the taped-out GDS). All fixes are in
`rtl_fixed/`, **with the same ports**, so the same testbench runs on both.

---

# Part 10: Running, reading, debugging

## 10.1 The build command, flag by flag

```bash
verilator --binary --timing --assert --coverage-user --trace-fst --no-sched-zero-delay -j 0 \
  -Wno-fatal -Wno-lint -Wno-style --top-module tb_top -Itb \
  ../rtl/*.v tb/uart_if.sv tb/uart_assertions.sv tb/tb_top.sv -o sim
```

| Flag | Why |
|---|---|
| `--binary` | build a ready-to-run executable (`obj_dir/sim`) |
| `--timing` | support `#delays`, `@events`, `wait` (needed by every testbench) |
| `--assert` | turn assertions on (off by default in Verilator!) |
| `--coverage-user` | collect covergroups into `coverage.dat` |
| `--trace-fst` | allow waveform dumping (`+WAVES`) |
| `--no-sched-zero-delay` | speed-up: we never use `#0` |
| `-j 0` | compile with all CPU cores |
| `-Wno-fatal -Wno-lint -Wno-style` | warnings don't stop the build, and lint/style noise is hidden |
| `--top-module tb_top` | the top of the hierarchy |
| `-Itb` | where to find the `` `include``d class files |
| `../rtl/*.v` | the DUT. Change to `../rtl_fixed/*.v` for the fixed one |
| `tb/uart_if.sv tb/uart_assertions.sv tb/tb_top.sv` | the 3 non-class files; `tb_top` `` `include``s the classes |
| `-o sim` / `--Mdir obj_fixed` | executable name / build directory |

Why `` `include`` instead of a package: a package is the "proper" way to group
classes in big projects. For 9 classes, includes are simpler: the order in
`tb_top.sv` is the dependency order (a class must be declared before it's used).

## 10.2 Reading the output

```
Running random_test
TEST: 100 transactions
     0.09 us DRV  RX data=0x50 baud_sel=0 gap=7176 rate_err=-1.07% bad_stop=0
  1132.95 us SCB  PASS o_data 0x50
  1300.61 us DRV  RX data=0xff baud_sel=3 gap=2 rate_err=1.58% bad_stop=0
  1499.51 us SCB  PASS o_data 0xff
  ...
==================== SUMMARY ====================
  scoreboard  : 100 passed, 0 failed
  assertions  : 0 failures
  coverage    : cg_traffic 100.0 %, cg_rx_sender 85.7 %
  TEST PASSED
=================================================
```

- `DRV` = the driver starts a transaction (all its random fields are shown)
- `SCB PASS/FAIL` = a comparison
- `SVA FAIL` = an assertion fired
- **TEST PASSED** needs: no scoreboard failures, no assertion failures, and at
  least one pass. A test that checked nothing must not pass.

## 10.3 Debugging a failure: the routine

1. **Find the first failure** (`SCB FAIL` or `SVA FAIL`). Ignore the rest; they're
   often knock-on effects.
2. **Read the `DRV` line just before it.** That's the transaction that broke.
   Note `baud_sel`, `gap`, `rate_err`.
3. **Rerun the same seed with waves:**
   `./obj_dir/sim +TEST=tx_test +verilator+seed+1 +WAVES`
4. **Open them:** `gtkwave waves.fst`. Add `clk`, `vif.txd`, `vif.tx_busy`,
   `vif.tran_start`, `dut.baud`, and the DUT's `state`. Jump to the failure time.
5. **Decide: DUT bug or testbench bug?** Check against the spec (Part 1),
   not against what the RTL does. Both kinds happened while building this
   testbench (Part 6.2).
6. After a fix, **rerun the same seed** (it must pass now), **then other seeds**.

---

# Part 11: How to extend it

### Add a new test: "57600 baud, back-to-back only"

1. Add knobs to `uart_transaction` and `uart_generator`, and constraints:

```systemverilog
// uart_transaction.sv
bit fast_only = 0;
constraint c_fast { if (fast_only) { baud_sel == 3; gap inside {[0:2]}; } }
```

   Note: `c_gap` already has a `dist` on `gap`. In Verilator a `dist` acts like
   a hard pick, so make `c_gap` conditional too: `if (!fast_only) gap dist {...};`.

2. In `uart_generator.sv`, declare the knob next to the others
   (`bit fast_only = 0;`) and copy it in `run()` before `randomize()`:
   `tr.fast_only = fast_only;`
3. Add the test class to `uart_test.sv`:

```systemverilog
class fast_test extends uart_test;
  function new(virtual uart_if vif); super.new(vif); endfunction
  virtual function void configure(); env.gen.fast_only = 1; endfunction
endclass
```

4. Add one line to the `case` in `tb_top.sv`:
   `"fast_test": begin fast_test t = new(vif); test = t; end`
5. Rebuild and run `+TEST=fast_test`.

### Add an assertion: "`tx_busy` stays high for at least 9 bits"

```systemverilog
// uart_assertions.sv: count busy clocks like run_len, then:
A_FRAME_LENGTH: assert property ($fell(vif.tx_busy) |-> busy_len >= int'(9 * vif.bit_ns / CLK_NS))
  else fail("frame shorter than 9 bits");
```

Then **prove it can fail**: break the RTL on purpose (e.g. make DATA send 7
bits) and check that it fires. An assertion that has never failed might be
checking nothing.

### Add a coverpoint: "TX data with bit 0 = 1"

```systemverilog
cp_d0: coverpoint data[0] iff (!is_rx) { bins zero = {0}; bins one = {1}; }
```

`iff (cond)` only counts the sample when `cond` is true.

---

# Part 12: Cheat sheet and interview questions

### The whole testbench in 8 lines

```
tb_top:      clock + uart_if + DUT + assertions; picks the test from +TEST
test:        sets knobs (configure), calls env.run()
env:         builds gen/drv/mon/scb/cov, connects mailboxes, reset, fork, wait, report
generator:   new + randomize() with constraints  → gen2drv
driver:      gen2drv → pins (clocking block for sync pins, #ns for rxd) → drv2scb, cov.sample
monitor:     pins → transactions (ideal receiver on txd, mon_cb on o_data) → mon2scb
scoreboard:  per-direction queues of expected, compare in order, end-of-test check
assertions:  7 properties on every clock, black-box on vif
```

### Interview questions you can now answer

**Q: Why do classes use a *virtual* interface?**
Classes are dynamic and can't have ports or instantiate modules. A virtual
interface is a handle to the static interface instance, passed in through `new()`.

**Q: What does a clocking block do?**
It defines when the testbench samples (`#1step`, just before the edge, the same
values the DUT flops see) and drives (`#1` after the edge). That removes races
between the testbench and the DUT.

**Q: Why are `txd`/`rxd` not in the clocking block here?**
They're asynchronous serial lines timed in bit periods. The RX driver models a
remote device with its own clock, and the TX monitor models an ideal receiver.
Both work in nanoseconds.

**Q: `:=` vs `:/` in `dist`?**
`:=` gives the weight to each value in a range. `:/` splits the weight across
the range.

**Q: `|->` vs `|=>`?**
Same clock vs next clock. `a |=> b` is the same as `a |-> ##1 b`.

**Q: Your test passes. Are you done?**
No. Check coverage: a pass only covers what was actually tried. Also check
that assertions *can* fail (break the RTL on purpose and watch them fire).

**Q: Why is the expected value taken from the driver and not the monitor's input?**
The driver knows what it intended to send. Taking it from an independent path
means a DUT bug can't also corrupt the expectation.

**Q: Tell me about a bug your testbench found that a simple loopback test misses.**
The TX start bit could be as short as 1 clock. In loopback, TX and RX share
the same baud tick, so the receiver "agrees" with the broken timing and the
byte comes back fine. My monitor is an independent ideal receiver running at the
spec rate, and an assertion checks every level lasts at least one bit. It only
showed up once the random idle gap was long enough to place `tran_start`
anywhere between baud ticks.

**Q: Tell me about a testbench bug you hit.**
Two clocking-block races: (1) sampling `o_data` with `@(mon_cb)` right after
`@(posedge o_data_valid)` returned the previous byte; (2) starting to drive
through `drv_cb` in the middle of a clock cycle collapsed a 1-clock pulse to
nothing. Plus a coverage hole that exposed a skewed random distribution.
