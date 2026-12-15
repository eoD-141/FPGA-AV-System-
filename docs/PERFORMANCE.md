# Resource and performance figures (RZ-EasyFPGA A2.2, 15 Dec 2026)

The full audio-video design fits the Cyclone IV E EP4CE6E22C8 at 95% of its
logic and meets timing on every clock. It sends 160 x 120 video at 30 fps plus
48.8 kHz audio, which uses 10.6% of the 100 Mbps link.

Where the numbers come from:

- Resource and timing figures come from Quartus Prime 25.1std.0 Build 1129 (Lite).
  It built main at 7d4a157, which has the same source as commit a36e93b.
- Link figures are worked out from `rtl/project_params.vh` and the audio blocks.
- Latency comes from simulation.

A teammate also compiled main independently on their own PC (a ZIP download
taken after PR 6). Their build reported the same worst-case setup, hold,
recovery and removal slacks at all three corners.

None of these figures has been measured on the boards yet (see the end of this page).

## Device resources

| Resource | av_system (full design) | sdram_test | Available |
| --- | --- | --- | --- |
| Logic elements | 5,943 (95%) | 397 (6%) | 6,272 |
| Combinational functions | 5,648 (90%) | 352 | 6,272 |
| Dedicated logic registers | 3,504 (56%) | 246 | 6,272 |
| Memory bits | 62,016 (22%) | 0 | 276,480 |
| M9K blocks | 13 (43%) | 0 | 30 |
| 9-bit embedded multipliers | 14 (47%) | 0 | 30 |
| PLLs | 1 | 1 | 2 |
| User pins | 80 (87%) | 56 | 92 |

Only 329 logic elements are free. A new feature will probably need something
trimmed first (see "Resource use per block").

## Clocks: Fmax and slack

Every clock meets its target with room to spare. In the table, slack is in ns
and total negative slack is 0 everywhere. "Hold slack" is the worst hold slack
at any corner, which is the fast 0C corner for every clock.

| Clock | Target (MHz) | Fmax, slow 85C (MHz) | Fmax, slow 0C (MHz) | Setup slack, slow 85C | Hold slack |
| --- | --- | --- | --- | --- | --- |
| clk_sys (CLK_50 pin) | 50 | 67.33 | 72.30 | 5.148 | 0.135 |
| clk_sdram, PLL c2 | 100 | 128.98 | 137.72 | 1.721 | 0.187 |
| SDRAM clock pin (PLL c3) | 100 | I/O timing | I/O timing | 1.065 | 2.701 |
| clk_eth_tx, PLL c0 | 25 | 126.45 | 135.50 | 32.092 | 0.178 |
| clk_pix (VGA), PLL c1 | 25 | 120.37 | 126.55 | 31.692 | 0.186 |
| clk_eth_rx (ETH_RX_CLK pin) | 25 | 78.91 (restricted) | 78.49 (restricted) | 13.689 | 0.187 |
| JTAG (USB-Blaster) | 30 | 89.52 | 94.69 | 11.081 | 0.186 |

In `sdram_test`, clk_sdram reaches 155.28 MHz at slow 85C and 165.84 MHz at slow 0C.

Fmax covers only paths inside the chip. The SDRAM pins also depend on board
trace delay, so the SDRAM clock phase (-3000 ps) still has to be checked with
`sdram_test` on the board.

The only unconstrained ports are the JTAG pins (tdi, tms and tdo).

## Resource use per block (logic elements)

The figures are from the fit report's "Resource Utilization by Entity" table.
Quartus counts some shared cells in more than one block, so the rows add up to
slightly more than 5,943.

| Block | LEs | M9K | 18x18 multipliers |
| --- | --- | --- | --- |
| hmi_status (PC dashboard counters) | 1,203 | 1 | |
| audio_rx (rx_playback 441, packet sink 160, jitter buffer 140) | 721 | 4 | 1 |
| perf_monitor | 543 | | 6 |
| udp_ip_rx | 467 | 1 | |
| udp_ip_tx | 451 | | |
| frame_buffer_sdram (frame store 267) | 380 | 3 | |
| stats_display (bin2bcd16 67) | 299 | | |
| audio_tx | 241 | 2 | |
| mac_rx | 218 | | |
| mac_tx (crc32 109) | 199 | | |
| board_io | 174 | | |
| preview | 158 | | |
| mii_tx (tx_dcfifo 111) | 153 | 1 | |
| sdram_ctrl | 139 | | |
| mii_rx | 135 | 1 | |
| JTAG hub (added by Quartus) | 131 | | |
| video_source | 129 | | |
| seg7_mux | 125 | | |
| hmi_jtag | 90 | | |
| Others (7 small blocks and 43 synchronizers) | 246 | | |

`hmi_status` holds eleven 32-bit event counters in logic, and 17 M9K blocks are
unused. Moving the counters into an M9K block is the clearest way to free logic
later.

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
