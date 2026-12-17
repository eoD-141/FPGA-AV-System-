# Project status

> **Board change (December 2026):** the design now targets the RZ-EasyFPGA A2.2 (Cyclone IV E EP4CE6E22C8). Pin names, Quartus project names and resource numbers below that refer to the DE10-Lite are historical; see [CYCLONE_IV_PORT.md](CYCLONE_IV_PORT.md).

## Current state (17 Dec 2026)

- **Simulation:** `bash scripts/run_all_tests.sh` gives **35 passed, 0 failed** (Icarus Verilog 12.0). `bash scripts/run_audio_tests.sh` gives 12 checks; its 10 short ones passed on 15 Dec. The two `tb_audio_link` runs last passed with PR 5, and no file they compile has changed since then.
- **Quartus (Prime Lite 25.1std, EP4CE6E22C8):** both revisions compile with 0 errors and 0 critical warnings, and timing is met at every corner. `av_system` uses 4,975 of 6,272 LEs (79%), 14 of 30 M9K blocks and 6 of 30 multipliers (95% before the 16-17 Dec trims of `hmi_status`, `perf_monitor`, `udp_ip_rx` and the audio `rx_playback`). The core-only revision `av_core` uses 3,203 LEs (51%) ([CORE_BUILD.md](CORE_BUILD.md)). `sdram_test` uses 397 LEs. Build 1d62cea (17 Dec): 59.52 fps video, a cut-through start in `mii_tx` and the key debounce on a 1 ms tick. Fmax per clock, per-block use and the link figures are in [PERFORMANCE.md](PERFORMANCE.md).
- **Boards:** not tested yet. Run `sdram_test` first, then `av_system`. See section 4 of [CYCLONE_IV_PORT.md](CYCLONE_IV_PORT.md).

The sections below record how the modules were built and checked on the DE10-Lite.

Every module in the hand-off document (v2.2, Section 2) now exists in `rtl/` and has a self-checking testbench in `tb/`. One command runs them all:

```bash
bash scripts/run_all_tests.sh          # all 35 checks, then the audio tests (JOBS=n to change)
bash scripts/run_all_tests.sh quick    # skips the long display, system and frame-buffer soak tests
```

Last result (Icarus Verilog 12.0, 17 Dec, build 1d62cea): **35 passed, 0 failed**, plus **14 of 14** audio tests (`scripts/run_audio_tests.sh`). The error and stress tests added on 10 Dec are described in `docs/STRESS_TESTS.md`; the review of Omar's wave 1 files (two more tests) in `docs/WAVE1_REVIEW.md`.

## Modules, owners and PASS lines

| Module | Owner | Testbench | PASS line |
|---|---|---|---|
| project_params.vh, reset_sync, sync_2ff, async_fifo | Omar | tb_sync_2ff, tb_async_fifo, tb_async_fifo_stress (every FIFO size and clock pair in the design) | `tb_sync_2ff: errors=0 -> PASS`, `tb_async_fifo complete: errors=0 -> PASS`, `tb_async_fifo_stress: 5 configs, 123785 words, errors=0 -> PASS` |
| mii_rx, mac_rx | Omar | tb_rx_path (11 cases) | `tb_rx_path: errors=0 -> PASS` |
| frame_blaster, rx_test_top | Omar | tb_rx_test_top | `tb_rx_test_top: errors=0 -> PASS` |
| make_test_frame.py | Omar | script_tests (constants vs project_params.vh, same frame as ref_model.py) | `script_tests: Ran 9 tests ... -> PASS` |
| ref_model.py | Eyad | used by every TX/RX testbench | reproduces Omar's `test_frame.hex` byte for byte |
| ip_checksum | Eyad | tb_ip_checksum (300 random headers) | `tb_ip_checksum: 300 headers, errors=0 -> PASS` |
| udp_ip_tx | Eyad | tb_udp_ip_tx (10 lines, random out_ready) | `tb_udp_ip_tx: 10 lines, 2900 bytes, errors=0 -> PASS` |
| udp_ip_rx | Eyad | tb_udp_ip_rx (6 good + 9 corrupted cases) | `tb_udp_ip_rx: errors=0 -> PASS` |
| crc32 | Zeyad | tb_crc32 ("123456789" + 100 random vs zlib) | `tb_crc32: 101 frames, errors=0 -> PASS` |
| mac_tx | Zeyad | tb_mac_tx (incl. padding, random ready) | `tb_mac_tx: 13 frames (10 full, 3 padded), 3236 wire bytes, errors=0 -> PASS` |
| mii_tx | Zeyad | tb_tx_link (mac_tx → mii_tx → mii_rx → mac_rx) | `tb_tx_link: errors=0 -> PASS` |
| pll | Zeyad | used in tb_top_loopback (simulation model) | see "Not yet checked" |
| error_injector | Mahmoud | tb_error_injector (off, 1 in 10, 1 in 1) | `tb_error_injector: errors=0 -> PASS` |
| stats_display, bin2bcd16 | Mahmoud | tb_stats_display, tb_bin2bcd16 (all 65,536 inputs) | `tb_stats_display: errors=0 -> PASS`, `tb_bin2bcd16: errors=0 -> PASS` |
| perf_monitor | Mahmoud | tb_perf_monitor | `tb_perf_monitor: errors=0 -> PASS` |
| vga_timing | Adham | tb_vga_timing | `tb_vga_timing: 2 frames of 800 x 525 clocks, errors=0 -> PASS` |
| frame_buffer_rx | Adham | tb_frame_buffer_rx (order, no tearing, 4x scaling, link down, test mode) | `tb_frame_buffer_rx: errors=0 -> PASS` |
| line_scheduler | Andrew | tb_line_scheduler | `tb_line_scheduler: errors=0 -> PASS` |
| video_source, image_rom, png_to_mif.py | Andrew | tb_video_source + frames_to_png.py | `tb_video_source: ... -> PASS`, `frames_to_png: errors=0 -> PASS` |
| preview | Andrew | tb_preview | `tb_preview: colour bars and moving square on screen, errors=0 -> PASS` |
| sdram_frame_store, sdram_mem_test | Andrew | tb_sdram_frame_store (Avalon memory model) | `tb_sdram_frame_store: errors=0 -> PASS` |
| sdram_ctrl, sdram_test_top, sdram_test.sdc | Andrew | tb_sdram_ctrl (checking SDRAM model + sdram_mem_test) | `tb_sdram_ctrl: errors=0 -> PASS` |
| top.v, top.sdc, Quartus project | Omar / Eyad | tb_top_loopback (whole design, jumpers modelled) | `tb_top_loopback: errors=0 -> PASS` |
| hmi_status, hmi_jtag (PC dashboard, not in the hand-off document) | Eyad | tb_hmi_status; tb_top_loopback part 3 (snapshot, PC switch override, PC clear) | `tb_hmi_status: errors=0 -> PASS` |
| frame_buffer_sdram, SDRAM mode of top.v (row 21) | Adham / Andrew | tb_top_loopback_sdram (whole design, frames in the checking SDRAM model) | `tb_top_loopback_sdram: errors=0 -> PASS` |

`tb_top_loopback` is Wave 3 rows 14 and 15 in simulation: video is sent, received, checked and shown, a whole VGA picture is compared pixel by pixel with the colour bars, and with SW4 on (1 frame in 10) the FCS errors are counted while the picture stays correct. Its line period is shortened with `SIM_FAST_LINES` so whole frames fit in a short run; every other number is the real one.

The pictures from `tb_video_source` (bars, gradient, square, stored image) are written to `sim/video_source_*.png`.

## History: DE10-Lite checks (before the board change)

`quartus/video_stream.qpf` (since removed) compiled in Quartus Prime Lite 25.1std (see item 1). Before the first board test:

1. **Quartus compile: done** (Quartus Prime Lite 25.1std.0, 10M50DAF484C7G). 0 errors; all slacks positive at every corner (Slow 1200mV 85C worst: setup +1.591 ns on clk_sys, hold +0.241 ns); Report Unconstrained Paths all 0. Two fixes were needed: `GPIO[20]` (clk_eth_rx) is put on a global clock network in the .qsf, because it is not a dedicated clock pin and local routing gave a -0.252 ns hold violation inside mii_rx; and `top.sdc` only puts PLL c2/c3 in a clock group when they exist (top.v does not use them yet, so Quartus removes them). Clock names are `u_pll|altpll_component|auto_generated|pll1|clk[n]`, which the wildcards match.
2. **PLL (Zeyad): done.** `DRAM_CLK_PHASE_PS` = -3000 ps (DRAM_CLK leads clk_sdram by 3 ns at 100 MHz). Source: Intel's University Program "System and SDRAM Clocks" IP shipped with Quartus 25.1std, set for MAX 10 / DE10-Lite: `ip/altera/university_program/clocks/altera_up_altpll/altera_up_altpll_hw.tcl` lines 333-340 (100 MHz, `PHASE_SHIFT -3000`), applied to its SDRAM clock output in `hdl/altera_up_altpll.v` line 149. Terasic's own demo (`DE10_LITE_SDRAM_RTL_Test.par`) was not opened; if a teammate has the System CD, compare its PLL with this value.
3. **Forwarded clock (Zeyad):** `rtl/ip/ddr_clk_out.v` uses `altddio_out`; Quartus 25.1std accepts it for MAX 10 (it becomes a DDIO output register on GPIO[0]). If a later version refuses it, either replace it with a GPIO Lite DDR output from the IP Catalog, or define the macro `TX_CLK_PLAIN` (the file says how).
4. **DCFIFO (Zeyad):** `rtl/ip/tx_dcfifo.v` instantiates Intel's `dcfifo` directly with the wizard's settings (512 × 10, show-ahead). Simulation uses `async_fifo` in its place.
5. **SDRAM (Andrew): controller and memory test written, board test still to do.** Quartus 25.1 no longer ships the Platform Designer "SDRAM Controller Intel FPGA IP" (`altera_avalon_new_sdram_controller` is listed as outdated IP), so `rtl/sdram_ctrl.v` is our own controller with the same Avalon-MM port set (close-page, CAS 3, burst 1, auto-refresh every 7 us). `tb/tb_sdram_ctrl.v` checks it against `tb/sdram_model.v`, which flags any timing or sequencing violation, and runs `sdram_mem_test` on it (`tb_sdram_ctrl: errors=0 -> PASS`, run with Questa 25.1). The board test is the `sdram_test` revision of `quartus/video_stream.qpf` (Integration guide, Part E3). **Datasheet check: done.** The controller's timing parameters, the checking model and the I/O numbers in `constraints/sdram_test.sdc` were compared with the ISSI IS42S16320D datasheet (AC table p. 20, initialisation p. 23-24), taking the worse of the -6 and -7 grades: every controller wait meets or exceeds it (tRCD/tRP 30 ns vs 18, tRC 80 vs 60, tMRD 30 vs 14, refresh every 7.0 us vs 7.81 us, 250 us power-up vs 200 us), and the SDC values match the table exactly. The DE10-Lite manual and schematic only say "32Mx16"; the IS42S16320D part name comes from board users (LiteX DE10-Lite target), so the marking on chip U4 is worth a glance. **SDRAM mode (row 21): wired, simulated.** `top.v` parameter `SDRAM_MODE = 1` (revision `video_stream_sdram`, Integration guide Part E4) replaces `frame_buffer_rx` with `frame_buffer_sdram` + `sdram_frame_store` + `sdram_ctrl`; `tb_top_loopback_sdram` passes with 0 SDRAM model errors and 0 dropped pixels. With `SDRAM_MODE = 0` the SDRAM pins are held idle. Board test after row 19.
7. **PC dashboard (HMI): compiled, board test still to do.** Quartus Prime Lite 25.1std, main at 5ed65fa (10 Dec), both revisions: 0 errors, 0 critical warnings, every slack positive; the `altsource_probe` instance `HMI0` is in both netlists and `altera_reserved_tck` is constrained at 30 MHz in its own asynchronous group (one harmless "Overwriting existing clock: altera_reserved_tck" warning; only the JTAG pins tdi/tms/tdo are unconstrained, as usual). `video_stream`: 5,457 LEs, 3,164 registers, 123 M9K; worst setup/hold clk_sys +1.579 / +0.092 ns, altera_reserved_tck +11.147 / +0.147 ns. `video_stream_sdram`: 5,758 LEs, 3,508 registers, 36 M9K; clk_sys +2.410 / +0.087 ns, altera_reserved_tck +12.651 / +0.147 ns, PLL clk2 (SDRAM) +1.876 / +0.100 ns. The bridge and the app were run on that PC against `hmi/test/mock_quartus.tcl` (snapshot handshake and `/api/state` correct). Still to do with a USB-Blaster plugged in: program `video_stream.sof`, `quartus_stp -t hmi/hmi_bridge.tcl list`, then `python hmi/hmi_app.py`.
6. **Header pin numbers (Zeyad, handbook 8.8):** `quartus/video_stream.qsf` uses the Terasic System Builder FPGA pin locations for `GPIO[0..35]`. The physical 2×20 header pin numbers in `docs/integration.md` still need Zeyad's check.

## Decisions taken while writing (for the integration lead to confirm)

- **Stream handshake:** a byte moves when `valid` and `ready` are both 1, on every link of the transmit chain (udp_ip_tx → mac_tx → error_injector → mii_tx).
- **Pixel word:** `{R[3:0], G[3:0], B[3:0]}`; two pixels a, b are sent as the 24-bit word `{a, b}`, which is the handbook's `{Ra,Ga} {Ba,Rb} {Gb,Bb}`.
- **IP identification:** 0 after reset, incremented before each line, so the first line carries 1 (as `make_test_frame.py`).
- **frame_commit** is not pulsed for the very first frame after reset (nothing came before it).
- **udp_ip_rx error classes:** `ip_err` = EtherType, version, IP length, protocol, checksum or byte count; `udp_drop` = destination IP, port, UDP length or line number. Frames with `frame_good = 0` are not counted again (mac_rx already counted them).
- **line_scheduler `late`** is a one-clock pulse per skipped slot.
- **LEDR7-4** (left free by the stats_display card) show link clock present, line missing, sender late and receive FIFO overflow (design review, `docs/REVIEW.md`).
- **Extra ports** beyond the cards: `mii_tx` has `rst` and `rst_tx` (one reset per clock); `frame_buffer_rx` has `rst_sys` and `rst_pix`; `perf_monitor` outputs the readings; `stats_display` converts the one on show to decimal (one sequential `bin2bcd16`; the EP4CE6 had no room for four). No card port was renamed or removed.
- **New constants** in `project_params.vh`: `PERF_WINDOW_CLKS`, `LAT_SAMPLES_LOG2`, `TICKS_TO_US_MUL`, `LED_HOLD_CLKS`, and `LINE_PERIOD_CLKS` = 1 500 only when `SIM_FAST_LINES` is defined.

## Reference repositories

- `Shehab-Hesham/Lorenz-DE10-Lite-Verilog`: DE10-Lite pin locations (System Builder `.qsf`) and the `altpll` instance style; `vga_timing` follows the same counter structure as its `video_sync_generator`.
- `LispEngineer/EthernetRepeater`: the `altddio_out` and `dcfifo` instance styles used in `rtl/ip/`.
- `alexforencich/verilog-ethernet`, `Dudestin/udp_camera_streaming`, `adamchristiansen/fpga-ethernet-udp`: same valid/ready byte-stream and line-per-packet structure; no code copied.
- `Shehab-Hesham/SNN_Chaos_Synchronization_FPGAs` (SPI master/slave): not used, because the hand-off document specifies an MII link between the boards, not SPI.
