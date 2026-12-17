# Core-only build: resources, timing and power (17 Dec 2026)

The core-only build is the audio-video link with every auxiliary feature taken
out. It is what the paper's resource figures describe: the data path itself,
without the monitoring and test features that help during development.

It uses 3,203 of the EP4CE6E22C8's 6,272 logic elements (51%) and meets timing
on every clock. The full design (`av_system`) uses 4,975 (79%), so the
auxiliary features cost 1,772 logic elements. It sends 160 x 120 video at
59.52 fps (19.5% of the link with audio), with about 25 us of line latency.

On 17 Dec the frame rate went from 30 to 59.52 fps and `mii_tx` began
sending each frame before it is fully buffered (`DESIGN_RATIONALE.md`, ADR 6
and 7). On its own that build (1d2b965) used 3,271 logic elements, 30 more
than the 30 fps build's 3,241, although its logic hardly changed (2,783
combinational functions against 2,779): the fitter packed registers and
look-up tables into fewer shared cells. To keep resource use from rising,
the key debounce moved to a shared 1 ms tick and `mii_tx` lost its frame
counter (ADR 8), which brings the core build to 3,203, 38 below the 30 fps
build. Memory, multipliers and pins are the same.

Where the numbers come from:

- Quartus Prime 25.1std.0 Build 1129 (Lite), revision `av_core`, commit
  1d62cea (branch `feat/fps60-cut-through`), compiled on Eyad's PC on
  17 Dec 2026: 0 errors, 0 critical warnings, 50 warnings. The 30 fps build
  ac0526b (PR 12) used 3,241 LEs, and the first core build (7cb9e82,
  16 Dec) 3,273.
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
| Logic elements | 3,203 (51%) | 4,975 (79%) | 6,272 |
| Combinational functions | 2,736 (44%) | 4,430 (71%) | 6,272 |
| Dedicated logic registers | 2,052 (33%) | 2,982 (48%) | 6,272 |
| Memory bits | 61,504 (22%) | 62,528 (23%) | 276,480 |
| M9K blocks | 12 (40%) | 14 (47%) | 30 |
| 9-bit embedded multipliers | 2 (7%) | 6 (20%) | 30 |
| PLLs | 1 (50%) | 1 | 2 |
| User pins | 80 (87%) | 80 | 92 |

The two 9-bit multiplier elements form one 18 x 18 multiplier in `audio_rx`
(the 120-frame buffer-level average). The full design's other 4 are in
`perf_monitor`.

## Resource use per block

Logic cells from the Quartus Fitter's resource-use-by-entity table of the
30 fps build ac0526b. The rows add up to 3,309, a little more than that
build's 3,241 total, because Quartus counts a cell shared by two blocks in
both. In build 1d62cea the blocks that changed read `board_io` 71 logic
cells and 46 registers, `mii_tx` 141 / 115 and `line_scheduler` 50 / 40.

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
| clk_sys (CLK_50 pin) | 50 | 82.93 | 88.36 | 7.941 | 0.135 |
| clk_sdram, PLL c2 | 100 | 125.52 | 135.10 | 1.712 | |
| SDRAM clock pin (PLL c3) | 100 | I/O timing | I/O timing | 1.065 | 2.701 |
| clk_eth_tx, PLL c0 | 25 | 118.04 | 126.17 | 31.528 | |
| clk_pix (VGA), PLL c1 | 25 | 158.60 | 166.36 | 33.695 | |
| clk_eth_rx (ETH_RX_CLK pin) | 25 | 79.23 (restricted 78.91) | 80.39 (restricted 78.49) | 13.689 | |

Build 1d62cea. Hold slack is positive on every clock; the worst is clk_sys,
0.135 ns at the fast corner (empty cells: not read out for this build). There
is no JTAG clock in this build, because the dashboard is removed. The worst
clk_sys path runs from the `mii_rx` FIFO RAM to `mac_rx`'s `quiet` counter.
In the 30 fps build ac0526b clk_sys reached 73.00 / 77.01 MHz.

## Power

Quartus Power Analyzer, vectorless (no switching activity file), 25C
ambient, confidence low. FPGA only, not the board.

| | Core build | Full design |
| --- | --- | --- |
| Total | 159.12 mW (158.70 at 30 fps) | 167.96 mW (168.69 at 30 fps) |
| Core dynamic | 44.21 mW | 55.39 mW |
| Core static | 48.71 mW | 48.93 mW |
| I/O | 66.21 mW | 63.64 mW |

The default toggle rates do not follow the frame rate, so these estimates do
not show what doubling the frame rate costs in power.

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
