# Design review, 9 Dec 2026

> **Board change (December 2026):** the design now targets the RZ-EasyFPGA A2.2 (Cyclone IV E EP4CE6E22C8). This review (9 Dec) was of the DE10-Lite build. Current state: [STATUS.md](STATUS.md), pins and wiring: [CYCLONE_IV_PORT.md](CYCLONE_IV_PORT.md), figures: [PERFORMANCE.md](PERFORMANCE.md).

Scope: every file in `rtl/` (both `SDRAM_MODE` builds and the two test tops), checked by simulation, two lint tools and reading the code.

## 1. What was run

| Check | Tool | Result |
|---|---|---|
| All testbenches | `bash scripts/run_all_tests.sh` (Icarus Verilog 12.0) | 23 passed, 0 failed (before and after the changes below) |
| Lint, `top` with `SDRAM_MODE` = 0 and 1, `rx_test_top`, `sdram_test_top` | Verilator 5.020 `--lint-only -Wall` | No width mismatches, no multiple drivers, no latches, no undriven signals. Only style warnings (unused parameters from `project_params.vh`, blocking temporaries inside clocked blocks, unused bits), all intentional. One false "circular logic" warning in `stats_display` (removed, see 3). |
| Latches and combinational loops, module by module | Yosys 0.33 `proc; check -assert` | None in any module |

## 2. Logic review: no functional bug found

Each path was traced by hand against the handbook (v2.2):

- **CDC.** Every crossing uses `async_fifo`, `sync_2ff`, the toggle pattern or hold-and-toggle with data held for microseconds, which is much longer than the 2 to 3 clocks of synchroniser delay. Gray-code pointers and full/empty flags in `async_fifo` are the standard design. `SW7` reaches the frame buffers raw but is synchronised inside them.
- **TX chain.** `udp_ip_tx` builds the checksum before sending and the identification counter starts at 1. The 6-pixel queue never underflows (`can_issue` counts reads in flight). `mac_tx` pads to 60 bytes and sends the FCS LSB first. The error injector only touches byte 100 after sop. `mii_tx` started a frame only once its eop was in the FIFO (until 17 Dec 2026; it now starts on sop, cut-through, `DESIGN_RATIONALE.md` ADR 6), and one 302-byte frame always fits in the 512-word FIFO, so it cannot deadlock.
- **RX chain.** `mii_rx` holds back one byte so that "last" travels with it. `mac_rx` checks the CRC on the byte leaving its 4-byte delay line and compares the 4 bytes in the line with the FCS. `udp_ip_rx` checks the header checksum at offset 34, after the last word was added at offset 33.
- **Frame buffers.** The FILL/READY/SHOW exchange happens during vertical blanking, so no visible buffer is ever written. The SDRAM line fetches finish in about 6 to 24 us, against the 96 to 128 us they have.
- **SDRAM controller.** Waits match the IS42S16320D values in its header. A refresh waits at most one access (14 clocks).

Two conditions in `udp_ip_rx` could never be true. At `in_eop` the offset is 289 for every frame that passes the length check, so the extra tests for offset 34 and for the UDP field bytes could never fire. They were removed. Behaviour is unchanged.

## 3. Changes made (branch `claude/project-thread-ssquv3`)

1. **Diagnostic LEDs.** Five status signals were computed and then thrown away (`link_clk_ok`, `fifo_overflow`, `line_missing`, `late`, `fb_overflow`), while `LEDR7-4` were tied to 0. The stats_display card only assigns LEDR0-3, so they now drive the free LEDs, held for 50 ms like LEDR1-3:

   | LED | Meaning | Normal state |
   |---|---|---|
   | LEDR4 | Link clock present on `GPIO[20]` | On |
   | LEDR5 | A received line was not the one after the previous line | Off (flickers with SW4 up) |
   | LEDR6 | The sender missed a line slot (`line_scheduler` late) | Off |
   | LEDR7 | A receive FIFO overflowed (`mii_rx`, or the SDRAM write FIFO) | Off |

   `tb_stats_display` now also checks these four LEDs.
2. `udp_ip_rx`: removed the two dead conditions (section 2).
3. `stats_display`: leading-zero blanking written as four separate wires, which removes Verilator's UNOPTFLAT warning. The logic is the same.
4. `sdram_mem_test` header: it drives `rtl/sdram_ctrl.v`, not the Platform Designer controller.

## 4. Performance headroom (numbers from the code)

- **Link.** One line on the cable is 302 bytes = 604 nibbles, plus 25 nibbles of gap (24 in `S_GAP` and 1 in `S_IDLE`). That is 629 × 40 ns = 25.2 us. The scheduler sends a line every 13,889 clocks = 277.8 us, so the link is busy **9.1 %** of the time. The cable could carry about 39,700 lines/s, which is about 330 frames/s of 120 lines.
- **SDRAM (SDRAM mode).** A close-page access takes 14 clocks at 100 MHz (accept, ACTIVATE, 3 for tRCD, READ/WRITE, 8 for recovery), so up to 7.1 M accesses/s. Demand is 576,000 writes/s (160 × 120 × 30) plus 1.14 M reads/s (19,200 × 59.52 Hz), together **24 %** of capacity.
- **Clocks.** Quartus already reports positive slack in both builds (see `STATUS.md`).

## 5. Suggestions not made (they change the spec or need Quartus or the board)

1. **Done 17 Dec 2026: 59.52 frames/s (`LINE_PERIOD_CLKS` = 7,000), Eyad's decision.** VGA refreshes at 59.52 Hz, so at 30 frames/s every picture is shown twice. Setting `LINE_PERIOD_CLKS` = 7,000 (59.5 frames/s) would use about 18 % of the link. The handbook fixes 30 frames/s (line_scheduler card, 277.8 us), so this is a team decision.
2. **Resolved by the 59.52 frames/s change (17 Dec 2026): the sender now steps once per VGA frame too.** The preview runs twice as fast as the video it previews. `preview` steps its `video_source` (moving square, gradient blue) on every VGA frame (59.52 Hz), while the sender steps on every sent frame (30 Hz). Pulsing `new_frame` on every second VGA frame would make the two match.
3. **The stored image in the preview.** `preview` uses `HAS_IMAGE = 0`, so SW1-0 = 11 shows grey on Board A's monitor. A second read port on `image_rom` (a 2-port ROM in M9K) would show the real image without extra M9K blocks. This needs a Quartus compile to confirm.
4. **One BCD converter instead of four.** `bin2bcd16` is about 127 four-input LUTs (Yosys estimate, not Quartus). The design has four of them (good, errors, throughput, latency), but only one is on the display at a time. Muxing the binary values first and converting once would save about 380 LUTs, which is under 1 % of the 10M50. The perf_monitor card asks it to output digits, so this was left as it is. *Done for the EP4CE6 port (2026-12-15), where the design did not fit: one sequential converter in `stats_display`.*
5. **SDRAM read hold margin.** The last Quartus run showed +0.124 ns hold slack on the SDRAM build. That is positive but thin. If the board's memory test fails, move `DRAM_CLK_PHASE_PS` in small steps before changing anything else.
