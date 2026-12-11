#!/usr/bin/env python3
"""
stress_gen.py  --  Random error stimulus and expected results for tb_rx_stress.

Builds a long, seeded stream of frames as they would appear on the MII pins
(nibbles + RX_DV), each one either good or damaged in one of many ways, and runs
it through a byte-level software model of mii_rx -> mac_rx -> udp_ip_rx to
predict exactly what the hardware must report:

  stress_stim.txt      one record per frame: timing knobs, then the nibbles
  stress_mac.txt       expected mac_rx outcome per frame, in order (G F M S R)
  stress_udp.txt       expected udp_ip_rx outcome per good frame (OK AUD IP UDP),
                       with frame_commit / line_missing flags and the line number
                       (OK) or the audio sequence number (AUD)
  stress_pix.hex       the 160 pixels (or audio halves) of every accepted frame, in order
  stress_good.txt      one plain good frame (used by the reset tests)

Usage:  python3 stress_gen.py [--frames N] [--seed S] [--out-dir DIR]

Damage kinds (weights in KINDS below):
  good, odd trailing nibble, short/long preamble, no preamble, bit flips anywhere
  (preamble, SFD, header, pixels, FCS), RX_DV cut at a random nibble, runt and
  oversized frames with a valid FCS, wrong/broadcast destination MAC, every
  checked IPv4/UDP/video header field wrong with a valid FCS (checksum kept or
  recomputed), line number out of range, skipped/repeated lines, frame id jumps,
  random noise bursts, link-clock pauses in the middle of a frame, and good
  audio packets (UDP port 5001, any line number) between the video lines.
Link clock: every frame picks a frequency between 23 and 27 MHz plus jitter.
"""
import argparse
import os
import random
import struct
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ref_model as rm  # noqa: E402

MY_MAC, MY_IP = rm.MAC_B, rm.IP_B          # The receiver under test is Board B
PEER_MAC, PEER_IP = rm.MAC_A, rm.IP_A


# ----------------------------------------------------------------------------
# Software model of the receive chain (same rules as the RTL, byte level)
# ----------------------------------------------------------------------------
def mii_bytes(nibbles):
    """mii_rx: pairs of nibbles (low first) -> bytes; a trailing half byte is dropped."""
    return bytes((nibbles[i] & 0xF) | ((nibbles[i + 1] & 0xF) << 4) for i in range(0, len(nibbles) - 1, 2))


def mac_model(b):
    """mac_rx: returns (event, data) where event is None/'R'/'S'/'F'/'M'/'G' and
    data the bytes udp_ip_rx sees (None if it sees no eop)."""
    n = len(b)
    if n == 0:
        return None, None
    if n == 1:
        return 'R', None
    if b[0] != 0x55:
        return 'R', None
    i = 1
    while i < n:                                   # S_PRE
        last = (i == n - 1)
        if b[i] == 0xD5:
            if last:
                return 'R', None
            data = b[i + 1:]
            break
        if b[i] != 0x55:
            return 'R', None                       # one rx_err pulse, then S_DROP
        if last:
            return 'R', None
        i += 1
    total = len(data)
    eop_data = data[:-4] if total >= 5 else None
    if total >= 2048:
        total = 0                                  # 11-bit counter saturates at 2047, +1 wraps
    if total < 64 or total > 1518:
        return 'S', eop_data
    body, fcs = data[:-4], data[-4:]
    if struct.pack('<I', zlib.crc32(body) & 0xFFFFFFFF) != fcs:
        return 'F', eop_data
    dst = data[:6]
    if dst != MY_MAC.to_bytes(6, 'big') and dst != b'\xff' * 6:
        return 'M', eop_data
    return 'G', eop_data


class UdpModel:
    """udp_ip_rx: header checks, then frame_commit / line_missing bookkeeping."""

    def __init__(self):
        self.have_frame = False
        self.cur_frame = 0
        self.exp_line = 0

    def run(self, d):
        if len(d) != rm.DATA_BYTES:
            return ('IP',)
        ok = (d[12:14] == b'\x08\x00' and d[14] == 0x45 and d[16:18] == struct.pack('>H', 276)
              and d[23] == 17 and rm.ones_sum(rm.header_words(d[14:34])) == 0xFFFF)
        if not ok:
            return ('IP',)
        port = (d[36] << 8) | d[37]
        audio = port == rm.UDP_PORT_AUDIO        # port 5001: audio packet, line not checked
        ok = (d[30:34] == MY_IP.to_bytes(4, 'big') and port in (rm.UDP_PORT, rm.UDP_PORT_AUDIO)
              and d[38:40] == struct.pack('>H', rm.UDP_LEN)
              and (audio or (d[44] == 0 and d[45] < rm.V_LINES)))
        if not ok:
            return ('UDP',)
        if audio:                                # to the audio outputs; video bookkeeping untouched
            return ('AUD', (d[42] << 8) | d[43], rm.unpack_pixels(d[50:290]))
        frame = (d[42] << 8) | d[43]
        line = d[45] & 0x7F
        commit = int(self.have_frame and frame != self.cur_frame)
        missing = int(self.have_frame and line != self.exp_line)
        self.have_frame, self.cur_frame = True, frame
        self.exp_line = 0 if line == rm.V_LINES - 1 else line + 1
        return ('OK', commit, missing, line, rm.unpack_pixels(d[50:290]))


# ----------------------------------------------------------------------------
# Stimulus
# ----------------------------------------------------------------------------
def nibbles_of(wire):
    out = []
    for x in wire:
        out += [x & 0xF, x >> 4]
    return out


def with_fcs(data):
    return data + struct.pack('<I', zlib.crc32(data) & 0xFFFFFFFF)


def preamble(n=7):
    return bytes([0x55] * n + [0xD5])


def fix_ip_csum(d):
    d = bytearray(d)
    d[24:26] = b'\x00\x00'
    d[24:26] = struct.pack('>H', rm.ip_checksum(bytes(d[14:34])))
    return bytes(d)


KINDS = [  # (name, weight)
    ('good', 30), ('odd_nibble', 4), ('preamble_len', 5), ('no_preamble', 1),
    ('bitflip', 14), ('truncate', 8), ('runt', 2), ('oversize', 2), ('long_ok_crc', 2),
    ('dst_mac', 3), ('broadcast', 2), ('hdr_field', 10), ('line_range', 2),
    ('line_skip', 4), ('frame_jump', 3), ('noise', 3), ('clk_pause', 3), ('tiny', 2),
    ('audio', 6),
]


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[1])
    ap.add_argument('--frames', type=int, default=1500)
    ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--out-dir', default='.')
    a = ap.parse_args()
    rnd = random.Random(a.seed)
    names = [k for k, _ in KINDS]
    weights = [w for _, w in KINDS]

    stim, mac_exp, udp_exp, pix = [], [], [], []
    counts = {}
    udp = UdpModel()
    frame_id, line, ip_id, ts = 0, 0, 1, 0x1000
    aud_seq = 0

    for _ in range(a.frames):
        kind = rnd.choices(names, weights)[0]
        counts[kind] = counts.get(kind, 0) + 1
        # The "next" line of a normal video stream
        if kind == 'line_skip':
            line = (line + rnd.randint(2, 30)) % rm.V_LINES if rnd.random() < 0.7 else (line - 1) % rm.V_LINES
        elif kind == 'frame_jump':
            frame_id = rnd.randrange(65536)
        pixels = [rnd.randrange(4096) for _ in range(rm.H_PIXELS)]
        data = rm.build_data(pixels, frame_id, line, ts, ip_id, PEER_MAC, MY_MAC, PEER_IP, MY_IP)
        adv = True
        if kind == 'audio':
            # UDP port 5001 between video lines: line number 0 as sent, or any
            # value (not checked for audio); the video stream does not advance.
            data = rm.build_data(pixels, aud_seq, rnd.choice([0, 0, rnd.randrange(65536)]), ts, ip_id,
                                 PEER_MAC, MY_MAC, PEER_IP, MY_IP, port=rm.UDP_PORT_AUDIO)
            aud_seq = (aud_seq + rnd.choice([1, 1, 1, 2])) & 0xFFFF
            adv = False
        ip_id += 1
        ts += rnd.randint(1000, 20000)
        pre = preamble()
        body = data
        pause_at, pause_ns = -1, 0

        if kind == 'preamble_len':
            pre = preamble(rnd.randint(1, 15))
        elif kind == 'no_preamble':
            pre = bytes([0xD5])
        elif kind == 'runt':
            body = data[:rnd.randint(0, 59)]
        elif kind == 'oversize':
            body = data + bytes(rnd.randrange(256) for _ in range(rnd.randint(1225, 1300)))
        elif kind == 'long_ok_crc':
            body = data + bytes(rnd.randrange(256) for _ in range(rnd.randint(1, 40)))
        elif kind == 'dst_mac':
            m = bytearray(data)
            m[rnd.randrange(6)] ^= 1 << rnd.randrange(8)
            body = bytes(m)
        elif kind == 'broadcast':
            body = b'\xff' * 6 + data[6:]
        elif kind == 'hdr_field':
            m = bytearray(data)
            off = rnd.choice([12, 13, 14, 16, 17, 23, 24, 25, 30, 31, 32, 33, 36, 37, 38, 39, 44])
            m[off] ^= 1 << rnd.randrange(8)
            if off not in (24, 25) and rnd.random() < 0.5:
                m = bytearray(fix_ip_csum(bytes(m)))
            body = bytes(m)
        elif kind == 'line_range':
            m = bytearray(data)
            m[45] = rnd.randint(rm.V_LINES, 255)
            body = bytes(m)
        elif kind == 'clk_pause':
            pause_ns = rnd.randint(200, 20000)
        wire = pre + with_fcs(body) if kind != 'tiny' else b''

        if kind == 'bitflip':
            w = bytearray(wire)
            for _ in range(rnd.randint(1, 3)):
                w[rnd.randrange(len(w))] ^= 1 << rnd.randrange(8)
            wire = bytes(w)
        nib = nibbles_of(wire)
        if kind == 'odd_nibble':
            nib.append(rnd.randrange(16))
        elif kind == 'truncate':
            nib = nib[:rnd.randint(1, len(nib) - 1)]
        elif kind == 'noise':
            nib = [rnd.randrange(16) for _ in range(rnd.randint(1, 700))]
            adv = False
        elif kind == 'tiny':
            nib = [rnd.randrange(16) for _ in range(rnd.randint(1, 4))]
            adv = False
        if kind == 'clk_pause':
            pause_at = rnd.randint(1, len(nib) - 1)

        # Expected outcome from the software model
        ev, d = mac_model(mii_bytes(nib))
        if ev is not None:
            mac_exp.append(ev)
        if ev == 'G':
            r = udp.run(d)
            if r[0] == 'OK':
                udp_exp.append('OK %d %d %d' % (r[1], r[2], r[3]))
                pix.extend(r[4])
            elif r[0] == 'AUD':
                udp_exp.append('AUD %d' % r[1])
                pix.extend(r[2])
            else:
                udp_exp.append(r[0])
        if adv and kind not in ('line_range',):
            if line == rm.V_LINES - 1:
                line, frame_id = 0, (frame_id + 1) & 0xFFFF
            else:
                line += 1

        # Link clock for this frame: 23..27 MHz, +-1.5 ns jitter on each half period
        half_ps = rnd.choice([20000, 20000, 19998, 20002, rnd.randint(18520, 21740)])
        jitter_ps = rnd.choice([0, 500, 1500])
        ifg = rnd.choice([1, 2, 3, 24, 24, 24, rnd.randint(1, 60)])
        stim.append('%d %d %d %d %d %d\n%s\n' % (len(nib), ifg, half_ps, jitter_ps, pause_at, pause_ns,
                                                  ''.join('%x' % x for x in nib)))

    os.makedirs(a.out_dir, exist_ok=True)
    with open(os.path.join(a.out_dir, 'stress_stim.txt'), 'w') as f:
        f.write('%d\n' % len(stim))
        f.writelines(stim)
    with open(os.path.join(a.out_dir, 'stress_mac.txt'), 'w') as f:
        f.write('%d\n' % len(mac_exp))
        f.write('\n'.join(mac_exp) + '\n')
    with open(os.path.join(a.out_dir, 'stress_udp.txt'), 'w') as f:
        f.write('%d\n' % len(udp_exp))
        f.write('\n'.join(udp_exp) + '\n')
    rm.write_hex(os.path.join(a.out_dir, 'stress_pix.hex'), pix, width=3)
    good = nibbles_of(preamble() + with_fcs(rm.build_data([rnd.randrange(4096) for _ in range(rm.H_PIXELS)],
                                                          0, 0, 0, 1, PEER_MAC, MY_MAC, PEER_IP, MY_IP)))
    with open(os.path.join(a.out_dir, 'stress_good.txt'), 'w') as f:
        f.write('%d\n%s\n' % (len(good), ''.join('%x' % x for x in good)))
    summary = {e: mac_exp.count(e) for e in 'GFMSR'}
    summary.update({e: sum(1 for u in udp_exp if u.split()[0] == e) for e in ('OK', 'AUD', 'IP', 'UDP')})
    print('stress_gen: %d frames, kinds %s' % (a.frames, dict(sorted(counts.items()))))
    print('stress_gen: expected %s' % summary)


if __name__ == '__main__':
    main()
