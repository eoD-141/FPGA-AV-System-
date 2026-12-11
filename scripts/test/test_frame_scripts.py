#!/usr/bin/env python3
# ============================================================================
# test_frame_scripts.py  --  Checks the Python test-frame tools against
#                            rtl/project_params.vh and against each other.
#
# make_test_frame.py and ref_model.py both carry a copy of the shared constants
# ("if one changes, change both"). These tests read project_params.vh and fail
# if a copy has drifted, so the rule no longer depends on someone remembering.
# They also check that the two scripts build the same frame byte for byte.
#
# Run: python3 -m unittest discover -s scripts/test   (run_all_tests.sh does this)
# ============================================================================
import os
import re
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'scripts'))

import make_test_frame as mtf   # noqa: E402
import ref_model as ref         # noqa: E402


def verilog_value(text):
    """48'h02_00_00_00_00_01 -> int, 16'd5000 -> int, 500_000 -> int; None if not a number."""
    t = text.strip().replace('_', '')
    m = re.fullmatch(r"(?:\d+)?'([hdbo])([0-9a-fA-F]+)", t)
    if m:
        return int(m.group(2), {'h': 16, 'd': 10, 'b': 2, 'o': 8}[m.group(1)])
    if re.fullmatch(r'\d+', t):
        return int(t)
    return None


def read_params():
    """Every numeric localparam in project_params.vh (the first value if it is set under `ifdef)."""
    params = {}
    with open(os.path.join(ROOT, 'rtl', 'project_params.vh')) as f:
        for line in f:
            line = line.split('//')[0]
            m = re.match(r'\s*localparam\s*(?:\[[^\]]*\])?\s*(\w+)\s*=\s*([^;]+);', line)
            if m and m.group(1) not in params:
                v = verilog_value(m.group(2))
                if v is not None:
                    params[m.group(1)] = v
    return params


P = read_params()


class ConstantsMatchVerilog(unittest.TestCase):
    def test_params_file_was_read(self):
        for name in ('MAC_A', 'MAC_B', 'IP_A', 'IP_B', 'UDP_PORT', 'WIRE_BYTES', 'CRC_RESIDUE'):
            self.assertIn(name, P)

    def test_make_test_frame(self):
        self.assertEqual(int.from_bytes(mtf.MAC['A'], 'big'), P['MAC_A'])
        self.assertEqual(int.from_bytes(mtf.MAC['B'], 'big'), P['MAC_B'])
        self.assertEqual(int.from_bytes(mtf.MAC['bcast'], 'big'), P['MAC_BROADCAST'])
        self.assertEqual(int.from_bytes(mtf.IP['A'], 'big'), P['IP_A'])
        self.assertEqual(int.from_bytes(mtf.IP['B'], 'big'), P['IP_B'])
        for name in ('UDP_PORT', 'H_PIXELS', 'PREAMBLE_LEN', 'PREAMBLE_BYTE', 'SFD_BYTE',
                     'DATA_BYTES', 'WIRE_BYTES'):
            self.assertEqual(getattr(mtf, name), P[name], name)

    def test_ref_model(self):
        for name in ('MAC_A', 'MAC_B', 'IP_A', 'IP_B', 'UDP_PORT', 'H_PIXELS', 'V_LINES',
                     'PREAMBLE_LEN', 'PREAMBLE_BYTE', 'SFD_BYTE', 'ETHERTYPE_IPV4', 'IP_VER_IHL',
                     'IP_TOS', 'IP_FLAGS', 'IP_TTL', 'IP_PROTO_UDP', 'IP_TOTAL_LEN', 'UDP_LEN',
                     'DATA_BYTES', 'WIRE_BYTES'):
            self.assertEqual(getattr(ref, name), P[name], name)
        self.assertEqual(ref.MIN_DATA, P['MIN_FRAME'] - P['FCS_BYTES'])

    def test_layout_adds_up(self):
        self.assertEqual(P['FRAME_BYTES'], P['DATA_BYTES'] + P['FCS_BYTES'])
        self.assertEqual(P['WIRE_BYTES'], P['PREAMBLE_LEN'] + 1 + P['FRAME_BYTES'])
        self.assertEqual(P['PIXEL_BYTES'], P['H_PIXELS'] * 12 // 8)
        self.assertEqual(P['OFF_FCS'], P['OFF_PIXELS'] + P['PIXEL_BYTES'])
        self.assertEqual(P['UDP_LEN'], 8 + P['VID_HDR_BYTES'] + P['PIXEL_BYTES'])
        self.assertEqual(P['IP_TOTAL_LEN'], 20 + P['UDP_LEN'])


class TestFrame(unittest.TestCase):
    def build(self, **kw):
        args = dict(dst='B', src='A', frame_id=7, line=25, timestamp=0x12345678, ip_id=1)
        args.update(kw)
        return mtf.build_frame(**args)

    def test_same_bytes_as_ref_model(self):
        for dst, src, line in (('B', 'A', 25), ('A', 'B', 0), ('B', 'A', 119)):
            wire, _, _ = self.build(dst=dst, src=src, line=line)
            pixels = []
            for x in range(P['H_PIXELS']):
                r, g, b = mtf.test_pixel(x, line)
                pixels.append((r << 8) | (g << 4) | b)
            data = ref.build_data(pixels, 7, line, 0x12345678, 1,
                                  src_mac=P['MAC_' + src], dst_mac=P['MAC_' + dst],
                                  src_ip=P['IP_' + src], dst_ip=P['IP_' + dst])
            self.assertEqual(wire, ref.wire_frame(data), f'{src}->{dst} line {line}')

    def test_fcs_and_checksum(self):
        wire, csum, fcs = self.build()
        frame = wire[P['PREAMBLE_LEN'] + 1:]              # Dest MAC .. FCS
        self.assertEqual(len(frame), P['FRAME_BYTES'])
        # A frame with a correct FCS leaves the CRC register at the residue.
        self.assertEqual(~zlib.crc32(frame) & 0xFFFFFFFF, P['CRC_RESIDUE'])
        ip_hdr = frame[P['OFF_IP']:P['OFF_UDP']]
        total = sum(struct.unpack('>10H', ip_hdr))
        while total >> 16:
            total = (total & 0xFFFF) + (total >> 16)
        self.assertEqual(total, 0xFFFF)                   # header checksum verifies
        self.assertEqual(struct.unpack('>H', ip_hdr[10:12])[0], csum)

    def test_default_file(self):
        with tempfile.TemporaryDirectory() as d:
            out = os.path.join(d, 'f.hex')
            r = subprocess.run([sys.executable, os.path.join(ROOT, 'scripts', 'make_test_frame.py'),
                                '--out', out], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)
            with open(out) as f:
                lines = f.read().split()
            self.assertEqual(len(lines), P['WIRE_BYTES'])
            self.assertEqual(bytes(int(x, 16) for x in lines), self.build()[0])
            self.assertIn('FCS on the wire', r.stdout)

    def test_committed_quartus_copy_is_current(self):
        # quartus/test_frame.hex is read by frame_blaster in the rx_test revision.
        with open(os.path.join(ROOT, 'quartus', 'test_frame.hex')) as f:
            got = bytes(int(x, 16) for x in f.read().split())
        self.assertEqual(got, self.build()[0], 'run: python3 scripts/make_test_frame.py '
                                               '--out quartus/test_frame.hex')

    def test_bad_arguments_are_refused(self):
        for args in (['--line', '70000'], ['--frame-id', '-1'], ['--timestamp', '0x100000000']):
            r = subprocess.run([sys.executable, os.path.join(ROOT, 'scripts', 'make_test_frame.py'),
                                '--out', os.devnull] + args, capture_output=True, text=True)
            self.assertEqual(r.returncode, 2, args)
            self.assertIn('must be', r.stderr)


if __name__ == '__main__':
    unittest.main()
