# Integration guide: build, program and test

> **Board change (December 2026):** the design now targets the RZ-EasyFPGA A2.2 (Cyclone IV E EP4CE6E22C8). This guide was written for the DE10-Lite; its pin, header and Quartus project names are historical. Current state: [STATUS.md](STATUS.md), pins and wiring: [CYCLONE_IV_PORT.md](CYCLONE_IV_PORT.md), figures: [PERFORMANCE.md](PERFORMANCE.md).

**Owner:** Omar · **Written for:** Eyad (integration lead until 11 Dec) and anyone building the design.
**Handbook:** Sections 8.6 (interfaces), 8.7 (clocks) and 8.8 (pins).

Follow the parts in order. Each step says what you should see. If you see something else, stop and use the troubleshooting table in Part D.

---

## Part A: Repository layout

```
rtl/                      synthesizable design files
  project_params.vh       shared constants (only Omar and Eyad edit it)
  reset_sync.v  sync_2ff.v  async_fifo.v     clock-crossing modules
  mii_rx.v  mac_rx.v      receive path (Omar)
  top.v                   the full design (Part E2); every other block is listed in quartus/video_stream.qsf
  test/
    frame_blaster.v       test transmitter (never in the final design)
    rx_test_top.v         top level for the receive hardware test (Part C)
    sdram_test_top.v      top level for the SDRAM memory test (Part E3)
  ip/                     Intel IP wrappers (PLL, DCFIFO, DDR clock output, JTAG);
                          each has a simulation model under `ifdef SIMULATION`
tb/                       testbenches; each prints PASS or FAIL on its last line
constraints/              top.sdc, rx_test_top.sdc, sdram_test.sdc
quartus/                  video_stream.qpf with four revisions:
                          video_stream, video_stream_sdram, sdram_test, rx_test
                          (also image_rom.mif and test_frame.hex, read at compile time)
scripts/
  run_all_tests.sh        builds the test vectors and runs every test (Part B)
  make_test_frame.py      writes test_frame.hex
  ref_model.py  stress_gen.py  png_to_mif.py  frames_to_png.py
  test/                   unit tests of the Python scripts
hmi/                      PC dashboard (see hmi/README.md)
docs/                     this guide, cdc_and_fifo_usage.md, STATUS.md, REVIEW.md, STRESS_TESTS.md
sim/                      created by run_all_tests.sh (never commit its contents)
```

---

## Part B: Run the simulations (about 6 minutes)

Every test must print `PASS` before anything goes on a board.

### B1. Everything at once (Icarus Verilog 12 or newer, Python 3)

```bash
bash scripts/run_all_tests.sh          # all 30 tests, one per CPU core
bash scripts/run_all_tests.sh quick    # skips the 1-3 minute system tests
```

The script writes `sim/test_frame.hex` and the other test vectors itself. The last line must be `=== 30 passed, 0 failed ===`. A failing test leaves its log in `sim/<name>.log`.

The tests for the modules in this guide:

| Test | Checks | Last line |
|---|---|---|
| `tb_sync_2ff` | `reset_sync` and `sync_2ff` | `tb_sync_2ff: errors=0 -> PASS` |
| `tb_async_fifo` | `async_fifo` 32 × 10: full, overflow, order, three clock ratios | `tb_async_fifo complete: errors=0 -> PASS` |
| `tb_async_fifo_stress` | `async_fifo` in every size used (4 to 512 words, 8 to 29 bits) and clock pair, resets during traffic, flag delay | `tb_async_fifo_stress: 5 configs, ... words, errors=0 -> PASS` |
| `tb_rx_path` | `mii_rx` + `mac_rx`: the 11 cases of the module card | `tb_rx_path: errors=0 -> PASS` |
| `tb_rx_stress` | `mii_rx` → `mac_rx` → `udp_ip_rx` with 1,500 random damaged frames and resets | `tb_rx_stress: 1500 frames + 26 reset cases, errors=0 -> PASS` |
| `tb_rx_test_top` | The Part C hardware test, jumpers modelled | `tb_rx_test_top: errors=0 -> PASS` |
| `script_tests` | `make_test_frame.py` and `ref_model.py` agree with `project_params.vh` and with each other | `script_tests: Ran 9 tests ... -> PASS` |

### B2. One test by hand (Icarus or Questa)

Make the test frame in the folder you simulate in, then compile with `rtl/` on the include path and `SIMULATION` defined:

```bash
mkdir -p sim && cd sim
python3 ../scripts/make_test_frame.py --out test_frame.hex
iverilog -g2005 -DSIMULATION -I ../rtl -o rx.vvp ../tb/tb_rx_path.v \
    ../rtl/mii_rx.v ../rtl/mac_rx.v ../rtl/async_fifo.v ../rtl/sync_2ff.v ../rtl/reset_sync.v
vvp -n rx.vvp
```

The file lists for every test are in `scripts/run_all_tests.sh`. With Questa, use the same files: `vlog +define+SIMULATION +incdir+../rtl <files>` then `vsim -c tb_rx_path -do "run -all; quit -f"`.

---|---|---|
| `tb_sync_2ff` | `tb_sync_2ff: errors=0 -> PASS` | < 1 s |
| `tb_async_fifo` | `tb_async_fifo complete: errors=0 -> PASS` | ~ 2 s |
| `tb_rx_path` | `tb_rx_path: errors=0 -> PASS` (11 cases listed as `ok`) | ~ 3 s |
| `tb_rx_test_top` | `tb_rx_test_top: errors=0 -> PASS` | ~ 1 s |

---

## Part C: Receive path on the board (1 hour, one board, six wires)

The design `rx_test_top` sends a fixed frame out of `GPIO[0..5]` and receives it on `GPIO[20..25]` through jumper wires. It needs nothing from any other member: the Quartus revision and the test frame are in the repository.

### C1. Quartus project

The test has its own revision, `rx_test`, in `quartus/video_stream.qpf`. It lists the seven source files, `constraints/rx_test_top.sdc`, the board pins and the global clock for `GPIO[20]`. `quartus/test_frame.hex` (default options of `make_test_frame.py`) is committed, and `script_tests` fails if it goes out of date.

1. Open `quartus/video_stream.qpf` and pick the revision `rx_test` (**Project → Revisions**), or from a command line in `quartus/`:
   `quartus_sh --flow compile video_stream -c rx_test`
2. Or in the GUI: **Processing → Start Compilation**.

What you should see:

- Compilation finishes with **0 errors**.
- Warnings about unused `SW` bits and unused `rx_data`/`rx_valid`/`rx_sop`/`rx_eop` are expected.
- **Timing Analyzer → Slow 1200mV 85C Model:** setup and hold slack are positive (not red) for `clk_sys` and `clk_eth_rx`. **Report Unconstrained Paths** lists 0 paths.

### C2. Jumper wires

**Before wiring:** the board is unpowered. Confirm the header pin numbers against Zeyad's table in handbook Section 8.8 (row 3 of the sequence). The usual DE10-Lite 2×20 header map is below; if Zeyad's table differs, Zeyad's table wins.

| Wire | From | Header pin | To | Header pin |
|---|---|---|---|---|
| Clock | `GPIO[0]` | 1 | `GPIO[20]` | 23 |
| Enable | `GPIO[1]` | 2 | `GPIO[21]` | 24 |
| Data 0 | `GPIO[2]` | 3 | `GPIO[22]` | 25 |
| Data 1 | `GPIO[3]` | 4 | `GPIO[23]` | 26 |
| Data 2 | `GPIO[4]` | 5 | `GPIO[24]` | 27 |
| Data 3 | `GPIO[5]` | 6 | `GPIO[25]` | 28 |

Never touch header pins **11 (5 V), 12 (GND), 29 (3.3 V) or 30 (GND)** with a link wire. Keep the wires short (≤ 15 cm).

### C3. Program and check

1. Connect the USB cable. **Tools → Programmer**: Hardware Setup = **USB-Blaster**, file `quartus/output_files/rx_test.sof`, tick **Program/Configure**, then **Start**.
2. Set all switches **down**. Press and release **KEY0** (reset).

| Check | Expected |
|---|---|
| `LEDR1` | On (the clock on `GPIO[20]` is running) |
| `LEDR0` | On (good frames arriving) |
| `LEDR9`–`LEDR4` | Counting up in binary, one step about every 1.6 s |
| `LEDR2`, `LEDR3` | Off |
| `HEX3`–`HEX0` (FCS errors) | `0000` |
| `HEX5`–`HEX4` (other errors) | `00` |

3. **Corruption test:** `SW4` up. Then `LEDR3` lights, `HEX3`–`HEX0` count very fast, and `LEDR9`–`LEDR4` stop. Put `SW4` down and press **KEY1**: everything clears and counting resumes.
4. **Soak test:** leave it running **10 minutes** with `SW4` down. `HEX3`–`HEX0` must still be `0000` and `LEDR3` off. That is about 24 million frames without an error.
5. Take a photo of the board and add it to `docs/` for the report.

### C4. SignalTap capture (for the report)

1. **Tools → Signal Tap Logic Analyzer.** Clock: `MAX10_CLK1_50`. Sample depth: **2K**.
2. Add the nodes `u_mac_rx|state`, `u_mii_rx|out_byte`, `u_mii_rx|out_valid`, `u_mii_rx|out_first`, `u_mac_rx|out_data`, `u_mac_rx|out_valid`, `u_mac_rx|frame_good`, `u_mac_rx|fcs_err`.
3. Trigger: `u_mii_rx|out_first` = 1 **and** `u_mii_rx|out_valid` = 1.
4. Save as `quartus/rx_debug.stp`, accept "enable in project" (this adds it to `rx_test.qsf`), compile again, program, and click **Run Analysis**.
5. Expected: `55 55 55 55 55 55 55 D5 02 00 00 00 00 02 02 00 00 00 00 01 08 00 45 …` arriving, then `frame_good` pulsing once at the end of the frame.
6. Export a screenshot to `docs/signaltap_rx.png`. Then **disable** SignalTap in the project (Assignments → Settings → Signal Tap) so it does not stay in other builds.

---

## Part D: Troubleshooting

| What you see | Most likely cause | Fix |
|---|---|---|
| `LEDR1` off | No clock on `GPIO[20]` | Check the clock wire pin 1 → pin 23. Check that the `rx_test` revision was programmed. |
| `LEDR1` on, `LEDR0` off, `HEX3..0` counting | Data wires swapped or loose | Check pins 3–6 → 25–28 in order. |
| `LEDR1` on, `LEDR0` off, `HEX5..4` counting | Enable wire missing (pin 2 → 24), or the wrong `test_frame.hex` | Recheck the wire. Run `make_test_frame.py` with **default** options and recompile. |
| Everything off, nothing counts | `KEY0` held down, or design not programmed | Release `KEY0`; reprogram. |
| A few FCS errors per minute | Long wires or a missing ground | Shorten the wires. For two boards, add ground wires. |
| `LEDR2` on | FIFO overflow (should never happen) | Message Omar with a photo. |
| Compile error: `project_params.vh` not found | Wrong revision, or the project was moved | Open `quartus/video_stream.qpf` from the repository and pick `rx_test` (step C1). |
| Compile error: `test_frame.hex` not found / ROM all zeros | Hex file missing from `quartus/` | `python3 scripts/make_test_frame.py --out quartus/test_frame.hex` |

---

## Part E: Single-board loopback with the real transmitter (Wave 3, row 14)

This no longer needs its own top level: `top.v` has it built in. Use the same six jumper wires as Part C2, program the full design (Part E2) and put `SW8` up. The board then sends to its own MAC and IP address through `udp_ip_tx` → `mac_tx` → `error_injector` → `mii_tx` → wires → `mii_rx` → `mac_rx` → `udp_ip_rx`. `SW4` up injects errors (every injected error must be counted).

Pass condition (as before): **0 FCS errors for 10 minutes** with `SW4` down. In simulation the same path is checked by `tb_tx_link` and `tb_top_loopback`.

---

## Part E2: Full design (Wave 4, row 17)

1. `python3 scripts/png_to_mif.py --demo --mif quartus/image_rom.mif` (or your own PNG instead of `--demo`).
2. Open `quartus/video_stream.qpf` (top-level entity `top`, constraints `constraints/top.sdc`, all files already listed).
3. Compile. Check 0 errors, no negative slack and no unconstrained paths. See `docs/STATUS.md`, "Not yet checked", for the items to look at first.
4. Single board: jumpers as in Part C2, `SW8` up. The monitor shows the received video; `SW3-2 = 00` shows the good-frame count on the HEX displays.
   LEDs: `LEDR0` link up, `LEDR1` sending, `LEDR2` receiving, `LEDR3` any error, `LEDR4` link clock present (should be on), `LEDR5` line missing, `LEDR6` sender late, `LEDR7` receive FIFO overflow (5 to 7 should be off with `SW4` down), `LEDR8` audio playing, `LEDR9` audio error (both off without a mic and DAC plugged in; `LEDR8` comes on in loopback once audio packets arrive).
5. Two boards: Board A `SW9` down, Board B `SW9` up, `SW8` down on both. Board A `GPIO[0..5]` → Board B `GPIO[20..25]`, plus ground wires.
6. Simulation of the whole design first: `bash scripts/run_all_tests.sh` (last line `=== 30 passed, 0 failed ===`).

## Part E3: SDRAM memory test on the board (Wave 2, row 13; about 1 hour)

1. Open `quartus/video_stream.qpf` and pick the revision `sdram_test` (Project → Revisions), or from a command line in `quartus/`:
   `quartus_sh --flow compile video_stream -c sdram_test`
   Check 0 errors, no negative slack and no unconstrained paths.
2. Program `quartus/output_files/sdram_test.sof`. No wires are needed: it only uses the board's SDRAM, KEY0, the LEDs and the HEX displays.
3. Press and release KEY0. The test writes a pattern over the whole 64 MB chip (every word but the last), reads it back and compares, then repeats with a new pattern. One pass takes under a second.
   - LEDR0 on: the first pass was clean, and it stays on while every pass is clean.
   - LEDR1 on: a wrong value was read (it stays on until KEY0).
   - LEDR9..2 and HEX3..HEX0: number of completed passes (hexadecimal).
4. Leave it running for one hour. Done when LEDR1 never came on and the pass count kept going up. Take a photo of the HEX displays for the report.
5. If LEDR1 comes on: first check `DRAM_CLK_PHASE_PS` in `rtl/ip/pll.v` against Terasic's SDRAM demo, then the marking on chip U4: the timing values at the top of `rtl/sdram_ctrl.v` were checked against the ISSI IS42S16320D datasheet.
6. Simulation first: `tb_sdram_ctrl` (in `scripts/run_all_tests.sh`), or with Questa:
   `vlog +define+SIMULATION rtl/sdram_ctrl.v rtl/sdram_mem_test.v tb/sdram_model.v tb/tb_sdram_ctrl.v` then `vsim -c tb_sdram_ctrl -do "run -all; quit"`.
   Last line `tb_sdram_ctrl: errors=0 -> PASS`.

## Part E4: SDRAM mode (Wave 5 row 21; only after row 19 works)

SDRAM mode is the full design with the three received frames kept in the SDRAM instead of the M9K blocks. It is a build option, not a switch (all ten switches are already used): `top.v` has a parameter `SDRAM_MODE`, and the revision `video_stream_sdram` sets it to 1. Every switch, button, LED and HEX readout works as in Part E2.

1. Pass the SDRAM memory test first (Part E3).
2. In `quartus/video_stream.qpf` pick the revision `video_stream_sdram`, or from `quartus/`:
   `quartus_sh --flow compile video_stream -c video_stream_sdram`
   Check 0 errors, no negative slack and no unconstrained paths.
3. Program `quartus/output_files/video_stream_sdram.sof` and test exactly as Part E2, steps 4 and 5. The picture must look the same as with `video_stream.sof`.
4. After KEY0 the SDRAM needs 250 us to start; the first frame after that is not shown (it was partly written before the SDRAM was ready).
5. Simulation first: `tb_top_loopback_sdram` (in `scripts/run_all_tests.sh`) runs the same checks as `tb_top_loopback` with the frames stored in the checking SDRAM model. Last line `tb_top_loopback_sdram: errors=0 -> PASS`.
6. Keep `video_stream.qsf` and `video_stream_sdram.qsf` in step: the second is the first plus `set_parameter -name SDRAM_MODE 1`.

## Part F: Merging rules

- Open a pull request into `main`. Paste the `PASS` line of every testbench you touched.
- If your change touches `rtl/` or `constraints/`, compile in Quartus first and state "compiles, timing clean" in the pull request.
- Only Omar or Eyad merge. Nobody edits a file they do not own (rule 6).
