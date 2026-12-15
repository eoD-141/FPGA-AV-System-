# Review of Omar's wave 1 files, 10 Dec 2026

> **Board change (December 2026):** the design now targets the RZ-EasyFPGA A2.2 (Cyclone IV E EP4CE6E22C8). This review (10 Dec) predates the board change. Current state: [STATUS.md](STATUS.md), pins and wiring: [CYCLONE_IV_PORT.md](CYCLONE_IV_PORT.md), figures: [PERFORMANCE.md](PERFORMANCE.md).

Scope: the files that came in `omar_wave1.zip` (handbook rows 1 and 8): `project_params.vh`, `reset_sync`, `sync_2ff`, `async_fifo`, `mii_rx`, `mac_rx`, `frame_blaster`, `rx_test_top`, `rx_test_top.sdc`, their four testbenches, `make_test_frame.py`, `integration.md` and `cdc_and_fifo_usage.md`. The aim was to hold them to the same bar as the rest of `main`: `docs/REVIEW.md`, `docs/STRESS_TESTS.md` and the full test suite. Everything here was run in simulation (Icarus Verilog 12.0, Verilator 5.020). Quartus results are in section 5.

## 1. Result

The logic was already sound. No functional bug was found in the wave 1 RTL beyond the `mii_rx` reset bug that `STRESS_TESTS.md` already fixed. Lint (Verilator `-Wall`) gives no width, latch or driver warnings. What was behind the rest of the repository was the depth of testing, a few hard-coded widths, and documents that still described the project as it was on 8 Dec.

`bash scripts/run_all_tests.sh` gives **30 passed, 0 failed** (the 28 earlier checks plus 2 new ones).

## 2. Changes

| File | Change | Why |
|---|---|---|
| `tb/tb_async_fifo_stress.v` (new) | `async_fifo` in all five ways the design uses it: 32 × 10 (`mii_rx`), 256 × 29 and 64 × 12 (`sdram_frame_store`), 512 × 10 (`tx_dcfifo` simulation model), plus the smallest legal size 4 × 8. Each has its own clock pair with jitter and resets through `reset_sync`. Phases: fill to exactly DEPTH and drain, 8 mixes of write and read rates, deliberate writes while full, 6 resets in the middle of traffic. Every word, `overflow`, occupancy, stale reads and flag delay are checked. | `tb_async_fifo` tests only 32 × 10, while the design uses widths up to 29 bits and depths up to 512. 123,785 words, 0 errors. Flags lag by at most 4 clocks. |
| `scripts/test/test_frame_scripts.py` (new, `script_tests`) | Reads `project_params.vh` and checks every constant copied into `make_test_frame.py` and `ref_model.py`. Checks that the two scripts build the same frame byte for byte, that the FCS leaves the CRC residue `CRC_RESIDUE`, that the IP checksum verifies, and that `quartus/test_frame.hex` is current. | Both scripts said "if one changes, change both". Now a test enforces it. Changing one constant in a copy makes 2 tests fail. |
| `rtl/async_fifo.v` | The build stops with a clear error if `ADDR_BITS` < 2. The header states the reset rule (both sides together; hold the read side in reset while a stopped write clock cannot apply its reset). | With `ADDR_BITS` = 1 the full test reads bit -1. The reset rule is the lesson of bug 1 in `STRESS_TESTS.md`. |
| `rtl/mac_rx.v` | The link-up timer width now follows `LINK_DOWN_CLKS` (`$clog2`). The frame length used by the size check is 12 bits. | The timer was a fixed 19 bits: if `LINK_DOWN_CLKS` grew past 524,287, `link_up` could never fall. The size check rejected frames over 2,047 bytes only because the 11-bit length wrapped to 0. Both are the same at today's values (19 bits). `tb_rx_path` and `tb_rx_stress` pass unchanged. |
| `scripts/make_test_frame.py` | `--frame-id`, `--line`, `--ip-id` and `--timestamp` are range-checked. | An out-of-range value used to stop with a Python traceback. |
| `quartus/rx_test.qsf` (new) + `video_stream.qpf` + `quartus/test_frame.hex` | A Quartus revision `rx_test` for the receive hardware test, with the board pins, `GPIO[20]` on a global clock and the link I/O registers, as in `video_stream.qsf`. | `integration.md` Part C asked for a hand-made project ("Mahmoud's System Builder project"). Without the global-clock setting, the full design had a hold violation in `mii_rx` (see `STATUS.md` item 1). |
| `docs/integration.md` | Repository layout, simulation commands (`run_all_tests.sh`, `-DSIMULATION`), Part C uses the new revision, Part E now points to the loopback built into `top.v` (`SW8`) instead of building a separate `loopback_top`, test count 30. | It described the repository as on 8 Dec. |
| `docs/cdc_and_fifo_usage.md` | Six clocks (JTAG added), `clk_eth_rx` can stop, `set_clock_groups` instead of a per-path `set_false_path`, the reset rule, the list of `async_fifo` uses, the "who needs what" table as built. | The table said Andrew's SDRAM FIFOs were DCFIFOs (they are `async_fifo`) and missed the HMI crossings. |

## 3. Do the new tests catch bugs? (mutation check)

Six faults were put into copies of `async_fifo.v`, one at a time:

| Fault | `tb_async_fifo` (old) | `tb_async_fifo_stress` (new) |
|---|---|---|
| Full compare without the two inverted top bits | FAIL | FAIL |
| `empty` from the current instead of the next read pointer | FAIL | FAIL |
| Write ignores `full` | FAIL | FAIL |
| Read side does not clear its copy of the write pointer on reset | **PASS** (missed) | FAIL |
| `full` from the current instead of the next write pointer | FAIL | FAIL |
| Write address off by one | FAIL | FAIL |

Faults that only show up as metastability (for example a binary instead of a Gray pointer, or one synchroniser stage instead of two) cannot be seen in an RTL simulation, where every bit changes at the same instant. For those the design relies on the standard Gray-code structure and on Quartus synchroniser identification (`STRESS_TESTS.md` section 7 reports MTBF over 1 billion years for the new `mii_rx` synchroniser).

## 4. Left as they are

- The "VERILOG SYNTAX PRIMER" blocks at the top of Omar's files. Other files do not have them, but they are correct and useful to teammates who are new to Verilog. Whether to keep them is Omar's choice.
- `mii_rx` leaves the FIFO's `overflow` port open on purpose (it keeps its own sticky flag). Verilator reports this as a style warning only.
- `top.v` and `top.sdc` are also Omar's in the handbook, but they were written after wave 1 and were covered by `REVIEW.md`.

## 5. Quartus

Quartus Prime Lite 25.1std (Build 1129), commit 60e4d54, 10M50DAF484C7G. All three revisions: 0 errors, and every setup, hold, recovery and removal slack is positive at every corner.

| Revision | LEs | Registers | M9K | Worst setup / hold, Slow 1200mV 85C (ns) | Unconstrained paths |
|---|---|---|---|---|---|
| `rx_test` (new) | 674 | 285 | 1 | clk_sys +9.094 / +0.341, clk_eth_rx +15.223 / +0.244 | 0 |
| `video_stream` | 5,435 | 3,247 | 123 | clk_sys +5.868 / +0.282, clk_eth_rx +15.299 / +0.268 | JTAG pins only (tdi, tms, tdo), as on `main` |
| `video_stream_sdram` | 5,783 | 3,591 | 36 | SDRAM clock (PLL c2) +1.876 / +0.409 (tightest, same as before), clk_sys +6.306 / +0.326 | JTAG pins only |

- `rx_test`: `GPIO[20]` is promoted to a global clock (GCLK17, fan-out 66), and fast-corner hold on clk_eth_rx is +0.090 ns.
- Fitter RAM summary: every `async_fifo` (`mii_rx` 32 × 10, `u_wf` 256 × 29, `u_rf` 64 × 12) is one dual-clock M9K block, not logic.
- `rx_test` gives one critical warning (127005): Quartus rounds `frame_blaster`'s 302-byte ROM up to 512 words and fills the rest with 0. Only bytes 0..301 are ever read, so it is harmless. That ROM is built in logic (the only M9K used is the `mii_rx` FIFO). It was left as it is.
