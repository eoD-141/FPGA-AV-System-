# Resource and performance figures (RZ-EasyFPGA A2.2, 17 Dec 2026)

The full audio-video design fits the Cyclone IV E EP4CE6E22C8 at 81% of its
logic (4,975 of 6,272 logic elements, 79%) and meets timing on every clock.
That is down from 95% (5,943) on 15 Dec, after four rounds of trimming
(16-17 Dec). It sends 160 x 120 video at 59.52 fps plus 48.8 kHz audio, which
uses 19.5% of the 100 Mbps link, and a video line reaches the receiver about
25 us after it is sent.

On 17 Dec the frame rate went from 30 to 59.52 fps (one new picture on every
VGA refresh) and `mii_tx` began sending each frame before it is fully
buffered, which took the line latency from 31 to about 25 us. Both changes
were made without raising resource use: with the key debounce moved to a
shared 1 ms tick in the same round, the design uses 4,975 logic elements
against 5,065 before, with the same memory, multipliers and pins
(`DESIGN_RATIONALE.md`, ADR 6, 7 and 8).

Where the numbers come from:

- Resource and timing figures come from Quartus Prime 25.1std.0 Build 1129
  (Lite). The current build is commit 1d62cea (branch
  `feat/fps60-cut-through`). Earlier builds: 1d2b965 (17 Dec, 59.52 fps
  before the debounce trim: 5,057 LEs), ac0526b (17 Dec, PR 12, 30 fps),
  fa7bfd7 (16 Dec, after PR 9), d18092d (16 Dec, PR 8) and
  a36e93b (15 Dec, before any trim).
- Link figures are worked out from `rtl/project_params.vh` and the audio blocks.
- Latency comes from simulation.

On 16 Dec a teammate compiled main independently on their own PC and got the
same resource counts and slacks, and a byte-identical `.pof`.

None of these figures has been measured on the boards yet (see the end of this page).

The core-only build (revision `av_core`: no monitoring, dashboard, error
injector or preview) uses 3,203 logic elements (51%); its figures are in
[CORE_BUILD.md](CORE_BUILD.md). Why each trim was made, and the one that was
undone, is in [DESIGN_RATIONALE.md](DESIGN_RATIONALE.md).

## Device resources

| Resource | av_system now (1d62cea, 59.52 fps) | 17 Dec (ac0526b, 30 fps) | 16 Dec (fa7bfd7) | 15 Dec, before the trims | sdram_test | Available |
| --- | --- | --- | --- | --- | --- | --- |
| Logic elements | 4,975 (79%) | 5,065 (81%) | 5,294 (84%) | 5,943 (95%) | 397 (6%) | 6,272 |
| Combinational functions | 4,430 (71%) | 4,538 (72%) | 4,702 (75%) | 5,648 (90%) | 352 | 6,272 |
| Dedicated logic registers | 2,982 (48%) | 3,067 (49%) | 3,144 (50%) | 3,504 (56%) | 246 | 6,272 |
| Memory bits | 62,528 (23%) | 62,528 | 62,528 | 62,016 (22%) | 0 | 276,480 |
| M9K blocks | 14 (47%) | 14 | 14 | 13 (43%) | 0 | 30 |
| 9-bit embedded multipliers | 6 (20%) | 6 | 14 | 14 | 0 | 30 |
| PLLs | 1 | 1 | 1 | 1 | 1 | 2 |
| User pins | 80 (87%) | 80 | 80 | 80 | 56 | 92 |

1,297 logic elements are free, up from 329 before the trims (6,272 - 4,975).
Since 15 Dec the design has lost 968 logic elements (16%) and 8 multiplier
elements. Quartus reports 0 errors, 0 critical warnings and 38 warnings (the
same messages as the ac0526b build).

What the trims changed:

- 16 Dec, PR 8: `hmi_status` keeps its 11 counters in an M9K block, updated
  by one shared adder (1,203 to 527 LEs). `perf_monitor` keeps latencies in
  22 bits instead of 32 (543 to 450 LEs).
- 16 Dec, PR 9: `rx_playback` (audio playback rate control) works in rate
  units of 0.954 ppm, with 14-15 bit registers, shift-add gains and a 23-bit
  clock accumulator (453 to 281 LEs).
- 17 Dec, this round:
  - `hmi_status` takes the switch inputs already synchronized by `board_io`
    (its own 10 `sync_2ff` are gone). It no longer freezes the pending event
    counts during a snapshot copy (the `frz` registers). Counters in one
    snapshot can now be up to 11 clocks apart. 526 to 380 LEs.
  - `udp_ip_rx` commits a received line from the header registers directly,
    instead of copying line, frame and timestamp into a second set first
    (491 to 431 LEs; 381 to 356 in the core build).
  - `perf_monitor` converts average, minimum and maximum to microseconds one
    after another in one shared multiplier. Multiplier elements went from 12
    to 4, and LEs stayed about the same (450 to 447).
  - Tried and undone: a one-clock IP header checksum in `udp_ip_tx`. It saved
    no LEs and lowered clk_sys Fmax to 62.29 MHz (DESIGN_RATIONALE.md, ADR 4).

None of these changes alters the link format or the video path.

## Clocks: Fmax and slack

Every clock meets its target with room to spare. In the table, slack is in ns
and total negative slack is 0 everywhere. "Hold slack" is the worst hold slack
at any corner, which is the fast 0C corner for every clock.

| Clock | Target (MHz) | Fmax, slow 85C (MHz) | Fmax, slow 0C (MHz) | Setup slack, slow 85C | Hold slack |
| --- | --- | --- | --- | --- | --- |
| clk_sys (CLK_50 pin) | 50 | 68.54 | 73.78 | 5.410 | 0.134 |
| clk_sdram, PLL c2 | 100 | 132.75 | 140.27 | 1.710 | |
| SDRAM clock pin (PLL c3) | 100 | I/O timing | I/O timing | 1.065 | 2.701 |
| clk_eth_tx, PLL c0 | 25 | 125.91 | 134.73 | 32.058 | |
| clk_pix (VGA), PLL c1 | 25 | 138.50 | 145.67 | 32.780 | |
| clk_eth_rx (ETH_RX_CLK pin) | 25 | 78.55 (restricted) | 78.24 (restricted) | 13.696 | |
| JTAG (USB-Blaster) | 30 | 109.69 | 118.53 | 12.108 | |

Build 1d62cea. Hold slack is positive on every clock; the worst is clk_sys,
0.134 ns at the fast corner (empty cells: not read out for this build). The
worst clk_sys path is inside `hmi_status` (`b_i[0]` to the snapshot RAM), in
the PC dashboard logic, not the video path. In build 1d2b965 clk_sys reached
68.09 / 73.53 MHz. In build
ac0526b clk_sys reached 66.33 / 71.44 MHz, and on 16 Dec (fa7bfd7)
66.81 / 72.10 MHz.
Each build places the design differently, so some Fmax values move up and
some move down from build to build. The tightest point, the SDRAM pins, did
not change.

In `sdram_test`, clk_sdram reaches 155.28 MHz at slow 85C and 165.84 MHz at slow 0C.

Fmax covers only paths inside the chip. The SDRAM pins also depend on board
trace delay, so the SDRAM clock phase (-3000 ps) still has to be checked with
`sdram_test` on the board.

The only unconstrained ports are the JTAG pins (tdi, tms and tdo).

## Resource use per block

The figures are from the fit report's "Resource Utilization by Entity" table
of build ac0526b (30 fps). In build 1d62cea (59.52 fps, cut-through,
debounce on a 1 ms tick) the blocks that changed read: `board_io` 99 LEs and
68 registers (was 174 / 127), `mii_tx` 139 / 115 (was 156 / 124) and
`line_scheduler` 50 / 40 (was 52 / 41); the total is 4,975. Quartus counts some shared cells in more than one block,
so the LE column does not add up exactly to the total; use the total. Top
holds 58 LEs and 32 registers itself. The 16 Dec column is build fa7bfd7.

| Block | LEs | Registers | M9K | 9-bit multipliers | LEs on 16 Dec | LEs on 15 Dec |
| --- | --- | --- | --- | --- | --- | --- |
| **top, total** | **5,065** | **3,067** | **14** | **6** | 5,294 | 5,943 |
| audio_rx | 585 | 411 | 4 | 2 | 582 | 721 |
| udp_ip_tx | 456 | 233 |  |  | 451 | 451 |
| perf_monitor | 447 | 256 |  | 4 | 450 | 543 |
| udp_ip_rx | 431 | 287 | 1 |  | 491 | 467 |
| frame_buffer_sdram | 384 | 295 | 3 |  | 397 | 380 |
| hmi_status (PC dashboard counters) | 380 | 117 | 2 |  | 526 | 1,203 |
| stats_display | 298 | 193 |  |  | 299 | 299 |
| audio_tx | 245 | 215 | 2 |  | 248 | 241 |
| mac_rx | 216 | 117 |  |  | 218 | 218 |
| mac_tx | 200 | 65 |  |  | 203 | 199 |
| board_io | 174 | 127 |  |  | 174 | 174 |
| preview | 158 | 56 |  |  | 158 | 158 |
| mii_tx | 156 | 124 | 1 |  | 158 | 153 |
| sdram_ctrl | 139 | 90 |  |  | 144 | 139 |
| mii_rx | 136 | 97 | 1 |  | 137 | 135 |
| JTAG hub (sld_hub, added by Quartus) | 134 | 78 |  |  | 134 | 131 |
| video_source | 129 | 34 |  |  | 129 | 129 |
| seg7_mux | 125 | 59 |  |  | 126 | 125 |
| hmi_jtag | 90 | 73 |  |  | 90 | 90 |
| line_scheduler | 52 | 41 |  |  | 52 |  |
| link_arbiter | 40 | 4 |  |  | 40 |  |
| error_injector | 39 | 20 |  |  | 39 |  |
| vga_dither | 15 | 3 |  |  | 15 |  |
| vga_timing | 3 | 0 |  |  | 3 |  |
| 15 sync_2ff synchronizers | 32 | 30 |  |  | 32 |  |
| 5 reset_sync | 10 | 10 |  |  | 10 |  |

The largest blocks are the audio receiver (`audio_rx`), the UDP/IP sender
and receiver, and `perf_monitor`. `perf_monitor` uses 4 of the 6 multiplier
elements (latency to microseconds) and `rx_playback` inside `audio_rx` the
other 2. Small changes in blocks that were not edited (a few LEs either way)
come from placement.

## Power (Quartus estimate)

Quartus PowerPlay power analysis on the compiled design, default settings
(vectorless, no simulation toggle data), 25C ambient. Quartus rates the
confidence "Low: user provided insufficient toggle rate data", so treat it as
an estimate, not a measurement. It covers the FPGA only, not the SDRAM,
microphone, DAC or the rest of the board. All builds used the same settings,
so they can be compared with each other, but differences under 1 mW mean
little.
The default toggle rates do not follow the frame rate, so this estimate does
not show what doubling the frame rate costs in power.

| | 15 Dec (a36e93b) | 16 Dec (fa7bfd7) | 17 Dec (ac0526b, 30 fps) | Now (1d62cea, 59.52 fps) |
| --- | --- | --- | --- | --- |
| Total thermal power | 173.67 mW | 169.55 mW | 168.69 mW | 167.96 mW |
| Core dynamic | 60.92 mW | 56.96 mW | 56.09 mW | 55.39 mW |
| Core static | 49.13 mW | 48.98 mW | 48.94 mW | 48.93 mW |
| I/O | 63.62 mW | 63.61 mW | 63.66 mW | 63.64 mW |

## Link bandwidth

Video and audio use the same 294-byte UDP/IPv4 frame: video on port 5000,
audio on port 5001. On the cable, one frame is 7 preamble + 1 SFD + 294 bytes
= 302 bytes, followed by a 12-byte gap. That makes 314 byte times, or 25.12 us
at 100 Mbps.

| Stream | Frames per second | Payload per frame | Payload rate | On the wire (with preamble and gap) | Share of 100 Mbps |
| --- | --- | --- | --- | --- | --- |
| Video | 7,142.9 (120 lines x 59.52 fps) | 240 bytes (160 pixels x 12 bits) | 13.71 Mbps | 17.94 Mbps | 17.9% |
| Audio | 610.4 (48,828 samples/s / 80) | 240 bytes (80 samples x 24 bits) | 1.17 Mbps | 1.53 Mbps | 1.5% |
| Total | 7,753.2 | | 14.89 Mbps | 19.48 Mbps | 19.5% |

Until 17 Dec 2026 the video ran at 30 fps (3,600 lines/s): 9.04 Mbps for
video and 10.58 Mbps (10.6%) in all.

- Video: `line_scheduler` sends one line every 7,000 clk_sys cycles, which is
  140 us, so 7,142.9 lines/s. 120 x 7,000 = 840,000 cycles = 16.8 ms, exactly
  one VGA frame (800 x 525 at 25 MHz), so the sender makes 59.52 frames/s and
  every VGA refresh can show a new picture (`DESIGN_RATIONALE.md`, ADR 7).
- Audio: the I2S clock gives 50 MHz / 1,024 = 48,828 samples/s from one
  microphone.
- The arbiter sends video first. Audio packets fit in the gaps, because a
  frame takes 25 us of each 140 us line slot.

## Video and audio format

| Item | Value |
| --- | --- |
| Sent picture | 160 x 120 pixels, RGB444 (12 bits per pixel), 59.52 fps (30 fps until 17 Dec 2026) |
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
| Line latency, loopback | 25 us (`tb_top_loopback`) and 24 us (`tb_top_loopback_sdram`), average of 256 lines; 31 us before 17 Dec 2026 | Mostly the 24.2 us the 302 bytes take on the cable, then a few clocks in the receiver. `mii_tx` now starts a frame as soon as its first byte is in its FIFO (cut-through, `DESIGN_RATIONALE.md` ADR 6); before, it waited about 6 us for the whole frame |
| Throughput on the display ("t" page) | 18.7 Mbps (18.73 exact; the display truncates); 10.1 Mbps at 30 fps | 7,753 frames/s x 302 bytes x 8, counted the way `perf_monitor` counts: every byte from the cable, preamble included, gaps not counted |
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
2. Throughput (expect 18.7 Mbps) and loopback latency (expect about 25 us).
3. Audio from mic to DAC: listen for gaps, and check the dashboard's lost,
   filled and underrun counters.
4. A .jic file, so the design stays in the board's flash after power-off.
