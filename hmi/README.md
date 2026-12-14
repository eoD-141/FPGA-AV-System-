# PC dashboard (HMI)

A browser dashboard that shows each board's link status, throughput,
latency, frame rate and every error counter live, and lets you set the
board switches, clear the counters and reset the design from the PC.

It talks to the boards through the **USB-Blaster cable you already program
them with** (Quartus In-System Sources and Probes). No extra hardware.

```
 Browser  <--HTTP-->  hmi_app.py  <--TCP 127.0.0.1-->  quartus_stp -t hmi_bridge.tcl  <--JTAG-->  board
 (web/index.html)     (Python 3)                       (one per USB-Blaster)                       hmi_jtag + hmi_status
```

## Run it

1. Compile `quartus/av_system.qpf` (revision `av_system`)
   and program the board(s). The HMI block is part of the normal build.
2. On the PC with Quartus: double-click `hmi/start_hmi.bat`, or run
   `python hmi/hmi_app.py`.
   It finds `quartus_stp` (PATH, `QUARTUS_ROOTDIR`, or the usual
   `C:\intelFPGA_lite\...` / `C:\altera_lite\...` folders; else pass
   `--quartus <...\quartus\bin64>`), starts one bridge per USB-Blaster and
   opens `http://127.0.0.1:8080/` (or the next free port if another program has 8080; the console prints the address).
3. Two boards on one PC: plug in both cables; you get one panel per board,
   named Board A / Board B from SW9 (or the PC's override of it).

No boards at hand: open `hmi/web/index.html` directly in a browser (double-click
it; no Python needed). Without `hmi_app.py` behind it, the page runs its own
simulation of two boards. Under the wheel it shows both boards on a bench:
each one's VGA monitor, HEX displays, LEDs, clickable switches and keys, and
the cable between them with the packets flowing (wiring: both ways, A → B,
loopback jumpers, nothing). The wheel drives the simulated boards through the
same snapshot/override/clear/reset path as on the board. It is a JavaScript
model of the design's behaviour, not the Verilog. `?sim` in the address forces it.

## The wheel

The page looks like a racing-wheel dashboard: carbon plate, shift lights,
a screen in the middle, data pods on the sides, round buttons and numbered
dials. One board is shown at a time; NEXT BOARD steps to the other one.
HELP explains every control and lists every counter.

| Part | What it is |
|---|---|
| Shift lights (15) | Link load: received Mbps on the 100 Mbps link, about 6.7 % per light |
| Screen | Simulation: the board's modelled VGA output. With boards: redrawn by the PC with the board's VGA rules (preview, SW7 test pattern, no link, or the other board's video) from the switches and frame numbers it reads; the video itself does not come over the USB cable |
| VIDEO / AUDIO lights | LEDR0-2 (link up, sending, receiving) / LEDR8-9 (audio playing, audio error) |
| Buttons | TEST BARS SW7, LOOPBACK SW8, INJECT ERR SW4, BOARD ROLE SW9, CLEAR KEY1, RESET KEY0 (press twice), PC CONTROL (hand every switch back), FULL SCREEN, HELP, NEXT BOARD |
| Dials | BOARD DISPLAY SW3-2, ERROR RATE SW6-5, SCENE (8 preset switch combinations, SC- / SC+ step through them) |
| SWITCHES | SW9-0 as the design uses them; blue = set by the PC; click to flip |

Colour code of the buttons: green = link mode, yellow = view, blue = clear,
red = reset, purple = screen and scenes, orange = errors and help. Every
control is a real button or slider: Tab, Space/Enter and the arrow keys work.
Audio has no counters in the probe yet; the AUDIO pod shows LEDR8-9.

The images in `web/img` are three.js renders of the buttons, knobs and carbon
plate; `web/fonts/Michroma-Regular.ttf` is under the SIL Open Font License
(`web/fonts/OFL.txt`).
`python hmi/hmi_app.py --demo` still runs the Python demo boards.

Close the Signal Tap / In-System Sources and Probes Editor windows in Quartus
while the dashboard runs, so only one program uses the JTAG instance.

## What it shows and controls

| Panel | Source on the board |
|---|---|
| Link up, link clock, PLL locked, SDRAM/M9K, frame number | `hmi_status` w0 |
| Throughput, latency avg/min/max | `perf_monitor` (same as the HEX modes t / L) |
| Lines sent, good lines, FCS / MAC / size / MII / IP / UDP errors, missing, late, overflow | 32-bit counters in `hmi_status` (the HEX ones are 16-bit) |
| LEDR9–0, switches, keys | as on the board |
| Per-second rates, fps, charts | computed by `hmi_app.py` over the last second |

Controls: video source (SW1–0), error injection and rate (SW4, SW6–5),
loopback (SW8), board role (SW9), VGA test pattern (SW7), HEX readout
(SW3–2), clear counters (KEY1), reset (KEY0). A switch set from the PC
overrides the physical one until you press "back to SWx" or "Give all
switches back to the board"; the panel always says which one is in charge.

## Register map

Source (PC → board, 28 bits): `[9:0]` switch values, `[19:10]` override
mask (1 = PC), `[20]` clear, `[21]` reset, `[22]` snapshot toggle,
`[27:24]` probe page (0–14).

Probe (board → PC, 36 bits = `{page echo[3:0], word[31:0]}`): the board
keeps a frozen snapshot of 15 × 32-bit words (480 bits), and the probe shows
the word of the selected page. The PC toggles bit 22, then for each page
writes the page number and reads until the echo matches. `hmi_bridge.tcl`
puts the 15 words back together, so `hmi_app.py` still gets the 480-bit
value (the EP4CE6 has too few logic cells for a 480-bit probe). See the header of
`rtl/hmi_status.v` for every word. `HMI_VERSION` (w0 bits 11–8) must match
`hmi_app.py`.

## Files

| File | What |
|---|---|
| `rtl/ip/hmi_jtag.v` | The `altsource_probe` instance "HMI0" (simulation model under `SIMULATION`) |
| `rtl/hmi_status.v` | Counters, snapshot register, register map |
| `hmi/hmi_bridge.tcl` | Runs in `quartus_stp`, serves one board on a local TCP port |
| `hmi/hmi_app.py` | Web server, polling, rates, demo boards (standard library only) |
| `hmi/web/index.html` | The dashboard page |
| `hmi/web/img`, `hmi/web/fonts` | Rendered button, knob and plate images; the Michroma font |
| `hmi/test/mock_quartus.tcl` | Fake Quartus commands to test the bridge with plain `tclsh` |
| `tb/tb_hmi_status.v` | Unit test; `tb/tb_top_loopback.v` part 3 tests the whole path |
