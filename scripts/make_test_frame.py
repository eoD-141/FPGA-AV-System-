#!/usr/bin/env python3
# ============================================================================
# make_test_frame.py  --  Writes ONE valid Ethernet frame, exactly as it travels
#                         on the cable, as a hex file (one byte per line).
#
# PYTHON PRIMER FOR THIS FILE:
#   - `bytes([...])` : An immutable list of byte values 0..255.
#   - `struct.pack('>H', x)` : Packs x into 2 bytes, big-endian ('>' = most
#       significant byte first, which is network byte order). 'I' = 4 bytes.
#       '<I' = 4 bytes, little-endian (least significant byte first).
#   - `zlib.crc32(data)` : The standard Ethernet CRC-32 (same as Zeyad's crc32.v
#       and the check inside mac_rx.v). Result is already inverted.
#   - `argparse` : Reads command-line options such as `--dst bcast`.
#
# Why this file exists (Handbook Section 8.2):
#   Every receive test (tb_rx_path, frame_blaster on the board) needs one frame
#   that is known to be correct. This script builds it from scratch:
#     7 x 0x55 | 0xD5 | Dest MAC | Src MAC | 0x0800 | IPv4 (20) | UDP (8)
#     | video header (8) | 240 pixel bytes | FCS (4, least significant byte first)
#   = 302 bytes on the wire. Eyad's ref_model.py builds the same layout for
#   every line of every frame; this script is the small, fixed version of it.
#
# How to use it:
#   python3 make_test_frame.py                    -> test_frame.hex (Board A -> Board B)
#   python3 make_test_frame.py --dst A --src B    -> frame for Board A
#   python3 make_test_frame.py --dst bcast        -> broadcast destination
#   python3 make_test_frame.py --out ../quartus/test_frame.hex
#
# Rule:
#   Constants here must match project_params.vh. If one changes, change both.
# ============================================================================
import argparse
import struct
import zlib

# ---- Same values as project_params.vh ----
MAC = {'A': bytes.fromhex('020000000001'),
       'B': bytes.fromhex('020000000002'),
       'bcast': bytes.fromhex('ffffffffffff')}
IP = {'A': bytes([10, 0, 0, 1]),
      'B': bytes([10, 0, 0, 2]),
      'bcast': bytes([10, 0, 0, 2])}   # broadcast test frames still carry Board B's IP
UDP_PORT = 5000
H_PIXELS = 160
PREAMBLE_LEN = 7
PREAMBLE_BYTE = 0x55
SFD_BYTE = 0xD5
DATA_BYTES = 290
WIRE_BYTES = 302


def ip_checksum(header: bytes) -> int:
    """Ones' complement sum of 16-bit words with end-around carry, inverted (Handbook 8.4)."""
    total = 0
    for i in range(0, len(header), 2):
        total += (header[i] << 8) | header[i + 1]
        total = (total & 0xFFFF) + (total >> 16)      # end-around carry
    return (~total) & 0xFFFF


def test_pixel(x: int, line: int) -> tuple:
    """A simple, recognizable pattern: red ramps across, green ramps down, blue checks."""
    r = (x * 16 // H_PIXELS) & 0xF
    g = (line * 16 // 120) & 0xF
    b = 0xF if ((x // 20) + (line // 15)) % 2 else 0x0
    return r, g, b


def pack_pixels(line: int) -> bytes:
    """Pixels a and b -> 3 bytes: {Ra,Ga}, {Ba,Rb}, {Gb,Bb} (Handbook 8.2)."""
    out = bytearray()
    for x in range(0, H_PIXELS, 2):
        ra, ga, ba = test_pixel(x, line)
        rb, gb, bb = test_pixel(x + 1, line)
        out += bytes([(ra << 4) | ga, (ba << 4) | rb, (gb << 4) | bb])
    return bytes(out)


def build_frame(dst: str, src: str, frame_id: int, line: int, timestamp: int, ip_id: int) -> tuple:
    pixels = pack_pixels(line)                                    # offsets 50..289
    video_hdr = struct.pack('>HHI', frame_id, line, timestamp)    # offsets 42..49
    udp_len = 8 + len(video_hdr) + len(pixels)                    # 256
    udp_hdr = struct.pack('>HHHH', UDP_PORT, UDP_PORT, udp_len, 0x0000)
    ip_total = 20 + udp_len                                       # 276
    ip_hdr = struct.pack('>BBHHHBBH4s4s', 0x45, 0x00, ip_total, ip_id, 0x4000,
                         64, 17, 0, IP[src], IP[dst])
    csum = ip_checksum(ip_hdr)
    ip_hdr = ip_hdr[:10] + struct.pack('>H', csum) + ip_hdr[12:]
    eth_hdr = MAC[dst] + MAC[src] + struct.pack('>H', 0x0800)
    data = eth_hdr + ip_hdr + udp_hdr + video_hdr + pixels        # offsets 0..289
    assert len(data) == DATA_BYTES, len(data)
    fcs = struct.pack('<I', zlib.crc32(data))                     # LSB first on the wire
    wire = bytes([PREAMBLE_BYTE] * PREAMBLE_LEN + [SFD_BYTE]) + data + fcs
    assert len(wire) == WIRE_BYTES, len(wire)
    return wire, csum, fcs


def main():
    p = argparse.ArgumentParser(description='Write one valid test frame as a hex file.')
    p.add_argument('--dst', choices=['A', 'B', 'bcast'], default='B', help='destination board (default B)')
    p.add_argument('--src', choices=['A', 'B'], default='A', help='source board (default A)')
    p.add_argument('--frame-id', type=int, default=7)
    p.add_argument('--line', type=int, default=25)
    p.add_argument('--timestamp', type=lambda s: int(s, 0), default=0x12345678)
    p.add_argument('--ip-id', type=int, default=1)
    p.add_argument('--out', default='test_frame.hex')
    a = p.parse_args()
    # The header fields are 16 or 32 bits wide: refuse values that do not fit
    # (struct.pack would stop with a traceback). Line numbers 120..65535 fit the
    # field but udp_ip_rx drops them, which is useful for receive tests.
    for name, value, bits in (('--frame-id', a.frame_id, 16), ('--line', a.line, 16),
                              ('--ip-id', a.ip_id, 16), ('--timestamp', a.timestamp, 32)):
        if not 0 <= value < (1 << bits):
            p.error(f'{name} must be 0..{(1 << bits) - 1}, got {value}')

    wire, csum, fcs = build_frame(a.dst, a.src, a.frame_id, a.line, a.timestamp, a.ip_id)
    with open(a.out, 'w') as f:
        for b in wire:
            f.write(f'{b:02x}\n')

    print(f'{a.out}: {len(wire)} bytes ({PREAMBLE_LEN} preamble + SFD + {DATA_BYTES} data + 4 FCS)')
    print(f'  dst={a.dst} src={a.src} frame_id={a.frame_id} line={a.line} timestamp=0x{a.timestamp:08X}')
    print(f'  IP checksum = 0x{csum:04X}, FCS on the wire = {fcs.hex(" ")}')
    print(f'  first data bytes: {wire[8:22].hex(" ")}')


if __name__ == '__main__':
    main()
