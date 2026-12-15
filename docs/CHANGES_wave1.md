# Wave 1, row 8 (Omar): what is in this package

> **Board change (December 2026):** the design now targets the RZ-EasyFPGA A2.2 (Cyclone IV E EP4CE6E22C8). This file records a DE10-Lite-era hand-over. Current state: [STATUS.md](STATUS.md), pins and wiring: [CYCLONE_IV_PORT.md](CYCLONE_IV_PORT.md), figures: [PERFORMANCE.md](PERFORMANCE.md).

All four testbenches print PASS (Icarus Verilog 12; same commands as docs/integration.md, Part B).

## Changed: files that were already done

| File | Change | Why |
|---|---|---|
| `tb/tb_async_fifo.v` | Writer decides "accepted" **before** the clock edge; Test 1 checks `overflow` before the edge; test name 24 characters wide | The old version reported 2,419 false errors (FAIL) on a correct FIFO, and cut the test names short |
| `rtl/sync_2ff.v`, `rtl/reset_sync.v`, `rtl/async_fifo.v` | Attribute value written `FORCED_IF_ASYNCHRONOUS` | Same spelling as Intel's own `altera_std_synchronizer`, so it is matched for certain |
| `rtl/project_params.vh` | New sections at the end: wire framing, byte offsets, IPv4/UDP field values, CRC-32 constants, `LINE_PERIOD_CLKS`, `NUM_FRAME_BUFS`, `SDRAM_CLK_HZ` | Teammates needed these and would otherwise type numbers into their code |
| `tb/tb_sync_2ff.v` | Unchanged | Already correct |

## New

| File | What it is |
|---|---|
| `rtl/mii_rx.v` | Cable nibbles -> bytes in `clk_sys`, through `async_fifo`; `link_clk_ok`, `fifo_overflow` |
| `rtl/mac_rx.v` | Preamble/SFD, address, size and CRC-32 checks; offsets 0..289 to Eyad; `frame_good` with `out_eop`; event pulses named as in handbook 8.6 |
| `rtl/test/frame_blaster.v` | Test transmitter (sends `test_frame.hex` forever; `corrupt` input) |
| `rtl/test/rx_test_top.v` | Hardware test top: blaster -> 6 jumpers -> receive path -> LEDs/HEX |
| `constraints/rx_test_top.sdc` | Timing constraints for that test |
| `tb/tb_rx_path.v` | 10 cases from the module card + `link_up` timeout; error cases are each followed by a good frame |
| `tb/tb_rx_test_top.v` | Simulates the hardware test with the jumpers modelled |
| `scripts/make_test_frame.py` | A real section 8.2 frame: IPv4 checksum, UDP, video header, packed pixels, FCS |
| `docs/cdc_and_fifo_usage.md` | Rules and copy-paste templates for every clock crossing, by member |
| `docs/integration.md` | Simulate, build, wire, program, check; troubleshooting; the 11 Dec loopback |
