# How the Original UART Works (`rtl/`)

This explains **your original design**, the RTL in `rtl/`, exactly as it was
before any verification changes. Nothing here describes `rtl_fixed/`. Where a
behaviour later turned out to be a problem, it's marked **⚠ Note** with a link
to [`verification/GUIDE.md` Part 9](../verification/GUIDE.md#part-9-what-the-testbench-found), but the focus is on *how the design works*.

Files:

| File | Module | Job |
|---|---|---|
| `rtl/UART.v` | `uart` | top level, connects the three blocks |
| `rtl/baud_rate_selector.v` | `baud_sel_gen` | makes the baud tick from the 50 MHz clock |
| `rtl/transmitter.v` | `transmitter` | parallel byte → serial `txd` |
| `rtl/reciever.v` | `reciever` | serial `rxd` → parallel byte |

---

## 1. UART in 60 seconds

UART sends bytes over **one wire with no clock**. Both sides agree on a speed
(the **baud rate**, bits per second) in advance.

The line sits **high** when idle. Each byte is a **frame** of 10 bits:

```
idle  start  d0  d1  d2  d3  d4  d5  d6  d7  stop  idle
 1      0    ── data, LSB first ──────────   1     1
‾‾‾‾‾‾\____/‾‾‾\___/‾‾‾ ... ‾‾‾\___/‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾
       ◄─────────────── 10 bit periods ───────────►
```
- **Start bit (0):** the high→low edge tells the receiver "a byte starts now"
- **8 data bits:** least significant bit first
- **Stop bit (1):** returns the line high, ready for the next frame

This format is called **8N1**: 8 data bits, No parity, 1 stop bit.

At 9600 baud, one bit = 1/9600 s = **104.17 µs**. With a 50 MHz clock (20 ns)
that's **5208.3 clock cycles per bit**, so the design needs a way to produce
an event every ~5208 clocks. That's the baud generator's job.

---

## 2. Top level: `uart` (`rtl/UART.v`)

```
                ┌──────────────────────── uart ─────────────────────────┐
 baud_sel[1:0] ─┤                                                       │
 enable_baud  ──┤ baud_sel_gen ──── baud (wire) ───┬──► transmitter ────├─► txd
 clk, rst     ──┤                                  │      ▲  ▲          ├─► tx_busy
                │                                  │      │  │          │
 trans_data[7:0]┼──────────────────────────────────┼──────┘  │          │
 tran_start   ──┼──────────────────────────────────┼─────────┘          │
                │                                  └──► reciever ───────├─► o_data[7:0]
 rxd          ──┼─────────────────────────────────────────▲             ├─► o_data_valid
                └───────────────────────────────────────────────────────┘
```

| Port | Dir | Meaning |
|---|---|---|
| `clk` | in | 50 MHz system clock |
| `rst` | in | active-high reset |
| `baud_sel[1:0]` | in | 00 = 9600, 01 = 19200, 10 = 38400, 11 = 57600 |
| `enable_baud` | in | 1 = baud generator runs |
| `trans_data[7:0]` | in | byte to transmit |
| `tran_start` | in | request to send `trans_data` |
| `txd` | out | serial output line |
| `tx_busy` | out | 1 while a frame is being sent |
| `rxd` | in | serial input line |
| `o_data[7:0]` | out | last received byte |
| `o_data_valid` | out | 1-clock pulse when `o_data` holds a new byte |

The top level contains no logic of its own. Note that **one `baud` wire feeds
both** the transmitter and the receiver (`UART.v:16, 29, 37`). Both directions
run off the *same* tick. That matters in §6.

---

## 3. Baud generator: `baud_sel_gen` (`rtl/baud_rate_selector.v`)

### 3.1 The idea: a phase accumulator

The simple approach would be a counter that counts to 5208 and wraps. But
5208.3 isn't a whole number, so a plain counter gives a rate that's slightly
off, and you'd need a different count limit for each baud rate.

Instead, the design uses a **fractional-N phase accumulator**:
- a 24-bit register, `accumulator`
- every clock: `accumulator = accumulator + M`
- when the addition **overflows** past 2²⁴ (16,777,216), output a 1-clock tick

Overflow happens on average every 2²⁴ / M clocks, so

```
tick rate = f_clk × M / 2^24     →     M = baud × 2^24 / f_clk
```

### 3.2 The M values (`baud_rate_selector.v:7-25`)

| baud_sel | baud | M = baud × 2²⁴ / 50 MHz | M in the code (binary → decimal) | actual rate | error |
|---|---|---|---|---|---|
| 00 | 9600  | 3221.23  | `..110010010101` = **3221**  | 9599.33 | −70 ppm |
| 01 | 19200 | 6442.45  | `..1100100101010` = **6442** | 19198.7 | −70 ppm |
| 10 | 38400 | 12884.9  | `..11001001010101` = **12885** | 38400.3 | +8 ppm |
| 11 | 57600 | 19327.35 | `..100101101111111` = **19327** | 57598.9 | −18 ppm |

The errors are tiny (70 ppm = 0.007%). UART tolerates around ±2–3%, so the
generator's **rate** is accurate. The binary constants match the comments.

### 3.3 Worked example (9600 baud, M = 3221)

```
clock  accumulator before   + M     sum          overflow?   baud next cycle
  0          0              3221    3221           no            0
  1       3221              3221    6442           no            0
 ...
5208   16,774,968           3221  16,778,189      YES (≥ 2^24)   1   ← tick
5209          973           3221     4,194         no            0
 ...
```
After a wrap, the leftover (973 here, since 16,778,189 − 16,777,216 = 973) carries into the next cycle. That
leftover is the "fraction" that makes the **average** spacing exactly
2²⁴/3221 = 5208.68 clocks. Individual gaps are 5208 or 5209 clocks, mixed so
the average comes out right.

### 3.4 Code walkthrough

```verilog
always @(baud_sel)            // combinational: picks M
  case (baud_sel) 2'b00: m = 3221; ... default: m = 0; endcase
```
A combinational lookup. The `case` covers all four values, so no latch is inferred.

```verilog
always @(posedge clk) begin           // NOTE: no "or posedge rst" → synchronous reset
  if (rst) begin accumulator <= 0; baud_reg <= 0; end
  else if (enable_baud) begin
    accumulator <= accumulator + m;            // 24-bit: wraps automatically
    if ((accumulator + m) >= 2**24)            // did this add overflow?
      baud_reg <= 1; else baud_reg <= 0;
  end
  else baud_reg <= 0;                          // disabled: no ticks, accumulator holds
end
assign baud = baud_reg;
```
- `accumulator <= accumulator + m` keeps only 24 bits, so it wraps by itself.
- The overflow check works because `2**24` is a 32-bit integer, so Verilog
  evaluates `accumulator + m` at 32 bits and the carry isn't lost.
- `baud_reg` is a **flop**, so `baud` is a clean 1-clock pulse, one cycle after
  the overflowing add.
- When `enable_baud = 0`, the tick stops and the accumulator freezes.

**⚠ Note:** this block uses a **synchronous** reset; the transmitter and receiver
use **asynchronous** reset (BUG-005, low severity).

---

## 4. Transmitter: `transmitter` (`rtl/transmitter.v`)

### 4.1 Structure: the classic two-process FSM

- **Process 1 (sequential, `transmitter.v:30-48`):** the state register plus the
  data and counter registers. Updated on the clock edge.
- **Process 2 (combinational, `always @(*)`, `transmitter.v:51-78`):** decides
  `next_state` and the outputs `txd` and `tx_busy` from the current state.

Registers: `state[1:0]`, `tx_buffer[7:0]` (the byte being sent), `counter[2:0]`
(which data bit, 0–7), `baud_d` (for edge detection).

### 4.2 The tick edge detector (`transmitter.v:21-27`)

```verilog
always @(posedge clk or posedge rst) baud_d <= rst ? 0 : baud;
wire baud_tick = baud & ~baud_d;      // high only on the first cycle baud is high
```
A standard rising-edge detector. It turns any high level on `baud` into a
1-clock pulse. Since `baud` is already a 1-clock pulse from the generator,
`baud_tick` equals `baud` here. It's harmless, and it would protect the TX if
the tick were ever wider.

### 4.3 The FSM

```
           tran_start                 baud_tick
  ┌──────┐ ────────► ┌───────┐ ─────────────────► ┌──────┐
  │ IDLE │           │ START │                    │ DATA │──┐ baud_tick &&
  │txd=1 │           │ txd=0 │                    │txd=  │  │ counter<7:
  └──────┘ ◄──────── └───────┘                    │buf[c]│◄─┘ counter++
      ▲   baud_tick                               └──────┘
      │                ┌──────┐   baud_tick && counter==7    │
      └────────────────│ STOP │◄─────────────────────────────┘
          baud_tick    │txd=1 │
                       └──────┘
  tx_busy = (state != IDLE)
```

| State | `txd` | Leaves when | Goes to |
|---|---|---|---|
| IDLE (00) | 1 | `tran_start` = 1 | START |
| START (01) | 0 (start bit) | `baud_tick` | DATA |
| DATA (10) | `tx_buffer[counter]` | `baud_tick` and `counter == 7` | STOP |
| STOP (11) | 1 (stop bit) | `baud_tick` | IDLE |

### 4.4 What happens on each clock edge (`transmitter.v:30-48`)

```verilog
state <= next_state;
if (state == IDLE && next_state == START) begin   // the moment a frame is accepted
  tx_buffer <= trans_data;                        // capture the byte
  counter   <= 0;
end
else if (state == DATA && baud_tick)
  counter <= counter + 1;                         // move to the next bit
```
- The byte is **captured once**, at the IDLE→START transition. Changing
  `trans_data` afterwards doesn't affect the frame being sent.
- `tran_start` is only looked at in IDLE, so a `tran_start` while busy is ignored.
- `counter` steps 0→7 during DATA. `txd = tx_buffer[counter]` gives LSB first.

### 4.5 Timeline: sending 0xA5 (`1010_0101`)

LSB first means the wire carries `1,0,1,0,0,1,0,1`. Here `T` = one bit period and
`tick` = a baud pulse. The ticks run all the time, independent of `tran_start`.

```
clk edge:   E0          tick1        tick2   ...        tick8         tick9        tick10
            tran_start=1
state:   IDLE│ START ───│ DATA c=0 ──│ c=1 ──  ...  c=7 ─│ STOP ───────│ IDLE
txd:      1  │   0      │   1 (d0)   │ 0 (d1)  ...  1(d7)│   1         │ 1
tx_busy:  0  │   1 ................................................... │ 0
            ◄── S ────►◄──── T ────►◄── T ──►  ...      ◄──── T ─────►
```
- **Data bits and stop bit:** each lasts exactly the time between two ticks = one bit ✓
- **Start bit:** lasts from `tran_start` to the **next** tick. That gap `S` can be
  anywhere from 1 clock to a full bit, depending on where the free-running tick
  happens to be.

**⚠ Note:** that variable start-bit length is BUG-001. A receiver that times from
the falling edge expects the start bit to last a full `T`. See §6 for why
your loopback test didn't notice.

### 4.6 Outputs are combinational
`txd` and `tx_busy` are computed in `always @(*)` from `state`, `counter` and
`tx_buffer`, rather than coming straight from a flop. It works in simulation,
but the pin can glitch briefly when several state bits change at once
(**⚠ Note:** BUG-008, low severity).

---

## 5. Receiver: `reciever` (`rtl/reciever.v`)

### 5.1 Structure: a one-process FSM
Everything is in one `always @(posedge clk or posedge rst)` block (asynchronous
reset). Registers: `r_state[2:0]`, `r_bit_count[2:0]`, `r_data_buffer[7:0]`,
plus the outputs `o_data[7:0]` and `o_data_valid`.

### 5.2 States (`reciever.v:11-15`)

| Encoding | State | Used? |
|---|---|---|
| 000 | `STATE_IDLE` | yes |
| 001 | `STATE_START_BIT` | **declared, never entered** |
| 010 | `STATE_DATA_BITS` | yes |
| 011 | `STATE_STOP_BIT` | yes |
| 100 | `STATE_CLEANUP` | yes |

### 5.3 The FSM

```
            rxd==0 && baud_tick               baud_tick && bit_count==7
 ┌────────┐ ──────────────────► ┌───────────┐ ─────────────────────────► ┌──────────┐
 │  IDLE  │                     │ DATA_BITS │◄─┐ baud_tick:              │ STOP_BIT │
 └────────┘                     └───────────┘  │ buffer[bit_count]<=rxd  └──────────┘
   ▲   ▲                              └────────┘ bit_count++                │      │
   │   │   rxd==0 at stop (framing error: byte dropped)                     │      │
   │   └────────────────────────────────────────────────────────────────────┘      │
   │                         ┌─────────┐   rxd==1 at baud_tick                     │
   └─────────────────────────│ CLEANUP │◄──────────────────────────────────────────┘
     (always, next clock)    │ o_data<=buffer, o_data_valid<=1 │
                             └─────────┘
```

### 5.4 Each state in detail (`reciever.v:30-87`)

**IDLE (`:35-46`).** On every tick, look at `rxd`. If it's 0, assume a start bit
and go straight to DATA_BITS with `r_bit_count = 0`. If it's 1, stay.

**DATA_BITS (`:48-61`).** On each tick, store the line value:
`r_data_buffer[r_bit_count] <= rxd`. Bit 0 goes in first, which matches LSB-first.
After the 8th bit (`r_bit_count == 7`), go to STOP_BIT.

**STOP_BIT (`:63-75`).** On the next tick, check the stop bit. `rxd == 1` →
CLEANUP (good frame). `rxd == 0` → framing error → back to IDLE, and the byte is
discarded.

**CLEANUP (`:77-82`).** One clock: copy the buffer to `o_data`, set
`o_data_valid <= 1`, return to IDLE. No tick is needed.

**Valid pulse clearing (`:30-32`).** At the top of the block:
`if (o_data_valid) o_data_valid <= 0;`. The cycle after CLEANUP sets it, this
clears it, so `o_data_valid` is a **1-clock pulse**. In the CLEANUP cycle itself
both statements could run, and the later one (`<= 1` in CLEANUP) wins, which is
standard non-blocking assignment behaviour.

### 5.5 When are bits sampled?
The receiver samples `rxd` **once per bit, on the tick**. It doesn't
oversample, and it doesn't try to find the middle of the bit. In which part of
the bit the sample lands depends on where the tick falls relative to the
incoming edges.

**⚠ Note:**
- With an external sender, the tick can land near a bit edge, so a small clock
  difference makes it read the wrong bit (BUG-002).
- A low glitch that happens to coincide with a tick starts a false frame (BUG-003).
- A framing error is dropped with no output (BUG-004).
- `rxd` has no synchronizer (BUG-006).
- `STATE_START_BIT` is unused (BUG-007).

---

## 6. How TX and RX line up in your loopback test

Your top-level testbench (`testbench/tb_uart.v`) connects `rxd = txd`. Here's
why that works, tick by tick. Both blocks see the **same** `baud` pulse.

```
          tick k        tick k+1      tick k+2   ...   tick k+8      tick k+9     +1 clk
TX state: START │→ DATA c0 │→ c1       │→ c2      ...  │→ STOP       │→ IDLE
txd:       0    │   d0     │   d1      │   d2     ...  │   1         │   1
RX state: IDLE  │→ DATA    │ DATA      │ DATA     ...  │→ STOP       │→ CLEANUP │→ IDLE
RX does:  sees 0│          │ store d0  │ store d1 ...  │ store d7    │ stop=1 ✓ │ valid=1
```
1. **Tick k:** TX is in START (`txd = 0`). RX is in IDLE, sees `rxd = 0` on this
   tick → DATA_BITS. TX moves to DATA on the same edge.
2. **Tick k+1:** RX samples `rxd`. It still holds **d0**, because flops sample
   the value from just *before* the edge, and TX only changes `txd` *after* the
   edge. RX stores d0 and TX moves on to d1.
3. The same thing repeats for d1…d7, then the stop bit.

So the receiver samples each bit **at the exact edge where the transmitter
changes it**. This works in loopback only because TX and RX change on the
**same clock edge**, driven by the **same tick**:
- The short start bit (§4.5) doesn't matter, because RX also starts on that tick.
- The edge sampling (§5.5) doesn't matter, because there's no drift between two
  different clocks.

That's why `tb_uart.v` passed. A separate device on the other end of the wire,
with its own clock, sees the timing problems. The verification environment
models exactly that, using an independent "ideal receiver" and an asynchronous
sender.

---

## 7. The original testbenches (`testbench/`)

| File | What it does |
|---|---|
| `tb_baud_sel_gen.v` | runs the baud generator; you check the tick spacing in the waveform |
| `tb_transmitter.v` | drives `baud` and `tran_start` directly and watches `txd` |
| `tb_reciever.v` | drives a serial pattern on `rxd` and watches `o_data` |
| `tb_uart.v` | loopback `rxd = txd`; sends 0xA5 and 0x3C, prints the received byte |

These are **directed** testbenches. You choose each input by hand and check the
result by reading prints and waveforms. That's the normal way to bring a design
up, and it showed that the basic path works. What it can't do is check
automatically, try thousands of random cases, model a different clock on the
other end, or tell you what you haven't tested. Those are the things the
`verification/` environment adds.

---

## 8. Implementation results (from the README)

| Item | Value |
|---|---|
| Technology | SkyWater 130 nm, `sky130_fd_sc_hd` |
| Clock | 50 MHz (20 ns), `pnr/uart_sky130.sdc` |
| Critical path | 7.253 ns |
| Setup slack | +12.747 ns (meets timing) |
| Area | ~3,462 µm², 44% core utilization |
| Yosys generic synthesis (re-run here) | 266 cells, 63 flip-flops |

Timing-clean and functionally correct are separate questions. STA showed the
logic is fast enough for 50 MHz. It can't tell you whether the start bit is the
right length. That's a functional property, which is what verification checks.

---

## 9. Questions you should be able to answer about your own design

1. **Why a phase accumulator instead of a counter?**
   5208.3 clocks/bit isn't an integer. The accumulator's fractional carry makes the
   *average* rate exact (−70 ppm), and changing rate only means changing `M`.
2. **How did you compute M?** `M = baud × 2²⁴ / f_clk`, rounded. For example 3221 for 9600.
3. **Why 24 bits?** Resolution: `f_clk / 2²⁴` ≈ 3 Hz per step of M, so the rate
   error stays tiny.
4. **What does the edge detector in the TX do?** It makes a 1-clock pulse from
   `baud`. Here `baud` is already 1 clock wide, so it's redundant but safe.
5. **When is `trans_data` captured?** At IDLE→START, once. Later changes are ignored.
6. **Why is `o_data_valid` one clock wide?** CLEANUP sets it; the next cycle the
   `if (o_data_valid) o_data_valid <= 0` clears it.
7. **What happens on a bad stop bit?** RX returns to IDLE; the byte is dropped with no flag.
8. **Why does loopback work even though the timing isn't ideal?** TX and RX use the
   same tick and change on the same edge, so their errors cancel (§6).
9. **Two-process vs one-process FSM?** TX: separate state register and
   combinational next-state/output logic. RX: everything in one clocked block, so
   its outputs are registered. Know the trade-offs: registered outputs are
   glitch-free but a cycle later.
10. **What would you change?** 16× oversampling with mid-bit sampling, a full-length
    start bit, a framing-error output, a 2-flop `rxd` synchronizer, one reset style.
    This is what `rtl_fixed/` does. See [`verification/GUIDE.md` Part 9](../verification/GUIDE.md#part-9-what-the-testbench-found).
