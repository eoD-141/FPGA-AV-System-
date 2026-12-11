# FPGA-AV-System-
Verilog design that streams video and audio together between two DE10-Lite (MAX 10) FPGAs over 100 Mbps Ethernet, using UDP/IPv4 packets, with VGA video output and synchronized audio playback.

There is no soft processor, no PHY chip and no PC in the data path. Every protocol layer is implemented as hardware logic on the FPGA. The video part comes from [Video-Stream-Transmission-Between-FPGAs-](https://github.com/eoD-141/Video-Stream-Transmission-Between-FPGAs-) and the audio part from [FPGA-Real-Time-Audio-Video-Setup](https://github.com/YusufAlghoneimy/FPGA-Real-Time-Audio-Video-Setup). Both were built and tested separately and are now in this repository side by side.

## Status

| Part | Where | State |
|---|---|---|
| Audio: mic, packets, loss concealment, jitter buffer, DAC | `rtl/audio/`, `tb/audio/`, `quartus/audio_tests/` | done and tested in simulation (`bash scripts/run_audio_tests.sh`) |
| Video and the Ethernet/UDP link | `rtl/`, `tb/`, `constraints/`, `quartus/`, `hmi/` | imported from the video repository (history kept); tested in simulation (`bash scripts/run_all_tests.sh`), see [docs/STATUS.md](docs/STATUS.md) |
| Merge: UDP port 5001 for audio, `link_arbiter`, `udp_ip_rx` audio outputs, `top.v` | `rtl/link_arbiter.v`, `rtl/udp_ip_tx.v`, `rtl/udp_ip_rx.v`, `rtl/top.v` | done, tested in simulation and compiled in Quartus 25.1 with timing met (tasks 1 to 7 and 9 of [docs/AUDIO_MERGE.md](docs/AUDIO_MERGE.md)); board test still to do |

Audio and video will share one link of six jumper wires: the same MAC and IP
addresses, UDP port 5000 for video and 5001 for audio. Video lines go first;
audio packets (80 samples of 24 bits, the same 240 bytes as a video line)
fill the gaps between them.

![Wiring](docs/images/wiring_av.png)

The sections below describe the video and link design as imported.

## Features

- Ethernet MAC written from scratch: preamble/SFD, address filtering, CRC-32 FCS, minimum frame size handling, inter-frame gap
- Hardware IPv4 and UDP transmit and receive, including the IP header checksum
- MAC-to-MAC MII link with clock forwarding and safe clock-domain crossings
- Store-and-forward receiver: a damaged line never reaches the screen
- Triple-buffered frame store for tear-free display, plus an optional SDRAM frame buffer
- On-chip video sources: colour bars, gradient, bouncing square and a stored image
- Built-in error injection and on-board throughput, latency and error counters

## Specifications

| Parameter | Value |
|---|---|
| Video | 160×120, 12-bit RGB, 30 fps |
| Display | 640×480 VGA @ ~60 Hz (4× upscaled) |
| Link | 4-bit MII @ 25 MHz (100 Mbps), forwarded clock |
| Frame | 294 bytes: Ethernet + IPv4 + UDP + 8-byte video header + 240 bytes of pixels + FCS |
| Bandwidth | ~9 Mbps on the wire (~9% utilisation) |
| Latency | ~30 µs per line, sender to receiver buffer |
| Target | Intel MAX 10 `10M50DAF484C7G` (DE10-Lite) |

## Architecture

```mermaid
flowchart LR
    subgraph TX["Sender"]
        A[Video source] --> B[UDP/IP TX] --> C[MAC TX<br/>CRC-32] --> D[Error injector] --> E[MII TX]
    end
    subgraph RX["Receiver"]
        F[MII RX] --> G[MAC RX<br/>FCS check] --> H[UDP/IP RX<br/>header checks] --> I[Triple frame buffer] --> J[VGA]
    end
    E -- "GPIO · 4 data + enable + clock" --> F
```

Both boards run the same bitstream. Board identity (A/B) and single-board loopback are selected with switches.

### Frame layout

```
| Preamble+SFD | Eth hdr 14B | IPv4 hdr 20B | UDP hdr 8B | Video hdr 8B | Pixels 240B | FCS 4B |
                                                          frame ID, line #, timestamp
```

## Repository structure

```
rtl/                Video and Ethernet/UDP link, one module per file (from the video repository)
rtl/audio/          Audio blocks (from the audio repository; do not edit here, see docs/AUDIO_MERGE.md)
rtl/audio/board_tests/  Audio-only board test tops
tb/                 Video and link self-checking testbenches (tb_<module>.v)
tb/audio/           Audio testbenches
constraints/        Timing constraints (.sdc) for the video projects
quartus/            Quartus projects for the video design
quartus/audio_tests/  Quartus projects for the three audio board tests
hmi/                PC dashboard: Quartus JTAG bridge, Python server, web page
scripts/            Test runners, Python reference model and image tools
docs/               Specifications, results, the audio merge guide and wiring
```

## Getting started

### Requirements

- Intel Quartus Prime Lite Edition with MAX 10 device support
- Questa–Intel FPGA Starter Edition (simulation)
- Python 3 with Pillow
- Two DE10-Lite boards and two VGA monitors (one board is enough for loopback)

### Build and program

1. Run `python3 scripts/png_to_mif.py --demo --mif quartus/image_rom.mif` (or give it your own PNG), then open `quartus/video_stream.qpf` and run **Compile**.
2. Confirm that the Timing Analyzer reports no negative slack.
3. Program `output_files/*.sof` through the USB-Blaster.

### Simulation

Each module has a self-checking testbench that reports `PASS` or `FAIL`. The video testbenches compare outputs against frames generated by the Python reference model (`scripts/ref_model.py`). With Icarus Verilog and Python 3 with Pillow installed:

```bash
bash scripts/run_all_tests.sh      # video and link tests
bash scripts/run_audio_tests.sh    # audio tests, including tb_audio_link (audio over the real link)
```

## Hardware setup

| Signal | TX pins | RX pins |
|---|---|---|
| Clock | GPIO[0] | GPIO[20] |
| Enable | GPIO[1] | GPIO[21] |
| Data[3:0] | GPIO[2–5] | GPIO[22–25] |

| Audio | Pins (header pin) |
|---|---|
| Mic (INMP441), board A | SCK GPIO[26] (31), WS GPIO[28] (33), SD GPIO[30] (35) |
| DAC (PCM5102A), board B | BCK GPIO[27] (32), LCK GPIO[29] (34), DIN GPIO[31] (36) |

Both boards run the same bitstream with both audio blocks; each board has the mic or the DAC plugged in. Power and ground wiring is in [docs/AUDIO_MERGE.md](docs/AUDIO_MERGE.md#6-wiring-with-audio).

- **Loopback:** jumper GPIO[0–5] to GPIO[20–25] on one board and set SW8 up.
- **Two boards:** connect board A GPIO[0–5] to board B GPIO[20–25], plus at least two ground wires.

> ⚠️ All link signals are 3.3 V. Never connect the header power pins between boards.

| Control | Function |
|---|---|
| SW1–SW0 | Video source |
| SW3–SW2 | 7-segment readout: frames / errors / throughput / latency |
| SW4, SW6–SW5 | Error injection on/off and rate |
| SW7 | Display test pattern |
| SW8 | Loopback mode |
| SW9 | Board A / B |
| KEY0 / KEY1 | Reset / clear counters |
| LEDR8 / LEDR9 | Audio playing / audio error (lost packet, buffer ran dry or overflowed, or mic samples lost) |

### PC dashboard (HMI)

Every switch and key above can also be set from a PC, and every counter read live, through the USB-Blaster cable: run `python hmi/hmi_app.py` (or `hmi/start_hmi.bat`) on the PC with Quartus. `--demo` runs it without boards. See [hmi/README.md](hmi/README.md).

## Status of the video part

All video modules are written and pass their self-checking testbenches in simulation, including a full-design loopback (`bash scripts/run_all_tests.sh`). See [docs/STATUS.md](docs/STATUS.md) for every PASS line and the items still to check on hardware. The audio wiring and the steps to merge audio into this link are in [docs/AUDIO_MERGE.md](docs/AUDIO_MERGE.md).
