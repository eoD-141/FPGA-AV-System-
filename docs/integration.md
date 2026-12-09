# Integration guide: build, program and test

**Owner:** Omar · **Written for:** Eyad (integration lead until 11 Dec) and anyone building the design.
**Handbook:** Sections 8.6 (interfaces), 8.7 (clocks) and 8.8 (pins).

Follow the parts in order. Each step says what you should see. If you see something else, stop and use the troubleshooting table in Part D.

---

## Part A: Repository layout

```
rtl/                      synthesizable design files
  project_params.vh       shared constants (only Omar and Eyad edit it)
  reset_sync.v  sync_2ff.v  async_fifo.v     clock-crossing modules (done)
  mii_rx.v  mac_rx.v      receive path (Omar)
  test/
    frame_blaster.v       test transmitter (never in the final design)
    rx_test_top.v         top level for the receive hardware test (Part C)
  ip/                     Quartus IP: PLL, DCFIFOs, RAMs (generated files)
tb/                       testbenches; each prints PASS or FAIL on its last line
constraints/
  rx_test_top.sdc         timing constraints for the receive test
scripts/
  make_test_frame.py      writes test_frame.hex
docs/                     this guide, cdc_and_fifo_usage.md, SignalTap captures
quartus/                  Quartus project (from Mahmoud's System Builder)
sim/                      run simulations here (never commit its contents)
```

---

## Part B: Run the simulations (10 minutes)

Every testbench must print `PASS` before anything goes on a board.

### B1. Make the test frame

```bash
cd scripts
python3 make_test_frame.py --out ../sim/test_frame.hex
python3 make_test_frame.py --out ../quartus/test_frame.hex
```

You should see `302 bytes (7 preamble + SFD + 290 data + 4 FCS)` and `FCS on the wire = 25 08 c1 9a`.

### B2. Questa (Intel FPGA Starter Edition)

Open Questa, then in its transcript window:

```tcl
cd <repo>/sim
vlib work
vlog +incdir+../rtl ../rtl/*.v ../rtl/test/*.v ../tb/*.v
vsim -c tb_sync_2ff    -do "run -all; quit -f"
vsim -c tb_async_fifo  -do "run -all; quit -f"
vsim -c tb_rx_path     -do "run -all; quit -f"
vsim -c tb_rx_test_top -do "run -all; quit -f"
```

### B3. Or Icarus Verilog (free, any laptop)

```bash
cd sim
R="../rtl/mii_rx.v ../rtl/mac_rx.v ../rtl/async_fifo.v ../rtl/sync_2ff.v ../rtl/reset_sync.v"
iverilog -I ../rtl -o a.vvp ../tb/tb_sync_2ff.v ../rtl/sync_2ff.v ../rtl/reset_sync.v && vvp -n a.vvp
iverilog -I ../rtl -o b.vvp ../tb/tb_async_fifo.v ../rtl/async_fifo.v && vvp -n b.vvp
iverilog -I ../rtl -o c.vvp ../tb/tb_rx_path.v $R && vvp -n c.vvp
iverilog -I ../rtl -o d.vvp ../tb/tb_rx_test_top.v ../rtl/test/*.v $R && vvp -n d.vvp
```

### Expected last lines

| Testbench | Last line | Time to run |
|---|---|---|
| `tb_sync_2ff` | `tb_sync_2ff: errors=0 -> PASS` | < 1 s |
| `tb_async_fifo` | `tb_async_fifo complete: errors=0 -> PASS` | ~ 2 s |
| `tb_rx_path` | `tb_rx_path: errors=0 -> PASS` (11 cases listed as `ok`) | ~ 3 s |
| `tb_rx_test_top` | `tb_rx_test_top: errors=0 -> PASS` | ~ 1 s |

---

## Part C: Receive path on the board (1 hour, one board, six wires)

The design `rx_test_top` sends a fixed frame out of `GPIO[0..5]` and receives it on `GPIO[20..25]` through jumper wires. You need nothing from any other member except the System Builder project.

### C1. Quartus project

1. Open `quartus/` (Mahmoud's System Builder project; device **10M50DAF484C7G**). Its pin assignments already use the names `MAX10_CLK1_50`, `KEY`, `SW`, `LEDR`, `HEX0`–`HEX5` and `GPIO`.
2. **Project → Add/Remove Files in Project**, then add:
   `rtl/reset_sync.v`, `rtl/sync_2ff.v`, `rtl/async_fifo.v`, `rtl/mii_rx.v`, `rtl/mac_rx.v`, `rtl/test/frame_blaster.v`, `rtl/test/rx_test_top.v`.
3. **Assignments → Settings → Libraries**: add the `rtl` folder, so `` `include "project_params.vh" `` is found.
4. **Assignments → Settings → General → Top-level entity:** `rx_test_top`.
5. **Assignments → Settings → Timing Analyzer**: add `constraints/rx_test_top.sdc`. Remove any other `.sdc` from the list for this test.
6. Check that `quartus/test_frame.hex` exists (step B1).
7. **Processing → Start Compilation.**

What you should see:

- Compilation finishes with **0 errors**.
- Warnings about unused `SW` bits and unused `rx_data`/`rx_valid`/`rx_sop`/`rx_eop` are expected.
- **Timing Analyzer → Slow 1200mV 85C Model:** setup and hold slack are positive (not red) for `clk_sys` and `clk_eth_rx`. **Report Unconstrained Paths** lists 0 paths.
- A warning that `GPIO[20]` drives a global clock through a non-dedicated pin is expected.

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

1. Connect the USB cable. **Tools → Programmer**: Hardware Setup = **USB-Blaster**, file `output_files/rx_test_top.sof`, tick **Program/Configure**, then **Start**.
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
4. Save as `quartus/rx_debug.stp`, accept "enable in project", compile again, program, and click **Run Analysis**.
5. Expected: `55 55 55 55 55 55 55 D5 02 00 00 00 00 02 02 00 00 00 00 01 08 00 45 …` arriving, then `frame_good` pulsing once at the end of the frame.
6. Export a screenshot to `docs/signaltap_rx.png`. Then **disable** SignalTap in the project (Assignments → Settings → Signal Tap) so it does not stay in other builds.

---

## Part D: Troubleshooting

| What you see | Most likely cause | Fix |
|---|---|---|
| `LEDR1` off | No clock on `GPIO[20]` | Check the clock wire pin 1 → pin 23. Check that `rx_test_top` is the top-level entity. |
| `LEDR1` on, `LEDR0` off, `HEX3..0` counting | Data wires swapped or loose | Check pins 3–6 → 25–28 in order. |
| `LEDR1` on, `LEDR0` off, `HEX5..4` counting | Enable wire missing (pin 2 → 24), or the wrong `test_frame.hex` | Recheck the wire. Run `make_test_frame.py` with **default** options and recompile. |
| Everything off, nothing counts | `KEY0` held down, or design not programmed | Release `KEY0`; reprogram. |
| A few FCS errors per minute | Long wires or a missing ground | Shorten the wires. For two boards, add ground wires. |
| `LEDR2` on | FIFO overflow (should never happen) | Message Omar with a photo. |
| Compile error: `project_params.vh` not found | Library path not set | Step C1.3. |
| Compile error: `test_frame.hex` not found / ROM all zeros | Hex file not in `quartus/` | Step B1, second command. |

---

## Part E: Single-board loopback with the real transmitter (Wave 3, row 14, 11 Dec)

This uses the same wires and the same receive side as Part C. Only the transmitter changes.

1. Copy `rtl/test/rx_test_top.v` to `rtl/test/loopback_top.v` and rename the module `loopback_top`.
2. Delete the `frame_blaster` instance. In its place, connect in this order, using the port names from each module card:
   `udp_ip_tx` (Eyad) → `mac_tx` (Zeyad) → `error_injector` (Mahmoud, `inject_en` = synchronized `SW4`) → `mii_tx` (Zeyad) → `GPIO[0..5]`.
3. Add Zeyad's PLL (`clk_eth_tx` = `c0`) and a `reset_sync` for `clk_eth_tx`. Put `arst_n = KEY[0] & pll_locked` in place of `KEY[0]` on every `reset_sync`.
4. Feed `udp_ip_tx` from Andrew's `line_scheduler` and `video_source`, with `my_mac = dest_mac = MAC_B` and `my_ip = dest_ip = IP_B` (loopback: the board sends to itself).
5. Keep the receive side, the counters, the LEDs and the HEX displays exactly as they are.
6. Add the PLL clocks to the SDC: copy `rx_test_top.sdc` to `loopback_top.sdc`, add `derive_pll_clocks`, and add `clk_eth_tx` to the asynchronous group of `clk_sys`. Delete section 5 (the transmit pins now come from `mii_tx`).
7. Compile, then run steps C3.2 to C3.4. Pass condition: **0 FCS errors for 10 minutes** with `SW4` down, and every injected error counted with `SW4` up.

Then hand row 14 to Omar, as the sequence says.

---

## Part E2: Full design (Wave 4, row 17)

1. `python3 scripts/png_to_mif.py --demo --mif quartus/image_rom.mif` (or your own PNG instead of `--demo`).
2. Open `quartus/video_stream.qpf` (top-level entity `top`, constraints `constraints/top.sdc`, all files already listed).
3. Compile. Check 0 errors, no negative slack and no unconstrained paths. See `docs/STATUS.md`, "Not yet checked", for the items to look at first.
4. Single board: jumpers as in Part C2, `SW8` up. The monitor shows the received video; `SW3-2 = 00` shows the good-frame count on the HEX displays.
   LEDs: `LEDR0` link up, `LEDR1` sending, `LEDR2` receiving, `LEDR3` any error, `LEDR4` link clock present (should be on), `LEDR5` line missing, `LEDR6` sender late, `LEDR7` receive FIFO overflow (5 to 7 should be off with `SW4` down), `LEDR9-8` = `SW3-2`.
5. Two boards: Board A `SW9` down, Board B `SW9` up, `SW8` down on both. Board A `GPIO[0..5]` → Board B `GPIO[20..25]`, plus ground wires.
6. Simulation of the whole design first: `bash scripts/run_all_tests.sh` (last line `=== 23 passed, 0 failed ===`).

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
