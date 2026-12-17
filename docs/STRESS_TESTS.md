# Error and stress tests, 10 Dec 2026

> **Board change (December 2026):** the design now targets the RZ-EasyFPGA A2.2 (Cyclone IV E EP4CE6E22C8). These tests (10 Dec) ran on the DE10-Lite build; the simulation results still hold, the Quartus figures are historical. Current state: [STATUS.md](STATUS.md), pins and wiring: [CYCLONE_IV_PORT.md](CYCLONE_IV_PORT.md), figures: [PERFORMANCE.md](PERFORMANCE.md).

This round looked for faults that the module testbenches don't reach: random damage on the cable, resets at awkward moments, frames arriving at their own pace, a sender that can't keep up, and bad requests to the PC dashboard. It does not repeat `docs/REVIEW.md`. Everything here was run in simulation with Icarus Verilog 12.0, Verilator 5.020 and Yosys 0.33. Nothing was run on a board. The branch was compiled in Quartus afterwards (section 7).

## 1. Result

`bash scripts/run_all_tests.sh` gives **28 passed, 0 failed**. That is the 24 earlier checks plus the 4 new ones below. The new tests found **three real bugs**, and all three are fixed on this branch (section 3). Each fix was checked the same way: the test fails on the old code and passes on the new code.

## 2. New tests

| Test | What it does | Result |
|---|---|---|
| `tb/tb_rx_stress.v` + `scripts/stress_gen.py` | **Receive-chain soak** (`mii_rx` → `mac_rx` → `udp_ip_rx`). 1,500 frames go out on the MII pins. Each frame is either good or damaged in one of 17 ways: 1 to 3 bit flips anywhere (preamble, SFD, header, pixels, FCS), RX_DV cut at a random nibble, odd nibble counts, preambles of 0 to 15 bytes, runts, oversized frames, extra bytes with a valid FCS, a wrong or broadcast MAC, each checked IPv4/UDP/video field wrong (with the checksum fixed or not), line numbers 120 to 255, skipped or repeated lines, frame id jumps, noise bursts, and the link clock pausing mid-frame. Every frame has its own link clock (23 to 27 MHz, up to ±1.5 ns jitter) and its own gap (1 to 60 nibbles). A software model of the three modules predicts every outcome. The order of `mac_rx` outcomes (good, FCS, MAC, size, rx_err) must match exactly, and so must the `udp_ip_rx` outcomes (OK, IP, UDP, plus `frame_commit`, `line_missing` and the line). All 160 pixels written for each accepted line are compared. | PASS. Seed 1 (1,500 frames) and seeds 2 to 6 (2,000 frames each) give 11,500 frames with 0 mismatches. Seed 1 is in the suite. |
| `tb_rx_stress` part 2 | 20 resets at a random point inside a frame. The next 3 good frames must all be accepted. | PASS |
| `tb_rx_stress` part 3 | The other board stops its link clock, this board is reset, then the clock comes back. No byte may leave the receive FIFO until then. The next 5 frames must give exactly 1,510 bytes, 5 good lines, no error and no overflow. | **Failed on the old code** (bug 1), PASS after the fix |
| `tb/tb_fb_stress.v` | **Triple-buffer soak** (`frame_buffer_rx`). 60 solid-colour frames are written at random speeds (a whole frame in 0.4 ms up to about 30 ms) and each is committed as soon as it is done, with no waiting for the screen. Each of the 39 pictures shown must be a single colour (no tearing). Frames must be shown in order. The last frame must appear within 2 refreshes. When frames arrive slower than the screen refreshes, none may be skipped. | PASS (all 20 slow frames shown) |
| `tb_top_loopback_overload` | The whole design in loopback, with a line slot of 1,250 clocks. That is shorter than one frame takes on the cable (1,258 clocks), so the sender has to fall behind. Lines may be skipped (the sender-late LED), but the picture must stay correct. | **Failed on the old code** (155,040 of 307,200 screen pixels wrong, bug 2), PASS after the fix |
| `hmi/test/test_hmi_app.py` (14 tests, run by the suite as `hmi_app_tests`) | Encoding of the probe and source words; the web API with bad JSON, unknown, negative and non-numeric board numbers, unknown fields and actions, out-of-range values, other web sites, and DNS rebinding; a cable that fails on 30 % of requests while clear, reset and switch commands are sent (the app must recover and must never leave clear or reset held); counters that go down; a wrong HMI version. | **2 failed on the old code** (bug 3), PASS after the fix |

The tests can catch bugs (mutation check). Three faults were put into copies of the RTL on purpose: the line-number high-byte check removed, broadcast accepted for any MAC, and the first-byte flag never set in `mii_rx`. `tb_rx_stress` failed on every one. Moving the frame buffer flip from line 480 to line 200 made `tb_fb_stress` report torn pictures.

Lint: Verilator `-Wall` on `top` in both `SDRAM_MODE` settings gives no width, latch, multiple-driver or undriven warnings. Only style warnings remain (blocking temporaries in clocked blocks, unused bits), the same as in `REVIEW.md`.

## 3. Bugs found and fixed

1. **`mii_rx`: stale bytes after a reset while the other board is off.** `rst_link` only lets go on link-clock edges. If this board was reset while the link clock was stopped, the FIFO's read side restarted at 0 against the old write pointer. Up to 64 old bytes then went to `mac_rx`: some straight after the reset, the rest when the other board came back (`tb_rx_stress` part 3 saw 2 to 56 stale bytes per run). In the test these bytes held no frame start, so no counter changed, and only the byte count caught them. If they had started with a frame-start byte, one false error would have been counted. **Fix:** the FIFO read side is now also held in reset by `rst_link`, passed into `clk_sys` through `sync_2ff`.
2. **Wrong pixels with a valid FCS when the sender falls behind.** `video_source` worked out x and y from `line_scheduler`'s `line_num`. That number moves on at every slot, even while `udp_ip_tx` is still reading the previous line's pixels. Whenever the cable was slower than the slots, lines went out with pixels from the wrong place. The FCS was computed over the wrong pixels, so the receiver could not notice. At the handbook rate (13,889 clocks per line) this cannot happen, because the cable is busy only 9 % of the time. It does happen once the line period drops below about 1,258 clocks. **Fix:** `udp_ip_tx` has a new output `rd_line` (the line it is sending), and `top.v` passes that to `video_source`. Now lines are skipped (LEDR6) but never wrong.
3. **PC dashboard: two holes in the web API.** (a) DNS rebinding. A web page on another site can point its own name at 127.0.0.1. The browser then sends that name as both Host and Origin, so the "same origin" check passed, and in the test the board was reset. (b) `"board": -1` reached the last board through Python's negative indexing. **Fix:** requests are refused unless the Host is `127.0.0.1` or `localhost`, and board numbers are range-checked.

## 4. Performance, measured in simulation

| Quantity | Value | Where it comes from |
|---|---|---|
| Fastest line rate the cable can carry | 1 line every 1,258 clk_sys = 39,746 lines/s, so **331 frames/s** of 160 × 120 (11 × the 30 frames/s in the handbook) | 604 nibbles + 25 gap nibbles at 40 ns each (as in REVIEW section 4). The overload test passes at 1,250, with lines skipped as expected. |
| Throughput at that limit | 96.0 Mbps (dashboard reading in the overload run) | `perf_monitor`, wire bytes |
| Latency, sender to receiver, in loopback | 30 µs (dashboard reading, `tb_top_loopback`) | About 6 µs until the whole frame is in the `mii_tx` FIFO, plus 24.2 µs on the cable (302 bytes at 100 Mbps), plus a few clocks in `mac_rx`/`udp_ip_rx` |
| SDRAM mode, fastest line rate tested | 1 line every 3,000 clocks (`tb_top_loopback_sdram`) | Close-page accesses of about 14 clocks each. The 1,500-clock rate does not fit (note in `tb_top_loopback.v`). |
| Test suite run time | 5 min 20 s for 28 checks on 4 cores (18.6 CPU-minutes) | `run_all_tests.sh` now runs one testbench per core, longest first. Use `JOBS=1` for the old one-at-a-time behaviour. |

## 5. Optimisations

Made on this branch:
- The test runner is parallel (see the table above). Run on one core, the 28 checks would take about 19 minutes (the 18.6 CPU-minutes).

Not made. These are options for the team, with what each one would buy:
1. **Done 17 Dec 2026 (see `DESIGN_RATIONALE.md`, ADR 6): `mii_tx` starts as soon as the sop byte is in its FIFO; loopback latency went from 31 to 24-25 µs, and no test ran the FIFO dry.** Original note: this would save about 6 of the 30 µs. `udp_ip_tx` fills the FIFO at up to 50 MB/s, while the cable drains it at 12.5 MB/s. Starting after the first 32 bytes therefore should not run dry, as long as nothing upstream pauses for more than about 2.5 µs (32 bytes at 12.5 MB/s). This is an estimate and has not been simulated. The cost is that the rule "a frame starts only when its end is already in the FIFO" (REVIEW section 2) would no longer hold. At 30 frames/s, 6 µs is not visible, so this is not worth the risk now.
2. **SDRAM bursts or open-page reads in `sdram_ctrl`.** The controller uses 14 clocks per 16-bit word. A full-page or 8-word burst on a line's 160 pixels would cut that to roughly 1 to 2 clocks per word (estimate, not simulated), which matters only for higher resolution or frame rate in SDRAM mode. It needs a board test of the SDRAM first (still open in `STATUS.md`).
3. **Higher resolution.** The cable has room for 320 × 240 at 30 frames/s (about 32 Mbps). Three 320 × 240 × 12-bit frames (2.76 Mbit) do not fit in M9K (the 10M50 has 182 M9K blocks, 1,638 Kbit; [MAX 10 device overview](https://www.intel.com/content/www/us/en/docs/programmable/683658/current/device-maximum-resources.html)), so this would need SDRAM mode. It is a spec change.
4. **Done 17 Dec 2026: one `to_us` multiplier in `perf_monitor` instead of three** (12 to 4 multiplier elements in Quartus, see `PERFORMANCE.md`). The three conversions happen once every 256 samples, so one shared multiplier stepped over 3 clocks would do. The saving is in DSP blocks, which the design doesn't run short of, so the gain is small. Yosys counts these as LUTs, but Quartus maps them to multipliers, so check the Quartus fitter report before choosing.

Resource figures from Yosys (`synth -lut 4`) are rough. Yosys turns the M9K memories and the multipliers into registers and LUTs, so they are not quoted here. Use the Quartus fitter report for real numbers.

## 6. Not covered here (needs hardware)

- The real cable: noise, crosstalk and skew on the 6 GPIO wires. The soak models bit errors and jitter, not real signal integrity.
- The SDRAM on the board, and the 1-hour memory test.
- The dashboard against a real USB-Blaster. `hmi_bridge.tcl` was checked earlier against `hmi/test/mock_quartus.tcl`, and `tclsh` is not installed in this container, so it was not run again here.

## 7. Quartus compile of this branch

Quartus Prime Lite 25.1std on Eyad's PC, branch at 2e9b9f3, both revisions, all three corners (Slow 85C / Slow 0C / Fast 0C):

| | `video_stream` | `video_stream_sdram` |
|---|---|---|
| Errors / critical warnings | 0 / 0 | 0 / 0 |
| Logic elements (main before this branch) | 5,441 (5,457) | 5,818 (5,758) |
| Registers (main) | 3,166 (3,164) | 3,510 (3,508) |
| M9K / 9-bit multipliers | 123 of 182 / 12 | 36 / 12 |
| clk_sys worst setup / hold | +1.190 / +0.088 ns | +1.335 / +0.101 ns |
| clk_eth_rx worst setup / hold | +14.740 / +0.149 ns | +14.770 / +0.148 ns |
| PLL clk2 (SDRAM) worst setup / hold | (not used) | +1.411 / +0.206 ns |
| altera_reserved_tck worst setup / hold | +12.722 / +0.147 ns | +13.010 / +0.147 ns |

Every slack is positive at every corner. Unconstrained paths: only the JTAG pins tdi, tms and tdo, as on main. Quartus identifies the new `mii_rx` reset synchroniser (`u_sync_rst`, from `reset_sync:u_rst_link|r2` on clk_eth_rx) as a synchroniser, and its MTBF is over 1 billion years. No warning naming `mii_rx`, `udp_ip_tx`, `video_source`, `top`, `rd_line` or `rst_link` is new. The +2 registers are that synchroniser.

clk_sys setup slack is lower than the last recorded run (+1.579 and +2.410 ns on main). The worst paths are inside `stats_display` and `perf_monitor`, which this branch does not change. So the change looks like fitter placement variation, not the new logic. This is an inference: main was not recompiled side by side to confirm it.

## 8. clk_sys setup slack: cause and fix

The lower clk_sys slack in section 7 had nothing to do with this branch's fixes. Main, 2e9b9f3 and the new head were all compiled on the same PC (Quartus 25.1std), and the 10 worst clk_sys paths were listed with quartus_sta. On main and on 2e9b9f3 the worst paths were the same ones: `stats_display`'s `good`/`errs` counters → `bin2bcd16` → mode mux → leading-zero blanking → segment decode → HEX registers, all in one clock. That is 17.4 to 18.3 ns of data delay in a 20 ns period. Next came `udp_ip_rx` latency → `perf_monitor` add, multiply and compare → `lat_avg_us`. The drop from main to 2e9b9f3 was placement variation on a path that was already marginal.

Fix (3de2008): the BCD digits are registered in `stats_display` and `perf_monitor`, and the latency conversion is split over two clocks. The display is one clock later, which is not visible. `tb_perf_monitor` waits two more clocks for the readings.

| Build | clk_sys worst setup, Slow 85C / Slow 0C / Fast 0C (ns) | clk_sys worst hold, Slow 85C (ns) | LEs / registers |
|---|---|---|---|
| main, normal | +1.579 / +2.998 / +12.002 | +0.241 | 5,457 / 3,164 |
| main, SDRAM | +2.410 / +3.703 / +12.400 | +0.236 | 5,758 / 3,508 |
| 2e9b9f3, normal | +1.190 / +2.681 / +11.855 | +0.241 | 5,441 / 3,166 |
| 2e9b9f3, SDRAM | +1.335 / +2.700 / +12.021 | +0.258 | 5,818 / 3,510 |
| **3de2008, normal** | **+5.844** / +6.946 / +13.733 | +0.231 | 5,453 / 3,247 |
| **3de2008, SDRAM** | **+6.370** / +7.440 / +14.064 | +0.285 | 5,793 / 3,591 |

All six builds have 0 errors and 0 critical warnings, and every other clock still has positive slack. The worst clk_sys path is now a single `bin2bcd16` (counter → registered digits, about 14 ns). A pipelined converter would add more margin, but it is not needed. In the SDRAM build, the tightest clock is now PLL clk2 (the SDRAM controller: +1.876 ns on main and on 3de2008, +1.411 ns on 2e9b9f3). That logic is not part of this branch.
