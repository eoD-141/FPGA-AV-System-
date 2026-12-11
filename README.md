# FPGA-AV-System-
Verilog design that streams video and audio together between two DE10-Lite (MAX 10) FPGAs over 100 Mbps Ethernet, using UDP/IPv4 packets, with VGA video output and synchronized audio playback.

## Status

| Part | Where | State |
|---|---|---|
| Audio: mic, packets, loss concealment, jitter buffer, DAC | `rtl/audio/`, `tb/audio/`, `quartus/audio_tests/` | done and tested in simulation (`bash scripts/run_audio_tests.sh`) |
| Video and the Ethernet/UDP link | to be copied in from https://github.com/eoD-141/Video-Stream-Transmission-Between-FPGAs- | done and tested there (30 checks) |
| Merge: UDP port 5001 for audio, arbiter, `udp_ip_rx` audio outputs, `top.v` | video side | to do, see [docs/AUDIO_MERGE.md](docs/AUDIO_MERGE.md) |

Audio and video share one link of six jumper wires: the same MAC and IP
addresses, UDP port 5000 for video and 5001 for audio.

![Wiring](docs/images/wiring_av.png)
