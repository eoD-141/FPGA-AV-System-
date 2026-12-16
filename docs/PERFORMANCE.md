# Resource and performance figures (RZ-EasyFPGA A2.2, 16 Dec 2026)

The full audio-video design fits the Cyclone IV E EP4CE6E22C8 at 84% of its
logic (5,294 of 6,272 logic elements) and meets timing on every clock.
That is down from 95% (5,943) after two trims on 16 Dec: the dashboard
counters moved into block RAM, and the audio playback rate control was
narrowed. It sends 160 x 120 video at 30 fps plus
48.8 kHz audio, which uses 10.6% of the 100 Mbps link.

Where the numbers come from:

- Resource and timing figures come from Quartus Prime 25.1std.0 Build 1129
  (Lite). The current build is commit fa7bfd7 (branch
  `feat/slim-audio-playback`). The first trim is d18092d (PR 8), and the
  figures before any trim are from a36e93b, built on 15 Dec.
- Link figures are worked out from `rtl/project_params.vh` and the audio blocks.
- Latency comes from simulation.

A teammate also compiled main independently on their own PC (a ZIP download
taken after PR 6). Their build reported the same worst-case setup, hold,
recovery and removal slacks at all three corners.

None of these figures has been measured on the boards yet (see the end of this page).

The core-only build (revision `av_core`: no monitoring, dashboard, error
injector or preview) uses 3,273 logic elements (52%); its figures are in
[CORE_BUILD.md](CORE_BUILD.md).

## Device resources

| Resource | av_system now (fa7bfd7) | after the first trim (d18092d) | before the trims (15 Dec) | sdram_test | Available |
| --- | --- | --- | --- | --- | --- |
| Logic elements | 5,294 (84%) | 5,460 (87%) | 5,943 (95%) | 397 (6%) | 6,272 |
| Combinational functions | 4,702 (75%) | 4,870 (78%) | 5,648 (90%) | 352 | 6,272 |
| Dedicated logic registers | 3,144 (50%) | 3,216 (51%) | 3,504 (56%) | 246 | 6,272 |
| Memory bits | 62,528 (23%) | 62,528 | 62,016 (22%) | 0 | 276,480 |
| M9K blocks | 14 (47%) | 14 | 13 (43%) | 0 | 30 |
| 9-bit embedded multipliers | 14 (47%) | 14 | 14 | 0 | 30 |
| PLLs | 1 | 1 | 1 | 1 | 2 |
| User pins | 80 (87%) | 80 | 80 | 56 | 92 |

978 logic elements are free, up from 329 before the trims.

What the trims changed:

- `hmi_status` keeps its 11 counters in an M9K block, updated by one shared
  adder. It went from 1,203 to 527 LEs.
- `perf_monitor` keeps latencies in 22 bits instead of 32. It went from 543
  to 450 LEs.
- `rx_playback` (audio playback rate control) works in rate units of 0.954
  ppm instead of 0.0019 ppm, so its PI controller uses 14-15 bit registers
  and shift-add gains, and its clock generator a 23-bit accumulator. It went
  from 453 to 281 LEs, and the two constant multipliers that Quartus built
  from logic (75 LEs) are gone. Rate tracking in `tb_playback` matches the
  old controller within a few percent at +1000, +3000 and -3000 ppm.

None of these changes affects the link or video paths. The first trim saved
483 LEs, less than its drop in combinational functions (778), because Quartus
packed fewer registers into the same cells as logic in that placement. The
second saved 166.

## Clocks: Fmax and slack

Every clock meets its target with room to spare. In the table, slack is in ns
and total negative slack is 0 everywhere. "Hold slack" is the worst hold slack
at any corner, which is the fast 0C corner for every clock.

| Clock | Target (MHz) | Fmax, slow 85C (MHz) | Fmax, slow 0C (MHz) | Setup slack, slow 85C | Hold slack |
| --- | --- | --- | --- | --- | --- |
| clk_sys (CLK_50 pin) | 50 | 66.81 | 72.10 | 5.033 | 0.097 |
| clk_sdram, PLL c2 | 100 | 132.84 | 142.35 | 1.710 | 0.184 |
| SDRAM clock pin (PLL c3) | 100 | I/O timing | I/O timing | 1.065 | 2.701 |
| clk_eth_tx, PLL c0 | 25 | 125.02 | 133.51 | 32.001 | 0.186 |
| clk_pix (VGA), PLL c1 | 25 | 117.87 | 125.42 | 31.516 | 0.186 |
| clk_eth_rx (ETH_RX_CLK pin) | 25 | 78.91 (restricted) | 78.49 (restricted) | 13.689 | 0.185 |
| JTAG (USB-Blaster) | 30 | 91.85 | 97.48 | 11.223 | 0.186 |

Each build places the design differently, so some Fmax values move up and
some move down from build to build. Every clock still has a large margin, and the
tightest point, the SDRAM pins, did not change.

In `sdram_test`, clk_sdram reaches 155.28 MHz at slow 85C and 165.84 MHz at slow 0C.

Fmax covers only paths inside the chip. The SDRAM pins also depend on board
trace delay, so the SDRAM clock phase (-3000 ps) still has to be checked with
`sdram_test` on the board.

The only unconstrained ports are the JTAG pins (tdi, tms and tdo).

## Resource use per block

The figures are from the fit report's "Resource Utilization by Entity" table
of the current build fa7bfd7 (same RTL, constraints and Quartus files as main
after PR 9). Rows starting with "-" are inside the block above them. Quartus
counts some shared cells in more than one block, so the LE column adds up to
5,362 (with 56 LEs at the top level itself) against the 5,294 total.
Registers, memory bits and multipliers add up exactly (top holds 32
registers itself). The last column is the 15 Dec build, before the trims;
blank where that report grouped the block differently.

| Block | LEs | Registers | Memory bits | M9K | 9-bit multipliers | LEs on 15 Dec |
| --- | --- | --- | --- | --- | --- | --- |
| **top, total** | **5,294** | **3,144** | **62,528** | **14** | **14** | 5,943 |
| audio_rx | 582 | 411 | 28,416 | 4 | 2 | 721 |
| - rx_playback | 281 | 185 | 0 |  | 2 | 441 |
| - audio_pkt_sink (packet sink) | 161 | 100 | 3,840 | 1 |  | 160 |
| - jitter buffer (sync_fifo) | 140 | 126 | 24,576 | 3 |  | 140 |
| hmi_status (PC dashboard counters) | 526 | 185 | 1,024 | 2 |  | 1,203 |
| udp_ip_rx | 491 | 342 | 3,840 | 1 |  | 467 |
| udp_ip_tx | 451 | 233 | 0 |  |  | 451 |
| perf_monitor | 450 | 210 | 0 |  | 12 | 543 |
| frame_buffer_sdram | 397 | 295 | 14,336 | 3 |  | 380 |
| stats_display | 299 | 193 | 0 |  |  | 299 |
| - bin2bcd16 | 67 | 61 | 0 |  |  | 67 |
| audio_tx | 248 | 215 | 9,984 | 2 |  | 241 |
| mac_rx | 218 | 117 | 0 |  |  | 218 |
| mac_tx | 203 | 65 | 0 |  |  | 199 |
| board_io | 174 | 127 | 0 |  |  | 174 |
| mii_tx | 158 | 124 | 4,608 | 1 |  | 153 |
| - tx_dcfifo | 116 | 102 | 4,608 | 1 |  | 111 |
| preview | 158 | 56 | 0 |  |  | 158 |
| sdram_ctrl | 144 | 90 | 0 |  |  | 139 |
| mii_rx | 137 | 97 | 320 | 1 |  | 135 |
| JTAG hub (sld_hub, added by Quartus) | 134 | 78 | 0 |  |  | 131 |
| video_source | 129 | 34 | 0 |  |  | 129 |
| seg7_mux | 126 | 59 | 0 |  |  | 125 |
| hmi_jtag | 90 | 73 | 0 |  |  | 90 |
| line_scheduler | 52 | 41 | 0 |  |  |  |
| link_arbiter | 40 | 4 | 0 |  |  |  |
| error_injector | 39 | 20 | 0 |  |  |  |
| vga_dither | 15 | 3 | 0 |  |  |  |
| vga_timing | 3 | 0 | 0 |  |  |  |
| 15 sync_2ff synchronizers | 32 | 30 | 0 |  |  |  |
| 5 reset_sync | 10 | 10 | 0 |  |  |  |

The largest blocks are the audio receiver (`audio_rx`), the dashboard
counters (`hmi_status`) and the UDP/IP receiver and sender.
`perf_monitor` uses 12 of the 14 multiplier elements (latency to
microseconds) and `rx_playback` the other 2.

## Power (Quartus estimate)

Quartus PowerPlay power analysis on the compiled design, default settings
(vectorless, no simulation toggle data), 25C ambient. Quartus rates the
confidence "Low: user provided insufficient toggle rate data", so treat it as
an estimate, not a measurement. It covers the FPGA only, not the SDRAM,
microphone, DAC or the rest of the board. Both builds used the same settings,
so they can be compared with each other.

| | 15 Dec (a36e93b) | Now (fa7bfd7) | Change |
| --- | --- | --- | --- |
| Total thermal power | 173.67 mW | 169.55 mW | -2.4% |
| Core dynamic | 60.92 mW | 56.96 mW | -6.5% |
| Core static | 49.13 mW | 48.98 mW | -0.3% |
| I/O | 63.62 mW | 63.61 mW | 0% |

Estimated junction temperature: 27.5C (no board thermal model).

## Link bandwidth

Video and audio use the same 294-byte UDP/IPv4 frame: video on port 5000,
audio on port 5001. On the cable, one frame is 7 preamble + 1 SFD + 294 bytes
= 302 bytes, followed by a 12-byte gap. That makes 314 byte times, or 25.12 us
at 100 Mbps.

| Stream | Frames per second | Payload per frame | Payload rate | On the wire (with preamble and gap) | Share of 100 Mbps |
| --- | --- | --- | --- | --- | --- |
| Video | 3,600 (120 lines x 30 fps) | 240 bytes (160 pixels x 12 bits) | 6.91 Mbps | 9.04 Mbps | 9.0% |
| Audio | 610.4 (48,828 samples/s / 80) | 240 bytes (80 samples x 24 bits) | 1.17 Mbps | 1.53 Mbps | 1.5% |
| Total | 4,210.4 | | 8.08 Mbps | 10.58 Mbps | 10.6% |

- Video: `line_scheduler` sends one line every 13,889 clk_sys cycles, which is
  277.8 us, so 3,600 lines/s.
- Audio: the I2S clock gives 50 MHz / 1,024 = 48,828 samples/s from one
  microphone.
- The arbiter sends video first. Audio packets fit in the gaps, because a
  frame takes 25 us of each 278 us line slot.

## Video and audio format

| Item | Value |
| --- | --- |
| Sent picture | 160 x 120 pixels, RGB444 (12 bits per pixel), 30 fps |
| Frame buffer | 3 frames in SDRAM (frame_buffer_sdram + sdram_ctrl at 100 MHz) |
| VGA output | 640 x 480 at 59.52 Hz (25 MHz pixel clock, 800 x 525), picture scaled 4x |
| VGA colour | 1 bit per colour on this board, 4x4 ordered dithering from 12 bits |
| Video sources | colour bars, gradient, moving square, flat grey (the stored image does not fit the EP4CE6) |
| Audio | INMP441 mic in, PCM5102A DAC out, 24-bit mono, 48,828 samples/s |
| Audio packet | 80 samples (1.64 ms of sound) |
| Audio playback | 1,024-sample jitter buffer, starts at 360 samples, holds an average of 300 (about 6.1 ms) |

## Latency and throughput readings

| Reading | Value | Where it comes from |
| --- | --- | --- |
| Line latency, loopback | 31 us (average of 256 lines) | `tb_top_loopback` and `tb_top_loopback_sdram`. About 6 us to fill the `mii_tx` FIFO, 24.2 us on the cable (302 bytes), then a few clocks in the receiver |
| Throughput on the display ("t" page) | 10.1 Mbps (10.17 exact; the display truncates) | 4,210 frames/s x 302 bytes x 8, counted the way `perf_monitor` counts: every byte from the cable, preamble included, gaps not counted |
| Link limit | 96.0 Mbps, or 331 video frames/s | overload simulation, [STRESS_TESTS.md](STRESS_TESTS.md) |
| Audio delay, mic to DAC | about 8 ms | 1.64 ms to fill a packet, plus about 6.1 ms in the playback buffer |

Reading the figures on the board:

- Throughput: press KEY4 until the display shows the "t" page.
- Latency: use loopback (DIP2 ON, ETH_TX jumpered to ETH_RX), so that both
  timestamps come from one counter. Press KEY4 until the display shows the "L"
  page; the value is in microseconds.

The PC dashboard shows both readings, and also the minimum and maximum latency.

## Still to measure on the boards

1. `sdram_test.sof`: LED0 on and LED1 off means the SDRAM clock phase works.
   If LED1 lights, sweep `DRAM_CLK_PHASE_PS`.
2. Throughput (expect 10.1 Mbps) and loopback latency (expect about 31 us).
3. Audio from mic to DAC: listen for gaps, and check the dashboard's lost,
   filled and underrun counters.
4. A .jic file, so the design stays in the board's flash after power-off.
