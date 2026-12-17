# Clock-domain crossing: how to use the shared modules

> **Board change (December 2026):** the design now targets the RZ-EasyFPGA A2.2 (Cyclone IV E EP4CE6E22C8). The clock-crossing rules here still apply; DE10-Lite pin names are historical. Current state: [STATUS.md](STATUS.md), pins and wiring: [CYCLONE_IV_PORT.md](CYCLONE_IV_PORT.md), figures: [PERFORMANCE.md](PERFORMANCE.md).

**Owner:** Omar · **Applies to:** everyone · **Handbook:** Sections 3.9 and 8.7

The design has six clocks. Any signal that is made by a register on one clock and read by a register on another clock is a **clock-domain crossing (CDC)**. If you get it wrong, it can pass every simulation and still fail on the board a few times a minute. These rules make it impossible to get wrong if you follow them exactly.

| Clock | Frequency | Where it comes from | Who uses it |
|---|---|---|---|
| `clk_sys` | 50 MHz | `MAX10_CLK1_50` pin | Almost everything |
| `clk_eth_tx` | 25 MHz | PLL `c0` | Zeyad's `mii_tx` (send side) |
| `clk_eth_rx` | ~25 MHz | The other board, on `GPIO[20]` | Omar's `mii_rx` (link side only) |
| `clk_pix` | 25 MHz | PLL `c1` | Adham's `vga_timing`, `frame_buffer_rx` read side; Andrew's `preview` |
| `clk_sdram` | 100 MHz | PLL `c2` (`c3` is the same clock shifted by -3 ns, sent to `DRAM_CLK`) | Andrew's SDRAM controller (`SDRAM_MODE = 1` only) |
| `altera_reserved_tck` | up to 6 MHz | USB-Blaster JTAG | The PC dashboard's In-System Sources and Probes (`rtl/ip/hmi_jtag.v`) |

`clk_eth_tx` and `clk_pix` are both 25 MHz, but they are **different clocks**. Treat them as unrelated. `constraints/top.sdc` puts every clock in its own `set_clock_groups -asynchronous` group, so the Timing Analyzer does not time any path between two clocks: the patterns below are what makes those paths safe.

`clk_eth_rx` is special: it comes from the other board and **can stop** (the other board is off, reset or unplugged). Anything clocked by it, including its own `reset_sync`, freezes until it comes back. Section 5 explains what that means for a FIFO.

---

## The four rules

1. **Every clock has its own reset.** Use one `reset_sync` per clock. Never use `rst_sys` inside a `clk_pix` block.
2. **A single bit crosses through `sync_2ff`.** This applies only to a level that stays put for at least 3 clocks of the destination: a switch, a button, a status flag such as `link_up` or `tx_active`.
3. **A one-clock pulse never goes straight into `sync_2ff`.** It can disappear between two destination edges. Use the toggle pattern below.
4. **A multi-bit value never goes through parallel `sync_2ff`s.** The bits arrive on different clocks, so you read a value that never existed. Use one of the following:
   - **A stream of data:** `async_fifo` or Intel's **DCFIFO** (section 6 says which).
   - **A value that changes rarely** (a buffer number, a setting): the hold-and-toggle pattern below.

If your block needs a crossing that is not covered here, stop and message the integration lead (rule 7 of the assignments document).

---

## 1. `reset_sync`: one per clock

Reset asserts immediately when `arst_n` goes low and releases two clocks after it goes high, cleanly on the destination clock.

```verilog
wire arst_n = KEY[0] & pll_locked;   // done once in top.v by Omar/Eyad

wire rst_pix;
reset_sync u_rst_pix (
    .clk    (clk_pix),
    .arst_n (arst_n),
    .rst    (rst_pix)              // active HIGH, synchronous to clk_pix
);
```

Inside your module, use the reset as a synchronous, active-high reset:

```verilog
always @(posedge clk) begin
    if (rst) begin
        count <= 0;
    end else begin
        count <= count + 1;
    end
end
```

Do **not** write `always @(posedge clk or posedge rst)` in your own modules. Only `reset_sync` itself uses an asynchronous reset.

---

## 2. `sync_2ff`: one slow bit

```verilog
wire sw4_s;                                     // SW[4] made safe for clk_sys
sync_2ff #(.RESET_VAL(1'b0)) u_sync_sw4 (
    .clk (clk_sys),
    .rst (rst_sys),
    .d   (SW[4]),                               // from another clock or from a pin
    .q   (sw4_s)                                // use ONLY this in clk_sys logic
);
```

- **Latency:** the output follows the input after 2–3 destination clocks.
- **`RESET_VAL`:** what `q` shows during reset. Use `1'b1` for active-low buttons such as `KEY[1]`.
- **Buttons and switches** are asynchronous too, so every `KEY` and `SW` you read goes through a `sync_2ff`. The only exception is `KEY[0]`, which goes into `reset_sync`.

---

## 3. A pulse across clocks: the toggle pattern

Use this pattern, for example, when `frame_commit` (one `clk_sys` pulse) must reach `clk_pix` logic.

```verilog
// ---- Source clock (clk_sys) ----
reg commit_tog = 1'b0;
always @(posedge clk_sys)
    if (frame_commit) commit_tog <= ~commit_tog;   // one flip per event

// ---- Destination clock (clk_pix) ----
wire commit_tog_s;
sync_2ff #(.RESET_VAL(1'b0)) u_sync_commit (
    .clk (clk_pix), .rst (rst_pix), .d (commit_tog), .q (commit_tog_s));

reg  commit_tog_d = 1'b0;
always @(posedge clk_pix) commit_tog_d <= commit_tog_s;
wire commit_pix = commit_tog_s ^ commit_tog_d;     // one clk_pix pulse per event
```

**Limit:** events must be at least about 4 destination clocks apart. A video frame every 33 ms is fine.

---

## 4. A multi-bit value that changes rarely: hold and toggle

This is for Adham's triple buffer, where the number of the buffer that was just finished (2 bits) must reach `clk_pix`.

1. In the source clock, write the value into a register `done_buf` and **keep it unchanged**.
2. In the same clock, flip a toggle (as in pattern 3).
3. In the destination clock, when the synchronized toggle changes (`commit_pix = 1`), copy `done_buf` into a destination register. By then it has been stable for 3+ destination clocks, so all bits are correct.
4. No SDC line is needed: `set_clock_groups -asynchronous` in `top.sdc` already stops the Timing Analyzer from timing the path from `done_buf` to the destination register. The handshake is what makes that safe.

```verilog
// clk_pix side
reg [1:0] show_buf = 2'd0;
always @(posedge clk_pix)
    if (rst_pix)         show_buf <= 2'd0;
    else if (commit_pix) show_buf <= done_buf;    // done_buf is stable here
```

---

## 5. `async_fifo`: a stream of words between two clocks

```verilog
async_fifo #(
    .WIDTH     (10),            // bits per word
    .ADDR_BITS (5)              // depth = 2^5 = 32 words; ADDR_BITS >= 2
) u_fifo (
    // write side
    .wr_clk   (clk_a),  .wr_rst (rst_a),
    .wr_en    (wr_en),  .wr_data (wr_data),
    .full     (full),   .overflow (overflow),
    // read side
    .rd_clk   (clk_b),  .rd_rst (rst_b),
    .rd_en    (rd_en),  .rd_data (rd_data),
    .empty    (empty)
);
```

How it behaves:

- **Writing:** a word is stored on `posedge wr_clk` when `wr_en = 1` and `full = 0`. If you write while `full = 1`, the word is **dropped** and `overflow` is 1 for that clock. Check `full` before writing.
- **Reading (first-word fall-through):** when `empty = 0`, `rd_data` **already shows** the oldest word. You do not request it first. Set `rd_en = 1` to remove that word at the next `posedge rd_clk`. The next word (if any) then appears on `rd_data`.
- **Pessimistic flags:** `full` and `empty` may stay set a few clocks longer than strictly needed (`tb_async_fifo_stress` measures at most 4 clocks of the side that reads the flag). This is normal and safe. Never try to "correct" it.
- **Both resets** must be applied together. They come from the same `arst_n` through one `reset_sync` per clock, so normally they are. If only one side is reset, the other side sees the pointer jump and reads stale words or overwrites unread ones.
- **A write clock that can stop** (`clk_eth_rx`): its reset cannot take effect until the clock comes back, so the two sides are no longer reset together. Hold the read side in reset for as long as the write side is: pass the write-side reset into the read clock with `sync_2ff #(.RESET_VAL(1'b1))` and OR it into `rd_rst`. `mii_rx` does this (it was bug 1 in `docs/STRESS_TESTS.md`).
- **`ADDR_BITS` below 2** stops the build with an error that names the rule.
- **Where Quartus puts it:** in Quartus 25.1 all three instances in the design (`mii_rx` 32 × 10, `sdram_frame_store` 256 × 29 and 64 × 12) are built as one dual-clock M9K block each (fitter RAM summary, 10 Dec). For a new instance, check that summary: a FIFO that lands in logic costs one register per bit.

Uses in the design, all checked by `tb_async_fifo_stress` with their own width, depth and clocks:

| Instance | Words × bits | Write clock → read clock |
|---|---|---|
| `mii_rx` `u_fifo` | 32 × 10 | `clk_eth_rx` → `clk_sys` |
| `sdram_frame_store` `u_wf` | 256 × 29 (`WR_FIFO_BITS = 8` from `frame_buffer_sdram`) | `clk_sys` → `clk_sdram` |
| `sdram_frame_store` `u_rf` | 64 × 12 | `clk_sdram` → `clk_sys` |
| `rtl/ip/tx_dcfifo.v`, simulation only | 512 × 10 | `clk_sys` → `clk_eth_tx` (Quartus uses Intel's `dcfifo` instead) |

See `tb_async_fifo.v` for a short working example.

## 6. Intel DCFIFO: deep FIFOs (Zeyad's 512-word TX FIFO)

If a FIFO ends up in logic cells, every bit costs a register: a 512 × 10 FIFO would be 5,120 of the 10M50's 49,760 logic elements, about 10 %, before the read multiplexer. For a deep FIFO, use Intel's DCFIFO, which is always built from M9K block RAM. `rtl/ip/tx_dcfifo.v` shows how: it instantiates `dcfifo` directly in Quartus and `async_fifo` in simulation.

1. Quartus: **IP Catalog → Basic Functions → On Chip Memory → FIFO**.
2. Choose the width and depth from your card. When asked whether reading and writing share one clock, answer **No** (separate `rdclk` and `wrclk`).
3. Read access: **"Show-ahead synchronous FIFO mode"**, which behaves the same as our `async_fifo` (first-word fall-through).
4. Tick `rdempty`, `wrfull` and `aclr` (asynchronous clear). Connect `aclr` to `~arst_n` from `top.v`.
5. Keep the default synchronization stages (2 or more). Save the generated file as `rtl/ip/<name>.v` and commit it.

Port names differ from `async_fifo`: `wrreq`/`data`/`wrfull` on the write side, `rdreq`/`q`/`rdempty` on the read side.

---

## Who needs what

| Member | Crossing | Use |
|---|---|---|
| Zeyad | Bytes `clk_sys` → `clk_eth_tx` in `mii_tx` | DCFIFO, 512 × 10 bits, show-ahead (`rtl/ip/tx_dcfifo.v`) |
| Zeyad | Start of frame `clk_sys` → `clk_eth_tx`: since 17 Dec 2026 (cut-through) the DCFIFO's own `rdempty` flag; before, an `eop_tog` toggle | DCFIFO flag (was toggle, pattern 3) |
| Zeyad | `tx_active` back to `clk_sys` | `sync_2ff` |
| Omar | Bytes link clock → `clk_sys` in `mii_rx` | `async_fifo` 32 × 10, read side also reset by the link reset |
| Omar | Link clock running (`link_clk_ok`), FIFO overflow | Toggle every 16 link clocks + `sync_2ff`; sticky flag + `sync_2ff` |
| Adham | Frame buffer RAM: write `clk_sys`, read `clk_pix` | Dual-clock RAM (`rtl/dpram_2clk.v`) |
| Adham | Finished buffer number `clk_sys` ↔ `clk_pix` | Hold and toggle (pattern 4), `flip_tog` / `show_tog` |
| Adham | `link_up`, `SW7` test mode into `clk_pix` | `sync_2ff` |
| Andrew | Pixels `clk_sys` → `clk_sdram`, and back | `async_fifo` both ways (`sdram_frame_store`); line requests by toggle |
| Mahmoud | `KEY[1]`, `SW[6:2]` | `sync_2ff` each (in `top.v`) |
| Eyad | PC dashboard: JTAG source bits into `clk_sys` | `sync_2ff` each (`hmi_status`); the probe word is held still between snapshots |
| Eyad | Nothing else: `udp_ip_tx` and `udp_ip_rx` are in `clk_sys` | — |

## Checklist before you open a pull request

- [ ] Each `always` block uses exactly one clock.
- [ ] Each `always` block uses the reset of its own clock.
- [ ] Every signal from another clock or from a pin goes through `sync_2ff`, `async_fifo`, DCFIFO, or pattern 3/4.
- [ ] No `sync_2ff` carries a pulse or one bit of a bus.
- [ ] Your testbench uses clocks that are **not** exact multiples of each other (for example 20 ns and 43.4 ns), so the edges drift.
- [ ] If a clock in your block can stop, you have checked what happens to its resets and FIFOs while it is stopped.
