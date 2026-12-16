# Core-only build: resources, timing and power (16 Dec 2026)

The core-only build is the audio-video link with every auxiliary feature taken
out. It is what the paper's resource figures describe: the data path itself,
without the monitoring and test features that help during development.

It uses 3,273 of the EP4CE6E22C8's 6,272 logic elements (52%) and meets timing
on every clock. The full design (`av_system`) uses 5,294 (84%), so the
auxiliary features cost 2,021 logic elements.

Where the numbers come from:

- Quartus Prime 25.1std.0 Build 1129 (Lite), revision `av_core`, commit
  7cb9e82 (branch `feat/core-only-build`), compiled on Eyad's PC on
  16 Dec 2026: 0 errors, 0 critical warnings, 50 warnings.
- The full-design figures are from commit fa7bfd7 (see
  [PERFORMANCE.md](PERFORMANCE.md)).
- None of these figures has been measured on the boards.

## What the core build keeps and removes

The build is the same `rtl/top.v` with the Verilog macro `CORE_ONLY` defined
(set in `quartus/av_core.qsf`).

| Kept (core) | Removed (auxiliary) |
| --- | --- |
| Video source, line scheduler, link arbiter | `perf_monitor` (throughput and latency counters) |
| UDP/IPv4 transmit and receive, MAC, MII | `stats_display`, `seg7_mux` (7-segment pages); the display is driven dark |
| Audio transmit (I2S mic, packetizer) | `hmi_status`, `hmi_jtag` (PC dashboard over JTAG) |
| Audio receive (jitter buffer, concealment, drift control, I2S DAC) | `error_injector` (bypassed: the link carries the frames as they are) |
| SDRAM controller and triple frame buffer, VGA timing and dither | `preview` (local video preview; VGA always shows the received video) |
| `board_io` (keys, DIP switches, debouncing) | |
| A plain 32-bit timestamp counter for the frame header | |
| LEDs: link up, transmit active, frame received, any error | |

Simulation: `tb_top_two_boards` passes with `CORE_ONLY` defined (two boards,
video and audio, cable cut and replug, receive clock glitch):

```bash
iverilog -g2005 -DSIMULATION -DCORE_ONLY -DSIM_FAST_LINES -I rtl -o core.vvp \
  tb/tb_top_two_boards.v rtl/*.v rtl/ip/*.v rtl/audio/*.v
vvp core.vvp     # last line: tb_top_two_boards: errors=0 -> PASS
```

`tb_top_loopback` checks the 7-segment and dashboard blocks, so it runs only
on the full design.

## Device resources

| Resource | Core build (av_core) | Full design (av_system) | Available |
| --- | --- | --- | --- |
| Logic elements | 3,273 (52%) | 5,294 (84%) | 6,272 |
| Combinational functions | 2,781 (44%) | 4,702 (75%) | 6,272 |
| Dedicated logic registers | 2,113 (34%) | 3,144 (50%) | 6,272 |
| Total registers (incl. I/O) | 2,185 (33%) | | 6,684 |
| Memory bits | 61,504 (22%) | 62,528 (23%) | 276,480 |
| M9K blocks | 12 (40%) | 14 (47%) | 30 |
| 9-bit embedded multipliers | 2 (7%) | 14 (47%) | 30 |
| PLLs | 1 (50%) | 1 | 2 |
| User pins | 80 (87%) | 80 | 92 |
| Global clocks | 7 | | 10 |
| LABs | 252 | | 392 |

The two 9-bit multiplier elements form one 18 x 18 multiplier in `audio_rx`
(the 120-frame buffer-level average). The full design's other 12 are in
`perf_monitor`.

## Resource use per block

Logic cells from the Quartus Fitter's resource-use-by-entity table. The rows
add up to 3,331, a little more than the 3,273 total, because Quartus counts a
cell shared by two blocks in both.

| Block | Logic cells | Registers | Memory bits | M9K |
| --- | --- | --- | --- | --- |
| `audio_rx` (jitter buffer, concealment, drift control, DAC) | 583 | 411 | 28,416 | 4 |
| `udp_ip_tx` | 455 | 233 | | |
| `frame_buffer_sdram` | 385 | 279 | 14,336 | 3 |
| `udp_ip_rx` | 381 | 245 | 3,840 | 1 |
| `audio_tx` (I2S mic, packetizer) | 246 | 215 | 9,984 | 2 |
| `mac_rx` | 209 | | | |
| `mac_tx` | 200 | | | |
| `mii_tx` | 157 | | 4,608 | 1 |
| `sdram_ctrl` | 140 | | | |
| `video_source` | 129 | | | |
| `board_io` | 102 | | | |
| `mii_rx` | 100 | | 320 | 1 |
| `top` (own logic: timestamp, LEDs, glue) | 88 | 64 | | |
| `line_scheduler` | 52 | | | |
| `link_arbiter` | 39 | | | |
| `vga_timing` | 31 | | | |
| `vga_dither` | 15 | | | |
| `sync_2ff`, `reset_sync` | about 2 each | | | |

Grouped: network stack (`udp_ip_tx`, `udp_ip_rx`, `mac_tx`, `mac_rx`,
`mii_tx`, `mii_rx`, `link_arbiter`) 1,541; audio (`audio_tx`, `audio_rx`) 829;
video and frame store (`video_source`, `line_scheduler`, `frame_buffer_sdram`,
`sdram_ctrl`, `vga_timing`, `vga_dither`) 752.

## Clocks: Fmax and slack

Slack in ns; total negative slack is 0 at every corner. Setup slack is at the
slow 85C corner, hold slack is the worst at any corner (fast 0C).

| Clock | Target (MHz) | Fmax, slow 85C (MHz) | Setup slack | Hold slack |
| --- | --- | --- | --- | --- |
| clk_sys (CLK_50 pin) | 50 | 76.93 | 7.002 | 0.141 |
| clk_sdram, PLL c2 | 100 | 130.29 | 1.710 | 0.179 |
| SDRAM clock pin (PLL c3) | 100 | I/O timing | 1.065 | 2.701 |
| clk_eth_tx, PLL c0 | 25 | 110.68 | 30.965 | 0.187 |
| clk_pix (VGA), PLL c1 | 25 | 146.95 | 33.195 | 0.187 |
| clk_eth_rx (ETH_RX_CLK pin) | 25 | 79.23 (restricted 78.91) | 13.689 | 0.186 |

There is no JTAG clock in this build, because the dashboard is removed.

## Power

Quartus Power Analyzer, vectorless (no switching activity file), 25C
ambient, confidence low. FPGA only, not the board.

| | Core build | Full design |
| --- | --- | --- |
| Total | 158.69 mW | 169.55 mW |
| Core dynamic | 43.79 mW | 56.96 mW |
| Core static | 48.70 mW | 48.98 mW |
| I/O | 66.19 mW | 63.61 mW |

Junction temperature for the core build: 27.4C.

## Warnings worth knowing

- 18 output pins are constant: the 7-segment pins (SEG, DIG) are driven dark
  on purpose, and DRAM_ADDR[9], DRAM_ADDR[11], BA[1:0], CS_N (tied low) and
  CKE (tied high) are constant in the full design too.

## How to build it

1. Open `quartus/av_system.qpf` and choose the revision `av_core`
   (Project > Revisions).
2. Processing > Start Compilation.
3. Reports are in `quartus/output_files/av_core.*.rpt`. The resource table
   above is in `av_core.fit.rpt` (Fitter Resource Usage Summary and Resource
   Utilization by Entity), timing in `av_core.sta.rpt`, power in
   `av_core.pow.rpt` (Processing > Power Analyzer Tool).

`av_core.sof` should run on the boards like `av_system.sof`, without the
7-segment display and the PC dashboard; it has not been tried on the boards yet.
