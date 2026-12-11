#!/usr/bin/env python3
# ============================================================================
# ref_model.py  --  Protocol reference model (Eyad, Wave 1 row 4).
#
# The model decides who is right when two hardware blocks disagree. Every
# testbench in tb/ compares the hardware against files written by this script.
#
# Frame layout (handbook Section 8.2, constants in rtl/project_params.vh):
#   offsets  0..5    destination MAC         6..11  source MAC
#           12..13   EtherType 0x0800       14..33  IPv4 header (20 bytes)
#           34..41   UDP header (8 bytes)   42..49  video header:
#                    frame_id (2), line_num (2), timestamp (4), big-endian
#           50..289  160 pixels, 12 bits each, packed two pixels per 3 bytes:
#                    {Ra,Ga} {Ba,Rb} {Gb,Bb}   (pixel word = {R[3:0],G[3:0],B[3:0]})
#   wire:   7 x 0x55, 0xD5, offsets 0..289, FCS (zlib.crc32, LSB first) = 302 bytes
#
# Sub-commands
#   frame    one line -> three hex files (offsets 0..289, wire frame, 160 pixels)
#   vectors  every test-vector file the testbenches read (run_all_tests.sh calls it)
#
# Examples
#   python3 ref_model.py frame --line 25 --frame-id 7 --timestamp 0x12345678 --out-dir ../sim
#   python3 ref_model.py vectors --out-dir ../sim
#
# Rule: constants here must match project_params.vh. If one changes, change both.
# ============================================================================
import argparse
import os
import random
import struct
import zlib

# ---- Same values as project_params.vh ----
MAC_A = 0x020000000001
MAC_B = 0x020000000002
IP_A = 0x0A000001
IP_B = 0x0A000002
UDP_PORT = 5000
UDP_PORT_AUDIO = 5001        # audio packets (docs/AUDIO_MERGE.md)
H_PIXELS = 160
V_LINES = 120
PREAMBLE_LEN = 7
PREAMBLE_BYTE = 0x55
SFD_BYTE = 0xD5
ETHERTYPE_IPV4 = 0x0800
IP_VER_IHL = 0x45
IP_TOS = 0x00
IP_FLAGS = 0x4000
IP_TTL = 64
IP_PROTO_UDP = 17
IP_TOTAL_LEN = 276
UDP_LEN = 256
DATA_BYTES = 290
WIRE_BYTES = 302
MIN_DATA = 60          # 64-byte minimum frame minus 4 FCS bytes


# ----------------------------------------------------------------------------
# Checksums
# ----------------------------------------------------------------------------
def ones_sum(words):
    """Ones' complement sum of 16-bit words with end-around carry (what ip_checksum.v computes)."""
    total = 0
    for w in words:
        total += w & 0xFFFF
        total = (total & 0xFFFF) + (total >> 16)
    return total & 0xFFFF


def header_words(hdr: bytes):
    return [(hdr[i] << 8) | hdr[i + 1] for i in range(0, len(hdr), 2)]


def ip_checksum(hdr: bytes) -> int:
    """Value for the checksum field: inverted ones' complement sum (handbook 8.4)."""
    return (~ones_sum(header_words(hdr))) & 0xFFFF


def fcs(data: bytes) -> bytes:
    """Ethernet FCS, least significant byte first on the wire."""
    return struct.pack('<I', zlib.crc32(data) & 0xFFFFFFFF)


# ----------------------------------------------------------------------------
# Frame builder
# ----------------------------------------------------------------------------
def pack_pixels(pixels):
    """160 x 12-bit pixel words -> 240 bytes: each pair a,b becomes the 24-bit word {a,b}."""
    assert len(pixels) == H_PIXELS
    out = bytearray()
    for i in range(0, H_PIXELS, 2):
        w = ((pixels[i] & 0xFFF) << 12) | (pixels[i + 1] & 0xFFF)
        out += bytes([(w >> 16) & 0xFF, (w >> 8) & 0xFF, w & 0xFF])
    return bytes(out)


def unpack_pixels(payload: bytes):
    px = []
    for i in range(0, len(payload), 3):
        w = (payload[i] << 16) | (payload[i + 1] << 8) | payload[i + 2]
        px += [(w >> 12) & 0xFFF, w & 0xFFF]
    return px


def build_ip_header(src_ip, dst_ip, ip_id):
    hdr = struct.pack('>BBHHHBBHII', IP_VER_IHL, IP_TOS, IP_TOTAL_LEN, ip_id & 0xFFFF, IP_FLAGS,
                      IP_TTL, IP_PROTO_UDP, 0, src_ip, dst_ip)
    return hdr[:10] + struct.pack('>H', ip_checksum(hdr)) + hdr[12:]


def build_data(pixels, frame_id, line, timestamp, ip_id,
               src_mac=MAC_A, dst_mac=MAC_B, src_ip=IP_A, dst_ip=IP_B, port=UDP_PORT):
    """Frame offsets 0..289 exactly as udp_ip_tx must send them.
    port = UDP_PORT_AUDIO for an audio packet (both UDP ports)."""
    eth = dst_mac.to_bytes(6, 'big') + src_mac.to_bytes(6, 'big') + struct.pack('>H', ETHERTYPE_IPV4)
    ip = build_ip_header(src_ip, dst_ip, ip_id)
    udp = struct.pack('>HHHH', port, port, UDP_LEN, 0)
    vid = struct.pack('>HHI', frame_id & 0xFFFF, line & 0xFFFF, timestamp & 0xFFFFFFFF)
    data = eth + ip + udp + vid + pack_pixels(pixels)
    assert len(data) == DATA_BYTES, len(data)
    return data


def wire_frame(data: bytes) -> bytes:
    """Preamble + SFD + data (padded to 60 bytes) + FCS: exactly what mac_tx sends."""
    if len(data) < MIN_DATA:
        data = data + bytes(MIN_DATA - len(data))
    return bytes([PREAMBLE_BYTE] * PREAMBLE_LEN + [SFD_BYTE]) + data + fcs(data)


# ----------------------------------------------------------------------------
# Video patterns (same maths as video_source.v), used by system tests
# ----------------------------------------------------------------------------
BAR_COLOURS = [0xFFF, 0xFF0, 0x0FF, 0x0F0, 0xF0F, 0xF00, 0x00F, 0x000, 0x888, 0xF80]


def colour_bars(x, y):
    return BAR_COLOURS[x >> 4]


# ----------------------------------------------------------------------------
# File helpers
# ----------------------------------------------------------------------------
def write_hex(path, values, width=2):
    with open(path, 'w') as f:
        for v in values:
            f.write(f'{v:0{width}x}\n')


def cmd_frame(a):
    rnd = random.Random(a.seed)
    if a.pattern == 'bars':
        pixels = [colour_bars(x, a.line) for x in range(H_PIXELS)]
    else:
        pixels = [rnd.randrange(4096) for _ in range(H_PIXELS)]
    data = build_data(pixels, a.frame_id, a.line, a.timestamp, a.ip_id,
                      a.src_mac, a.dst_mac, a.src_ip, a.dst_ip)
    wire = wire_frame(data)
    os.makedirs(a.out_dir, exist_ok=True)
    write_hex(os.path.join(a.out_dir, 'ref_data.hex'), data)
    write_hex(os.path.join(a.out_dir, 'ref_wire.hex'), wire)
    write_hex(os.path.join(a.out_dir, 'ref_pixels.hex'), pixels, 3)
    print(f'ref_data.hex ({len(data)} bytes), ref_wire.hex ({len(wire)} bytes), ref_pixels.hex (160 pixels)')
    print(f'  IP checksum = 0x{data[24] << 8 | data[25]:04X}, FCS on the wire = {wire[-4:].hex(" ")}')


# ----------------------------------------------------------------------------
# Test vectors for every testbench
# ----------------------------------------------------------------------------
def cmd_vectors(a):
    rnd = random.Random(a.seed)
    d = a.out_dir
    os.makedirs(d, exist_ok=True)

    # --- crc32: "123456789" plus 100 random frames (length byte list, then bytes) ---
    with open(os.path.join(d, 'crc_vectors.hex'), 'w') as f:
        frames = [b'123456789'] + [bytes(rnd.randrange(256) for _ in range(rnd.randrange(1, 300)))
                                   for _ in range(100)]
        f.write(f'{len(frames):04x}\n')
        for fr in frames:
            f.write(f'{len(fr):04x}\n')
            for b in fr:
                f.write(f'{b:04x}\n')
            c = zlib.crc32(fr) & 0xFFFFFFFF
            f.write(f'{c >> 16:04x}\n{c & 0xFFFF:04x}\n')

    # --- ip_checksum: 300 random IPv4 headers (10 words + expected sum + checksum field) ---
    with open(os.path.join(d, 'ipcsum_vectors.hex'), 'w') as f:
        for _ in range(300):
            hdr = struct.pack('>BBHHHBBHII', 0x45, rnd.randrange(256), rnd.randrange(65536),
                              rnd.randrange(65536), rnd.randrange(65536), rnd.randrange(256),
                              rnd.randrange(256), 0, rnd.randrange(1 << 32), rnd.randrange(1 << 32))
            words = header_words(hdr)
            for w in words:
                f.write(f'{w:04x}\n')
            f.write(f'{ones_sum(words):04x}\n{ip_checksum(hdr):04x}\n')

    # --- Pixel memory for udp_ip_tx: 19 200 random 12-bit pixels, addressed line*160+x ---
    pix = [rnd.randrange(4096) for _ in range(H_PIXELS * V_LINES)]
    write_hex(os.path.join(d, 'pix_mem.hex'), pix, 3)

    # --- A list of lines: (line, frame_id, timestamp, ip_id). ip_id starts at 1 after reset. ---
    lines = []
    ip_id = 1
    for frame_id, first, count in ((0, 0, 3), (1, 117, 5), (0xFFFF, 0, 2)):
        for k in range(count):
            ln = (first + k) % V_LINES
            fid = frame_id if first + k < V_LINES else (frame_id + 1) & 0xFFFF
            lines.append((ln, fid, rnd.randrange(1 << 32), ip_id))
            ip_id += 1
    with open(os.path.join(d, 'tx_lines.hex'), 'w') as f:
        f.write(f'{len(lines):04x}\n')
        for ln, fid, ts, iid in lines:
            f.write(f'{ln:04x}\n{fid:04x}\n{ts >> 16:04x}\n{ts & 0xFFFF:04x}\n')

    # Expected stream for udp_ip_tx (offsets 0..289 per line) and mac_tx (wire frames).
    data_all, wire_all = [], []
    for ln, fid, ts, iid in lines:
        px = pix[ln * H_PIXELS:(ln + 1) * H_PIXELS]
        data = build_data(px, fid, ln, ts, iid)
        data_all += list(data)
        wire_all += list(wire_frame(data))
    write_hex(os.path.join(d, 'tx_expect_data.hex'), data_all)
    write_hex(os.path.join(d, 'tx_expect_wire.hex'), wire_all)

    # --- udp_ip_tx audio case: sent right after the lines above, so ip_id goes on.
    # (is_audio, line, frame_id = audio sequence number for audio, timestamp).
    # An audio packet is line 0 with UDP port 5001 in both ports; a video line
    # after it must still use 5000.
    # Own generator, so the vectors after this one are the same as before.
    ra = random.Random(a.seed + 5001)
    aud_lines = [(1, 0, 0x1234, ra.randrange(1 << 32)), (0, 42, 7, ra.randrange(1 << 32)),
                 (1, 0, 0x1235, ra.randrange(1 << 32))]
    aud_data = []
    with open(os.path.join(d, 'tx_aud_lines.hex'), 'w') as f:
        f.write(f'{len(aud_lines):04x}\n')
        for aud, ln, fid, ts in aud_lines:
            f.write(f'{aud:04x}\n{ln:04x}\n{fid:04x}\n{ts >> 16:04x}\n{ts & 0xFFFF:04x}\n')
            px = pix[ln * H_PIXELS:(ln + 1) * H_PIXELS]
            aud_data += list(build_data(px, fid, ln, ts, ip_id,
                                        port=UDP_PORT_AUDIO if aud else UDP_PORT))
            ip_id += 1
    write_hex(os.path.join(d, 'tx_aud_expect_data.hex'), aud_data)

    # --- mac_tx short-frame test: 3 frames of 20, 59 and 60 data bytes -> padding ---
    with open(os.path.join(d, 'mac_short.hex'), 'w') as f:
        for n in (20, 59, 60):
            data = bytes(rnd.randrange(256) for _ in range(n))
            f.write(f'{n:04x}\n')
            for b in data:
                f.write(f'{b:04x}\n')
            w = wire_frame(data)
            f.write(f'{len(w):04x}\n')
            for b in w:
                f.write(f'{b:04x}\n')

    # --- udp_ip_rx: good frames (offsets 0..289) for Board B, plus expected pixels ---
    rx_lines = [(5, 3), (6, 3), (7, 3), (0, 4), (1, 4), (3, 4)]   # (line, frame_id); line 2 skipped
    rx_frames, rx_pix = [], []
    for i, (ln, fid) in enumerate(rx_lines):
        px = [rnd.randrange(4096) for _ in range(H_PIXELS)]
        rx_frames.append(build_data(px, fid, ln, 1000 * i, 50 + i))
        rx_pix += px
    with open(os.path.join(d, 'rx_frames.hex'), 'w') as f:
        for fr in rx_frames:
            for b in fr:
                f.write(f'{b:02x}\n')
    write_hex(os.path.join(d, 'rx_pixels.hex'), rx_pix, 3)
    with open(os.path.join(d, 'rx_lines.hex'), 'w') as f:
        for ln, fid in rx_lines:
            f.write(f'{ln:04x}\n{fid:04x}\n')

    print(f'vectors written to {d}: crc, ipcsum, pix_mem, tx_lines ({len(lines)} lines), '
          f'tx_expect_data/wire, mac_short, rx_frames ({len(rx_frames)} frames)')


def main():
    p = argparse.ArgumentParser(description='Protocol reference model for the FPGA video link.')
    sub = p.add_subparsers(dest='cmd', required=True)

    f = sub.add_parser('frame', help='one line -> ref_data.hex, ref_wire.hex, ref_pixels.hex')
    f.add_argument('--line', type=int, default=25)
    f.add_argument('--frame-id', type=int, default=7)
    f.add_argument('--timestamp', type=lambda s: int(s, 0), default=0x12345678)
    f.add_argument('--ip-id', type=int, default=1)
    f.add_argument('--src-mac', type=lambda s: int(s, 0), default=MAC_A)
    f.add_argument('--dst-mac', type=lambda s: int(s, 0), default=MAC_B)
    f.add_argument('--src-ip', type=lambda s: int(s, 0), default=IP_A)
    f.add_argument('--dst-ip', type=lambda s: int(s, 0), default=IP_B)
    f.add_argument('--pattern', choices=['bars', 'random'], default='bars')
    f.add_argument('--seed', type=int, default=1)
    f.add_argument('--out-dir', default='.')
    f.set_defaults(func=cmd_frame)

    v = sub.add_parser('vectors', help='write every test-vector file')
    v.add_argument('--seed', type=int, default=2026)
    v.add_argument('--out-dir', default='.')
    v.set_defaults(func=cmd_vectors)

    a = p.parse_args()
    a.func(a)


if __name__ == '__main__':
    main()
