# FPGA-AV-System-
Verilog design that streams video and audio together between two RZ-EasyFPGA A2.2 boards (Intel Cyclone IV E EP4CE6E22C8) over 100 Mbps Ethernet, using UDP/IPv4 packets, with VGA video output and synchronized audio playback.

There is no soft processor, no PHY chip and no PC in the data path. Every protocol layer is implemented as hardware logic on the FPGA. The video part comes from [Video-Stream-Transmission-Between-FPGAs-](https://github.com/eoD-141/Video-Stream-Transmission-Between-FPGAs-) and the audio part from [FPGA-Real-Time-Audio-Video-Setup](https://github.com/YusufAlghoneimy/FPGA-Real-Time-Audio-Video-Setup). Both were built and tested separately and are now in this repository side by side.

## Status (17 Dec 2026)

| Part | State |
|---|---|
| Video, Ethernet/UDP link, audio, PC dashboard | written and tested in simulation: 35 of 35 video and link checks pass (`bash scripts/run_all_tests.sh`), and so do all 14 audio checks (`bash scripts/run_audio_tests.sh`) |
| Quartus build for the EP4CE6 | compiles with 0 errors, 0 critical warnings and timing met at every corner; 4,975 of 6,272 logic elements (79%); the core-only build (no monitoring, dashboard, error injector or preview) uses 3,203 (51%) |
| Boards | not tested yet: run the `sdram_test` revision first, then `av_system` ([docs/CYCLONE_IV_PORT.md](docs/CYCLONE_IV_PORT.md), section 4) |

Resource use, Fmax per clock, link bandwidth and latency are in [docs/PERFORMANCE.md](docs/PERFORMANCE.md); the core-only build's figures are in [docs/CORE_BUILD.md](docs/CORE_BUILD.md). Per-module test results are in [docs/STATUS.md](docs/STATUS.md). Why the design is built the way it is (playback drift control, word lengths, trims, clocking) is in [docs/DESIGN_RATIONALE.md](docs/DESIGN_RATIONALE.md).

Audio and video share one link: the same MAC and IP addresses, UDP port 5000 for video and 5001 for audio. Video lines go first, and audio packets fill the gaps between them. An audio packet holds 80 samples of 24 bits, which is the same 240 bytes as a video line.


## Features

- Ethernet MAC written from scratch: preamble/SFD, address filtering, CRC-32 FCS, minimum frame size handling, inter-frame gap
- Hardware IPv4 and UDP transmit and receive, including the IP header checksum
- MAC-to-MAC MII link with clock forwarding and safe clock-domain crossings
- Store-and-forward receiver: a damaged line never reaches the screen
- Triple-buffered frame store in SDRAM for tear-free display
- On-chip video sources: colour bars, gradient, bouncing square and flat grey
- Live audio: I2S microphone to I2S DAC over the same link, with a jitter buffer, clock-drift tracking and lost-packet concealment
- Built-in error injection and on-board throughput, latency and error counters
- PC dashboard over the USB-Blaster cable (no extra wiring)

## Specifications

| Parameter | Value |
|---|---|
| Video | 160×120, 12-bit RGB, 59.52 fps (one new picture on every VGA refresh) |
| Audio | 24-bit mono, 48.8 kHz (INMP441 mic in, PCM5102A DAC out), about 8 ms mic to speaker (calculated) |
| Display | 640×480 VGA @ ~60 Hz (4× upscaled), 1 bit per colour with ordered dithering |
| Link | 4-bit MII @ 25 MHz (100 Mbps), forwarded clock |
| Frame | 294 bytes: Ethernet + IPv4 + UDP + 8-byte header + 240 bytes of pixels or audio + FCS |
| Bandwidth | 19.5 Mbps on the wire (19.5% of the link): video 17.9 Mbps, audio 1.5 Mbps; the link tops out at 96 Mbps |
| Latency | about 25 µs per video line, sender to receiver buffer (loopback simulation); the sender starts a frame on the cable before it is fully buffered (cut-through) |
| Resources | 4,975 of 6,272 logic elements (79%), 14 of 30 M9K blocks, 6 of 30 9-bit multipliers; core-only build 3,203 (51%), 12 M9K, 2 multipliers |
| Power | about 170 mW for the FPGA (Quartus estimate, low confidence, not measured) |
| Clocks | 50 MHz system, 100 MHz SDRAM, 25 MHz link and VGA; every clock meets timing ([docs/PERFORMANCE.md](docs/PERFORMANCE.md)) |
| Target | Intel Cyclone IV E `EP4CE6E22C8` (RZ-EasyFPGA A2.2); ported from the DE10-Lite, see [docs/CYCLONE_IV_PORT.md](docs/CYCLONE_IV_PORT.md) |

## Architecture

```mermaid
flowchart LR
    subgraph TX["Sender"]
        A[Video source] --> K[Link arbiter<br/>video first]
        M[Mic, I2S] --> N[Audio packets] --> K
        K --> B[UDP/IP TX] --> C[MAC TX<br/>CRC-32] --> D[Error injector] --> E[MII TX]
    end
    subgraph RX["Receiver"]
        F[MII RX] --> G[MAC RX<br/>FCS check] --> H[UDP/IP RX<br/>header checks]
        H -- port 5000 --> I[Triple frame buffer<br/>in SDRAM] --> J[VGA]
        H -- port 5001 --> P[Jitter buffer] --> Q[DAC, I2S]
    end
    E -- "P1 header · 4 data + enable + clock" --> F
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
rtl/audio/          Audio blocks (imported from the audio repository; changes since then are listed in docs/AUDIO_MERGE.md)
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

- Intel Quartus Prime Lite Edition 25.1 with Cyclone IV device support (`cyclone-25.1std.0.1129.qdz`)
- Icarus Verilog 12 or newer and Python 3 with Pillow (simulation); Questa–Intel FPGA Starter Edition also works
- An INMP441 microphone (board A) and a PCM5102A DAC (board B) for audio
- Two RZ-EasyFPGA A2.2 boards and two VGA monitors (one board is enough for loopback)

### Build and program

1. Open `quartus/av_system.qpf`. Compile the revision `sdram_test` first: it checks the SDRAM on its own (LED0 on, LED1 off means it passed).
2. Compile the revision `av_system` (the full design), and confirm that the Timing Analyzer reports no negative slack. The revision `av_core` builds the core link only, without the 7-segment pages, PC dashboard, error injector and preview ([docs/CORE_BUILD.md](docs/CORE_BUILD.md)).
3. Program `output_files/*.sof` through the USB-Blaster. A .sof is lost at power-off; to keep the design in the board's flash, convert it to a .jic file (File > Convert Programming Files, EPCS16).

### Simulation

Each module has a self-checking testbench that reports `PASS` or `FAIL`. The video testbenches compare outputs against frames generated by the Python reference model (`scripts/ref_model.py`). With Icarus Verilog and Python 3 with Pillow installed:

```bash
bash scripts/run_all_tests.sh      # video and link tests, then the audio tests
bash scripts/run_audio_tests.sh    # audio tests, including tb_audio_link (audio over the real link)
```

## Hardware setup

The link and audio pins, the wiring for two boards and for loopback, the controls and the LEDs are in [docs/CYCLONE_IV_PORT.md](docs/CYCLONE_IV_PORT.md). In short: the link uses six wires each way on the P1 header, the INMP441 mic (board A) or the PCM5102A DAC (board B) uses three more P1 pins, DIP1 selects board B, DIP2 selects loopback, KEY3 changes the video source and KEY4 changes the display page (hold 1 s to clear the counters).

> ⚠️ All link signals are 3.3 V. Never connect the power pins between boards.

### PC dashboard (HMI)

Every switch and key above can also be set from a PC, and every counter read live, through the USB-Blaster cable: run `python hmi/hmi_app.py` (or `hmi/start_hmi.bat`) on the PC with Quartus. `--demo` runs it without boards. See [hmi/README.md](hmi/README.md).

## More documents

- [docs/PERFORMANCE.md](docs/PERFORMANCE.md): resources, Fmax, bandwidth, latency
- [docs/CORE_BUILD.md](docs/CORE_BUILD.md): resources, timing and power of the core-only build (`av_core`)
- [docs/DESIGN_RATIONALE.md](docs/DESIGN_RATIONALE.md): why the design is built the way it is: playback drift control, word lengths, trims, frame rate, cut-through, debounce and clocking (decision records ADR 1-8)
- [docs/CYCLONE_IV_PORT.md](docs/CYCLONE_IV_PORT.md): board pins, wiring, controls, LEDs, what changed from the DE10-Lite
- [docs/STATUS.md](docs/STATUS.md): every module, its testbench and PASS line
- [docs/AUDIO_MERGE.md](docs/AUDIO_MERGE.md): how audio was merged into the link
- [docs/STRESS_TESTS.md](docs/STRESS_TESTS.md), [docs/REVIEW.md](docs/REVIEW.md): error and stress tests, design review
- [docs/WAVE1_REVIEW.md](docs/WAVE1_REVIEW.md), [docs/CHANGES_wave1.md](docs/CHANGES_wave1.md): review of the wave 1 receive-side files and their hand-over note (DE10-Lite era)
- [docs/cdc_and_fifo_usage.md](docs/cdc_and_fifo_usage.md), [docs/integration.md](docs/integration.md): clock crossings and the original integration guide
- [hmi/README.md](hmi/README.md): PC dashboard
