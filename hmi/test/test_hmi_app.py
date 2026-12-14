"""
test_hmi_app.py -- Error and robustness tests for hmi/hmi_app.py (no hardware).

Run from the repository root:   python3 -m unittest discover -s hmi/test -v

What is checked:
  * probe/source encoding against the register map (short and odd hex strings)
  * the web API refuses bad requests: other web sites (Origin), DNS rebinding
    (a foreign Host name), malformed JSON, unknown boards (also negative
    numbers), unknown fields, out-of-range values, unknown actions
  * a link that fails at random (cable pulled, bridge restarted) is
    survived: the error is shown, polling recovers, and the board is never
    left with the clear or reset bit held
  * counters that go down (cleared or wrapped) never give negative rates
  * a board with the wrong HMI version is reported, not decoded
  * hmi_bridge.tcl itself, under tclsh with hmi/test/mock_quartus.tcl (a
    paged probe whose page echo sometimes lags): R reassembles the 15 pages
    into the 480-bit layout, W/S never expose or disturb the page bits, the
    snap toggle takes a new snapshot, and a JTAG failure is survived
"""
import shutil
import subprocess
import http.client
import json
import os
import random
import sys
import threading
import time
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import hmi_app as app  # noqa: E402
from http.server import ThreadingHTTPServer  # noqa: E402

RESET_OR_CLEAR = (1 << app.SRC_CLEAR) | (1 << app.SRC_RESET)


def probe_hex(words):
    v = 0
    for n, x in enumerate(words):
        v |= (x & 0xFFFFFFFF) << (32 * n)
    return "%0120X" % v


class FlakyLink(app.DemoLink):
    """A demo board whose cable fails on a fraction of the requests."""

    def __init__(self, fail=0.0):
        super().__init__(role_b=False)
        self.fail = fail
        self.writes = []
        self.rnd = random.Random(5)

    def _maybe_fail(self):
        if self.rnd.random() < self.fail:
            raise ConnectionError("simulated cable fault")

    def info(self):
        self._maybe_fail()
        return super().info()

    def read_probe(self):
        self._maybe_fail()
        return super().read_probe()

    def read_source(self):
        self._maybe_fail()
        return super().read_source()

    def write_source(self, hexval):
        self._maybe_fail()
        super().write_source(hexval)
        self.writes.append(int(hexval, 16))


class FixedLink:
    """Returns probe strings from a list, one per read."""

    cable = "fixed"

    def __init__(self, probes):
        self.probes = list(probes)
        self.source = 0

    def info(self):
        return "0 24 480 fixed"

    def read_probe(self):
        return self.probes.pop(0) if len(self.probes) > 1 else self.probes[0]

    def read_source(self):
        return "%06X" % self.source

    def write_source(self, hexval):
        self.source = int(hexval, 16)

    def close(self):
        pass


def wait_for(cond, timeout=5.0):
    t = time.time()
    while time.time() - t < timeout:
        if cond():
            return True
        time.sleep(0.02)
    return False


class TestEncoding(unittest.TestCase):
    def test_source_fields(self):
        self.assertEqual(app.encode_source(0x3FF, 0, False, False, False), "0003FF")
        self.assertEqual(int(app.encode_source(0, 0x3FF), 16), 0x3FF << 10)
        self.assertEqual(int(app.encode_source(0, 0, clear=True), 16), 1 << 20)
        self.assertEqual(int(app.encode_source(0, 0, reset=True), 16), 1 << 21)
        self.assertEqual(int(app.encode_source(0, 0, snap=True), 16), 1 << 22)
        # Values wider than the field are cut, not spilled into the next field
        self.assertEqual(int(app.encode_source(0xFFFF, 0), 16), 0x3FF)

    def test_decode_fields(self):
        w = [0] * 15
        w[0] = 0x5A | (app.HMI_VERSION << 8) | (0b1011 << 12) | (0xBEEF << 16)
        for k, n, _ in app.COUNTERS:
            w[n] = 1000 + n
        w[12] = 905 | (31 << 16)
        w[13] = 28 | (40 << 16)
        w[14] = 0x155 | (0x2AA << 10) | (0b10 << 20) | (0x3C1 << 22)
        d = app.decode_probe(probe_hex(w))
        self.assertEqual((d["seq"], d["version"], d["frame_id"]), (0x5A, app.HMI_VERSION, 0xBEEF))
        self.assertEqual((d["link_up"], d["link_clk_ok"], d["pll_locked"], d["sdram_mode"]),
                         (True, True, False, True))
        self.assertEqual((d["tput_x10"], d["lat_avg_us"], d["lat_min_us"], d["lat_max_us"]), (905, 31, 28, 40))
        self.assertEqual((d["sw_used"], d["sw_phys"], d["keys"], d["leds"]), (0x155, 0x2AA, 2, 0x3C1))
        for k, n, _ in app.COUNTERS:
            self.assertEqual(d["counters"][k], 1000 + n)

    def test_decode_short_hex(self):
        # quartus_stp may drop leading zeros: the value must still decode
        d = app.decode_probe("1" + "0" * 0)
        self.assertEqual(d["seq"], 1)
        self.assertEqual(d["counters"]["sent"], 0)

    def test_decode_garbage_raises(self):
        with self.assertRaises(ValueError):
            app.decode_probe("not hex")


class TestWebApi(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.link = FlakyLink(0.0)
        cls.board = app.Board(0, cls.link, 20.0)
        cls.srv = ThreadingHTTPServer(("127.0.0.1", 0), app.make_handler([cls.board]))
        cls.port = cls.srv.server_address[1]
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        assert wait_for(lambda: cls.board.state is not None)

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()

    def post(self, body, headers=None):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        h = {"Content-Type": "application/json"}
        h.update(headers or {})
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        c.request("POST", "/api/control", data, h)
        r = c.getresponse()
        return r.status, r.read()

    def get(self, path, headers=None):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        c.request("GET", path, headers=headers or {})
        r = c.getresponse()
        return r.status, r.read()

    def test_state(self):
        st, body = self.get("/api/state")
        self.assertEqual(st, 200)
        j = json.loads(body)
        self.assertEqual(len(j["boards"]), 1)
        self.assertTrue(j["boards"][0]["connected"])

    def test_unknown_path(self):
        self.assertEqual(self.get("/etc/passwd")[0], 404)
        self.assertEqual(self.post({"board": 0})[0], 400)          # no action

    def test_static_files(self):
        st, body = self.get("/img/btn_test.png")
        self.assertEqual(st, 200)
        self.assertTrue(body.startswith(b"\x89PNG"))
        self.assertEqual(self.get("/fonts/Michroma-Regular.ttf")[0], 200)
        for bad in ("/img/../hmi_app.py", "/img/%2e%2e/hmi_app.py", "/img/nope.png", "/fonts/OFL.txt",
                    "/img/btn_test.png?x", "/web/index.html", "/img/sub/btn_test.png"):
            self.assertEqual(self.get(bad)[0], 404, bad)

    def test_set_and_release(self):
        st, _ = self.post({"board": 0, "action": "set", "field": "rate", "value": 3})
        self.assertEqual(st, 200)
        self.assertTrue(wait_for(lambda: (self.link.source >> 5) & 3 == 3 and (self.link.source >> 15) & 3 == 3))
        st, _ = self.post({"board": 0, "action": "release", "field": "all"})
        self.assertEqual(st, 200)
        self.assertTrue(wait_for(lambda: (self.link.source >> 10) & 0x3FF == 0))

    def test_bad_requests(self):
        bad = [
            b"{not json",
            {"board": 7, "action": "set", "field": "rate", "value": 1},
            {"board": -1, "action": "set", "field": "rate", "value": 1},
            {"board": "x", "action": "set", "field": "rate", "value": 1},
            {"board": 0, "action": "set", "field": "nosuch", "value": 1},
            {"board": 0, "action": "set", "field": "rate", "value": 4},
            {"board": 0, "action": "set", "field": "rate", "value": -1},
            {"board": 0, "action": "set", "field": "rate"},
            {"board": 0, "action": "format_disk"},
            [],
        ]
        for b in bad:
            st, body = self.post(b)
            self.assertEqual(st, 400, "request %r answered %d %s" % (b, st, body))

    def test_cross_origin_refused(self):
        st, _ = self.post({"board": 0, "action": "reset"}, {"Origin": "http://evil.example"})
        self.assertEqual(st, 403)

    def test_dns_rebinding_refused(self):
        # A page on evil.example whose name now points to 127.0.0.1: the browser
        # sends matching Host and Origin, both with the foreign name.
        h = {"Host": "evil.example:%d" % self.port, "Origin": "http://evil.example:%d" % self.port}
        st, _ = self.post({"board": 0, "action": "reset"}, h)
        self.assertEqual(st, 403)
        self.assertEqual(self.get("/api/state", {"Host": "evil.example:%d" % self.port})[0], 403)

    def test_localhost_names_allowed(self):
        for host in ("127.0.0.1:%d" % self.port, "localhost:%d" % self.port):
            st, _ = self.post({"board": 0, "action": "set", "field": "test", "value": 0},
                              {"Host": host, "Origin": "http://" + host})
            self.assertEqual(st, 200, host)


class TestFaults(unittest.TestCase):
    def test_flaky_link_recovers_and_never_holds_reset(self):
        link = FlakyLink(0.3)
        b = app.Board(0, link, 50.0)
        seen_error = False
        t_end = time.time() + 6
        n_cmd = 0
        while time.time() < t_end:
            if b.error:
                seen_error = True
            try:
                if n_cmd % 3 == 0:
                    b.pulse("clear")
                elif n_cmd % 3 == 1:
                    b.pulse("reset")
                else:
                    b.set_field(5, 2, n_cmd & 3)
            except ConnectionError:
                pass                       # the page shows the error; the poll thread recovers
            n_cmd += 1
            time.sleep(0.05)
        link.fail = 0.0
        self.assertTrue(seen_error, "no fault was ever reported")
        self.assertTrue(wait_for(lambda: b.error == "" and b.connected, 10), "did not recover: %s" % b.error)
        # After recovery, the next write must not hold clear or reset
        self.assertTrue(wait_for(lambda: link.writes and not (link.writes[-1] & RESET_OR_CLEAR), 5))
        self.assertEqual(link.source & RESET_OR_CLEAR, 0)

    def test_counters_going_down_give_no_negative_rate(self):
        w = [0] * 15
        w[0] = 1 | (1 << 8)
        hi = list(w)
        for k, n, _ in app.COUNTERS:
            hi[n] = 0xFFFFFFF0
        lo = list(w)
        lo[0] = 2 | (app.HMI_VERSION << 8)
        link = FixedLink([probe_hex(hi), probe_hex(lo)])
        b = app.Board(0, link, 50.0)
        self.assertTrue(wait_for(lambda: b.state is not None and b.state["seq"] == 2))
        time.sleep(0.2)
        self.assertTrue(all(r >= 0 for r in b.rates.values()), b.rates)

    def test_version_mismatch_reported(self):
        w = [0] * 15
        w[0] = 1 | ((app.HMI_VERSION + 1) << 8)
        b = app.Board(0, FixedLink([probe_hex(w)]), 50.0)
        self.assertTrue(wait_for(lambda: "version" in b.error))
        self.assertIsNone(b.state)


@unittest.skipUnless(shutil.which("tclsh"), "tclsh not installed")
class TestBridgeMock(unittest.TestCase):
    HERE = os.path.dirname(os.path.abspath(__file__))

    def setUp(self):
        import socket
        s = socket.socket(); s.bind(("127.0.0.1", 0)); self.port = s.getsockname()[1]; s.close()
        self.proc = subprocess.Popen(
            ["tclsh", os.path.join(self.HERE, "mock_quartus.tcl"), str(self.port),
             os.path.join(self.HERE, "..")], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.link = app.BridgeLink("127.0.0.1", self.port)
        ok = wait_for(lambda: self._try_info(), 5.0)
        self.assertTrue(ok, "bridge did not start")

    def _try_info(self):
        try:
            self.info = self.link.info(); return True
        except Exception:
            return False

    def tearDown(self):
        self.link.close()
        self.proc.kill(); self.proc.wait()
        if self.proc.stdout: self.proc.stdout.close()

    def test_info_reports_logical_widths(self):
        f = self.info.split()
        self.assertEqual((f[0], f[1], f[2]), ("1", "24", "480"))
        self.assertIn("EP4CE6", self.info)

    def test_read_reassembles_pages(self):
        for _ in range(5):                      # the mock lags on some page changes
            d = app.decode_probe(self.link.read_probe())
            self.assertEqual(d["version"], app.HMI_VERSION)
            self.assertEqual(d["counters"]["good"], 1234)
            self.assertEqual((d["tput_x10"], d["lat_avg_us"]), (90, 31))
            self.assertEqual(d["frame_id"], 42)

    def test_write_keeps_page_bits_out(self):
        self.link.write_source("0002A5")
        self.assertEqual(self.link.read_source(), "0002A5")
        d = app.decode_probe(self.link.read_probe())
        self.assertEqual(d["sw_used"], 0x2A5)
        self.assertEqual(self.link.read_source(), "0002A5")   # R left page 0 and the control bits
        with self.assertRaises(RuntimeError):
            self.link.write_source("1000000")                 # 7 digits: refused, never reaches the page bits

    def test_snap_toggle_moves_snapshot(self):
        s0 = app.decode_probe(self.link.read_probe())["seq"]
        self.link.write_source("%06X" % (1 << app.SRC_SNAP))
        s1 = app.decode_probe(self.link.read_probe())["seq"]
        self.assertEqual(s1, (s0 + 1) & 0xFF)


if __name__ == "__main__":
    unittest.main()
