# Port to the RZ-EasyFPGA A2.2 (Cyclone IV E EP4CE6E22C8)

Both boards are now RZ-EasyFPGA A2.2 boards with an Intel Cyclone IV E
EP4CE6E22C8N (Quartus device `EP4CE6E22C8`). This page lists what changed from
the DE10-Lite (MAX 10 `10M50DAF484C7G`) build, how to wire the boards, and what
is still unconfirmed.

Sources for the board facts below:
- Community board specification and pin list:
  <https://github.com/KILLER3UG/CycloneIVSimulations> (`board/board_spec.md`).
- SDRAM: Hynix HY57V641620 datasheet (4 banks x 1M x 16, 4096 refreshes / 64 ms).
- Device: Intel Cyclone IV device handbook (EP4CE6: 6,272 LEs, 30 M9K blocks,
  15 18x18 multipliers, 2 PLLs, 144-pin EQFP).
- Quartus Prime Lite 25.1 supports Cyclone IV only with the separate device
  file `cyclone-25.1std.0.1129.qdz` (Intel/Altera download page).

## 1. What changed

| Area | DE10-Lite build | Cyclone IV build |
|---|---|---|
| Device | 10M50, 49,760 LEs, 182 M9K | EP4CE6, 6,272 LEs, 30 M9K |
| Quartus project | `quartus/video_stream.qpf` (+ `video_stream_sdram.qsf`, `rx_test.qsf`) | `quartus/av_system.qpf`, revisions `av_system` (the design) and `sdram_test` |
| Frame buffer | M9K (default) or SDRAM | SDRAM only (`SDRAM_MODE = 1`). Three frames need 691 Kbit; the EP4CE6 has 270 Kbit of M9K. The M9K mode is kept for simulation. |
| SDRAM | IS42S16320 (13 row, 10 column bits) | HY57V641620 (12 row, 8 column bits): `sdram_ctrl` has `ROW_BITS`/`COL_BITS` parameters |
| Stored image (source 3) | 160x120 ROM in M9K | dropped (`HAS_IMAGE = 0`); source 3 is a flat grey |
| VGA | 4 bits per colour | 1 bit per colour, 4x4 ordered dither (`rtl/vga_dither.v`) |
| 7-segment | six digits HEX5..HEX0 | four digits, multiplexed (`rtl/seg7_mux.v`); the page letter shows on the left digit for 1.5 s after reset or a page change |
| Switches / keys | SW9..SW0, KEY1..KEY0 | 4 keys sharing nets with a 4-position DIP switch (`rtl/board_io.v`) |
| LEDs | 10 | 4 (see section 3) |
| PC dashboard probe | 480-bit probe | 36-bit paged probe (15 pages of 32 bits); `hmi/hmi_bridge.tcl` reassembles the same 480-bit value, so `hmi_app.py` is unchanged. `HMI_VERSION = 2`. |
| Link and audio pins | GPIO header | P1 header (section 2) |

Removed files: `quartus/video_stream.qpf`, `video_stream.qsf`,
`video_stream_sdram.qsf`, `rx_test.qsf`, `image_rom.mif`,
`constraints/rx_test_top.sdc`. The receive-only test top
(`rtl/test/rx_test_top.v`) is still simulated but has no Cyclone IV project.

## 2. Wiring

The board has no free I/O header: P1, P2 and P3 only break out pins that
already go to on-board parts. P2 carries the SDRAM lines and P3 the LEDs,
keys, I2C, IR and VGA, so neither can be used. The link and the audio use P1:
the pins of the (empty) LCD socket, the two spare pins 111 and 24, and two
pins whose on-board parts are harmless when driven (see notes).

| Signal | FPGA pin | P1 pin | Direction |
|---|---|---|---|
| ETH_TX_CLK | 111 | 4 | out |
| ETH_TX_EN | 138 | 23 | out |
| ETH_TXD[0] | 141 | 24 | out |
| ETH_TXD[1] | 142 | 25 | out |
| ETH_TXD[2] | 143 | 26 | out |
| ETH_TXD[3] | 144 | 27 | out |
| ETH_RX_CLK | 24 (CLK2, clock input) | 34 | in |
| ETH_RX_DV | 1 | 28 | in |
| ETH_RXD[0] | 3 | 29 | in |
| ETH_RXD[1] | 2 | 30 | in |
| ETH_RXD[2] | 7 | 31 | in |
| ETH_RXD[3] | 10 | 32 | in |
| AUD_DATA | 11 | 33 | Board A: mic SD (in); Board B: DAC DIN (out) |
| AUD_BCK | 114 | 7 | mic SCK / DAC BCK (out) |
| AUD_WS | 112 | 5 | mic WS / DAC LCK (out) |

- **Two boards:** board A P1 pins 4, 23, 24, 25, 26, 27 go to board B P1
  pins 34, 28, 29, 30, 31, 32 (same order), and the same from board B to
  board A. Add at least two ground wires between the boards. Never connect
  the power pins of the two boards.
- **Loopback (one board):** jumper P1 4 -> 34, 23 -> 28, 24 -> 29, 25 -> 30,
  26 -> 31, 27 -> 32, and set DIP2 ON.
- **Audio:** the INMP441 mic goes on board A and the PCM5102A DAC on board B,
  both on the three AUD pins, powered from 3.3 V.
- Pin 114 also drives the MAX3232 transmitter input, so the board's serial
  port will toggle while audio runs. Pin 112 is also the LM75 SCL line; the
  design leaves SDA (pin 113) as a pulled-up input, so the LM75 never sees an
  I2C START. Keep the LCD socket empty.

> I cannot confirm the P1 ground pin numbers from the sources above; use the
> GND marking on the board's silkscreen.

## 3. Controls and indicators

| Control | Function |
|---|---|
| RESET key | reset |
| DIP1 ON | Board B (OFF = Board A) |
| DIP2 ON | loopback (send to my own MAC/IP) |
| KEY3 | next video source: bars, gradient, square, grey |
| KEY4 short press | next display page: G good frames, E errors, t Mbps, L latency (us) |
| KEY4 held 1 s | clear the counters |
| PC dashboard | every setting above, plus error injection and the VGA test pattern |

The keys and the DIP switch share the same four nets, so a DIP switch left ON
holds that key "pressed". `board_io` only reacts to the edges of KEY3 and KEY4,
so use DIP1 and DIP2 for the settings and leave DIP3 and DIP4 OFF.

| LED | Meaning |
|---|---|
| LED0 | link up |
| LED1 | sending or receiving |
| LED2 | any error (video link, audio lost/dry/overflow, mic samples lost) |
| LED3 | audio playing |

## 4. Still to confirm on hardware

- The SDRAM clock phase (`rtl/ip/pll.v`, -3000 ps) was chosen for the
  DE10-Lite. DRAM_CLK is on pin 43, which is not a dedicated PLL clock-out
  pin on this board, so the delay differs. Run the `sdram_test` revision first;
  if it fails, sweep the phase.
- Resource use and timing: **done** (Quartus Prime Lite 25.1std, 15 Dec 2026).
  The first EP4CE6 compile did not fit: it had 6,353 combinational nodes for
  6,272 (Error 170011). PR 6 trimmed the design without changing what the
  board does. The four combinational BCD converters became one sequential
  converter in `stats_display`, and the six 22-bit LED hold counters became
  6-bit counts of one shared 1.31 ms tick.
  Result: `av_system` uses 5,943 of 6,272 LEs (95%), 13 of 30 M9K blocks and
  14 of 30 9-bit multipliers. Every clock has positive setup and hold slack at
  every corner (worst setup +1.065 ns on the SDRAM clock pin, worst hold
  +0.135 ns on clk_sys). There were 0 errors and 0 critical warnings.
  `sdram_test` uses 397 LEs and also meets timing.
  The `OPTIMIZATION_MODE "AGGRESSIVE AREA"` setting was tried and made the
  design slightly larger (5,970 LEs), so it is not used.
  Second trim (16 Dec 2026): the dashboard counters moved into an M9K block
  and `perf_monitor` keeps latencies in 22 bits. The design now uses 5,460
  LEs (87%) and 14 M9K blocks, and timing is still met at every corner.
  Third trim (16 Dec 2026): the audio playback rate control (`rx_playback`)
  uses 15-bit math and a 23-bit clock accumulator. The design now uses 5,294
  LEs (84%), and timing is still met at every corner.
  Fourth trim (17 Dec 2026): `hmi_status` drops its own switch
  synchronizers and snapshot freeze registers, `udp_ip_rx` commits lines
  from its header registers, and `perf_monitor` shares one multiplier. The
  design now uses 5,065 LEs (81%) and 6 multiplier elements, and timing is
  still met at every corner. The core-only revision uses 3,241 LEs (52%).
  Performance round (17 Dec 2026): 59.52 fps instead of 30 and a
  cut-through start in `mii_tx` (line latency 31 to about 25 us), plus a
  key debounce on a shared 1 ms tick: 4,975 LEs (79%) in the full design,
  3,203 (51%) in the core-only revision, same M9K, multipliers and pins.
  All figures, including the per-block table, are in [PERFORMANCE.md](PERFORMANCE.md).
- The audio board tests (`quartus/audio_tests/`) are retargeted with wrapper
  tops in `rtl/test/rz_audio_tests.v`.
