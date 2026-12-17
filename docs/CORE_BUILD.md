# Core-only build: resources, timing and power (17 Dec 2026)

The core-only build is the audio-video link with every auxiliary feature taken
out. It is what the paper's resource figures describe: the data path itself,
without the monitoring and test features that help during development.

It uses 3,241 of the EP4CE6E22C8's 6,272 logic elements (52%) and meets timing
on every clock. The full design (`av_system`) uses 5,065 (81%), so the
auxiliary features cost 1,824 logic elements.

Where the numbers come from:

- Quartus Prime 25.1std.0 Build 1129 (Lite), revision `av_core`, commit
  ac0526b (branch `feat/slim-round3`), compiled on Eyad's PC on
  17 Dec 2026: 0 errors, 0 critical warnings, 50 warnings. The first core
  build (7cb9e82, 16 Dec) used 3,273 LEs; the 17 Dec trim of `udp_ip_rx`
  saved most of the difference.
- The full-design figures are from the same commit (see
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
| Logic elements | 3,241 (52%) | 5,065 (81%) | 6,272 |
| Combinational functions | 2,779 (44%) | 4,538 (72%) | 6,272 |
| Dedicated logic registers | 2,090 (33%) | 3,067 (49%) | 6,272 |
| Total registers (incl. I/O) | 2,162 | 3,139 | |
| Memory bits | 61,504 (22%) | 62,528 (23%) | 276,480 |
| M9K blocks | 12 (40%) | 14 (47%) | 30 |
| 9-bit embedded multipliers | 2 (7%) | 6 (20%) | 30 |
| PLLs | 1 (50%) | 1 | 2 |
| User pins | 80 (87%) | 80 | 92 |

The two 9-bit multiplier elements form one 18 x 18 multiplier in `audio_rx`
(the 120-frame buffer-level average). The full design's other 4 are in
`perf_monitor`.

## Resource use per block

Logic cells from the Quartus Fitter's resource-use-by-entity table. The rows
add up to 3,309, a little more than the 3,241 total, because Quartus counts a
cell shared by two blocks in both.

| Block | Logic cells | Registers | M9K |
| --- | --- | --- | --- |
| `audio_rx` (jitter buffer, concealment, drift control, DAC) | 583 | 411 | 4 |
| `udp_ip_tx` | 453 | 233 | |
| `frame_buffer_sdram` | 387 | 279 | 3 |
| `udp_ip_rx` | 356 | 222 | 1 |
| `audio_tx` (I2S mic, packetizer) | 248 | 215 | 2 |
| `mac_rx` | 209 | 113 | |
| `mac_tx` | 199 | 64 | |
| `mii_tx` | 159 | 124 | 1 |
| `sdram_ctrl` | 136 | 90 | |
| `video_source` | 129 | 34 | |
| `mii_rx` | 106 | 81 | 1 |
| `board_io` | 102 | 74 | |
| `top` (own logic: timestamp, LEDs, glue) | 86 | 64 | |
| `line_scheduler` | 52 | 41 | |
| `link_arbiter` | 39 | 4 | |
| `vga_timing` | 31 | 20 | |
| `vga_dither` | 15 | 3 | |
| 5 `reset_sync` | 10 | 10 | |
| 4 `sync_2ff` | 9 | 8 | |

Grouped: network stack (`udp_ip_tx`, `udp_ip_rx`, `mac_tx`, `mac_rx`,
`mii_tx`, `mii_rx`, `link_arbiter`) 1,521; audio (`audio_tx`, `audio_rx`) 831;
video and frame store (`video_source`, `line_scheduler`, `frame_buffer_sdram`,
`sdram_ctrl`, `vga_timing`, `vga_dither`) 750.

## Clocks: Fmax and slack

Slack in ns; total negative slack is 0 at every corner. Setup slack is at the
slow 85C corner, hold slack is the worst at any corner (fast 0C).

| Clock | Target (MHz) | Fmax, slow 85C (MHz) | Fmax, slow 0C (MHz) | Setup slack | Hold slack |
| --- | --- | --- | --- | --- | --- |
| clk_sys (CLK_50 pin) | 50 | 73.00 | 77.01 | 6.301 | 0.147 |
| clk_sdram, PLL c2 | 100 | 125.41 | 133.65 | 1.710 | 0.178 |
| SDRAM clock pin (PLL c3) | 100 | I/O timing | I/O timing | 1.065 | 2.701 |
| clk_eth_tx, PLL c0 | 25 | 127.65 | 136.72 | 32.166 | 0.186 |
| clk_pix (VGA), PLL c1 | 25 | 147.65 | 157.33 | 33.227 | 0.187 |
| clk_eth_rx (ETH_RX_CLK pin) | 25 | 79.23 (restricted 78.91) | 80.39 (restricted 78.49) | 13.689 | 0.184 |

There is no JTAG clock in this build, because the dashboard is removed. The
worst clk_sys path is inside `mac_rx` (`crc` to `quiet`, 8 logic levels).
`mac_rx` was not edited, and the first core build reached 76.93 MHz on this
clock, so the difference probably comes from placement; I cannot confirm
that.

## Power

Quartus Power Analyzer, vectorless (no switching activity file), 25C
ambient, confidence low. FPGA only, not the board.

| | Core build | Full design |
| --- | --- | --- |
| Total | 158.70 mW | 168.69 mW |
| Core dynamic | 43.83 mW | 56.09 mW |
| Core static | 48.71 mW | 48.94 mW |
| I/O | 66.16 mW | 63.66 mW |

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
