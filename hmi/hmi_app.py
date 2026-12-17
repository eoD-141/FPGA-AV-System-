#!/usr/bin/env python3
"""
hmi_app.py -- PC dashboard (HMI) for the FPGA video link.

Shows every board's link status, throughput, latency, line counts and error
counters live in a web browser, and lets you set the board switches (video
source, error injection, loopback, role ...), clear the counters and reset
the design from the PC. It reaches each RZ-EasyFPGA board through its USB-Blaster
cable, with Quartus' In-System Sources and Probes (rtl/ip/hmi_jtag.v,
rtl/hmi_status.v); no extra hardware.

Usage (Python 3.8+, standard library only):
    python hmi/hmi_app.py            find Quartus and every USB-Blaster, start
                                     one hmi_bridge.tcl per cable, open the page
    python hmi/hmi_app.py --demo     no hardware: two simulated boards (A and B)
    python hmi/hmi_app.py --bridge 127.0.0.1:2540
                                     use an hmi_bridge.tcl you started yourself
Options: --port 8080 (web page; the next free port is used if 8080 is taken), --quartus <folder with quartus_stp>,
         --no-browser, --rate 5 (snapshots per second per board).
The page is served on http://127.0.0.1:<port>/ only (not on the network).
"""
import argparse
import glob
import json
import os
import re
import random
import shutil
import socket
import subprocess
import sys
import threading
import time
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
WEB_DIR = os.path.join(HERE, "web")
BRIDGE_TCL = os.path.join(HERE, "hmi_bridge.tcl")
# Files the page loads besides index.html: the rendered buttons, knobs and
# carbon plate (web/img) and the bundled font (web/fonts). Only these two
# folders, plain file names and these types are served.
STATIC_TYPES = {".png": "image/png", ".jpg": "image/jpeg", ".ttf": "font/ttf"}
STATIC_PATH = re.compile(r"^/(img|fonts)/([A-Za-z0-9_-]+(\.[a-z]+))$")

# ---------------------------------------------------------------------------
# Register map (must match rtl/hmi_status.v)
# ---------------------------------------------------------------------------
PROBE_BITS = 480
HMI_VERSION = 2               # 2: paged probe (RZ-EasyFPGA build); the bridge reassembles it
LINES_PER_FRAME = 120                  # project_params.vh V_LINES

COUNTERS = [                           # (key, probe word, label)
    ("sent",       1,  "Lines sent"),
    ("good",       2,  "Good lines received"),
    ("fcs",        3,  "FCS (CRC-32) errors"),
    ("mac_drop",   4,  "MAC address drops"),
    ("size",       5,  "Size errors"),
    ("rx_err",     6,  "MII receive errors"),
    ("ip_err",     7,  "IP header errors"),
    ("udp_drop",   8,  "UDP drops"),
    ("missing",    9,  "Lines missing"),
    ("late",       10, "Sender late"),
    ("overflow",   11, "Receive FIFO overflows"),
]
ERROR_KEYS = ["fcs", "mac_drop", "size", "rx_err", "ip_err", "udp_drop"]   # = HEX "E" sum

SRC_CLEAR, SRC_RESET, SRC_SNAP = 20, 21, 22


def decode_probe(hexstr):
    """Probe hex string (MSB first) -> dict of fields."""
    v = int(hexstr, 16)
    w = [(v >> (32 * n)) & 0xFFFFFFFF for n in range(PROBE_BITS // 32)]
    flags = (w[0] >> 12) & 0xF
    d = {
        "seq": w[0] & 0xFF,
        "version": (w[0] >> 8) & 0xF,
        "link_up": bool(flags & 1),
        "link_clk_ok": bool(flags & 2),
        "pll_locked": bool(flags & 4),
        "sdram_mode": bool(flags & 8),
        "frame_id": w[0] >> 16,
        "tput_x10": w[12] & 0xFFFF,
        "lat_avg_us": w[12] >> 16,
        "lat_min_us": w[13] & 0xFFFF,
        "lat_max_us": w[13] >> 16,
        "sw_used": w[14] & 0x3FF,
        "sw_phys": (w[14] >> 10) & 0x3FF,
        "keys": (w[14] >> 20) & 0x3,
        "leds": (w[14] >> 22) & 0x3FF,
    }
    d["counters"] = {k: w[n] for k, n, _ in COUNTERS}
    return d


def encode_source(sw_val, sw_mask, clear=False, reset=False, snap=False):
    v = (sw_val & 0x3FF) | ((sw_mask & 0x3FF) << 10)
    v |= (int(clear) << SRC_CLEAR) | (int(reset) << SRC_RESET) | (int(snap) << SRC_SNAP)
    return "%06X" % v


# ---------------------------------------------------------------------------
# Links: how a Board reaches its hardware
# ---------------------------------------------------------------------------
class BridgeLink:
    """TCP connection to one hmi_bridge.tcl (one USB-Blaster)."""

    def __init__(self, host, port, proc=None, cable=""):
        self.host, self.port, self.proc, self.cable = host, port, proc, cable
        self.sock = None
        self.rfile = None

    def _connect(self):
        self.sock = socket.create_connection((self.host, self.port), timeout=10)
        self.rfile = self.sock.makefile("r", encoding="ascii", newline="\n")

    def request(self, line):
        for attempt in range(2):
            try:
                if self.sock is None:
                    self._connect()
                self.sock.sendall((line + "\n").encode("ascii"))
                ans = self.rfile.readline()
                if not ans:
                    raise ConnectionError("bridge closed the connection")
                ans = ans.strip()
                if ans.startswith("OK"):
                    return ans[2:].strip()
                raise RuntimeError(ans[4:] if ans.startswith("ERR") else ans)
            except (OSError, ConnectionError):
                self.close()
                if attempt:
                    raise
        return ""

    def info(self):
        return self.request("INFO")

    def read_probe(self):
        return self.request("R")

    def read_source(self):
        return self.request("S")

    def write_source(self, hexval):
        self.request("W " + hexval)

    def close(self):
        try:
            if self.sock:
                self.sock.close()
        except OSError:
            pass
        self.sock = None


class DemoLink:
    """A simulated board, for trying the dashboard with no hardware.
    Two demo boards are 'wired' to each other like the real two-board setup."""

    LINE_RATE = 50e6 / 7000            # 7,142.9 lines/s: 120 lines x 59.52 fps

    def __init__(self, role_b, peer=None):
        self.cable = "Demo board (no hardware)"
        self.source = 0
        self.sw_phys = (1 << 9) if role_b else 0
        self.peer = peer
        self.t = time.time()
        self.frame_id = 0
        self.lines = 0.0
        self.cnt = {k: 0 for k, _, _ in COUNTERS}
        self.seq = 0
        self.snap_last = 0
        self.probe = "0"
        self.lock = threading.Lock()

    def sw_used(self):
        mask = (self.source >> 10) & 0x3FF
        val = self.source & 0x3FF
        return (mask & val) | (~mask & self.sw_phys & 0x3FF)

    def _advance(self):
        now = time.time()
        dt, self.t = now - self.t, now
        if (self.source >> SRC_RESET) & 1:
            self.cnt = {k: 0 for k in self.cnt}
            self.seq = 0
            return
        if (self.source >> SRC_CLEAR) & 1:
            self.cnt = {k: 0 for k in self.cnt}
        n = int(self.LINE_RATE * dt + random.random())
        self.cnt["sent"] += n
        self.lines += n
        self.frame_id = (int(self.lines) // LINES_PER_FRAME) & 0xFFFF

    def _receive(self, n_in, inject, rate_sel):
        """Lines arriving from the sender (myself in loopback, else the peer)."""
        bad = 0
        if inject and n_in:
            div = (1, 10, 100, 1000)[rate_sel]
            bad = sum(1 for _ in range(n_in) if random.random() < 1.0 / div)
        self.cnt["fcs"] += bad
        self.cnt["good"] += n_in - bad
        self.cnt["missing"] += bad if bad else 0

    def _snapshot(self):
        sw = self.sw_used()
        loop = (sw >> 8) & 1
        sender = self if loop else self.peer
        link = sender is not None and (loop or ((sender.sw_used() >> 9) & 1) != ((sw >> 9) & 1))
        n_in = 0
        if link:
            n_in = sender._take_new_lines(self)
            ssw = sender.sw_used()
            self._receive(n_in, (ssw >> 4) & 1, (ssw >> 5) & 3)
        # 9.0 Mbps of video plus 1.6 Mbps of audio (UDP port 5001), as in the README
        tput = 106 + random.randint(-1, 1) if link else 0
        lat = 30 + random.randint(0, 2) if link else 0
        self.seq = (self.seq + 1) & 0xFF
        flags = (1 if link else 0) | (2 if link else 0) | 4
        w = [0] * 15
        w[0] = self.seq | (HMI_VERSION << 8) | (flags << 12) | (self.frame_id << 16)
        for k, n, _ in COUNTERS:
            w[n] = min(self.cnt[k], 0xFFFFFFFF)
        w[12] = tput | (lat << 16)
        w[13] = (max(lat - 2, 0)) | ((lat + 3 if link else 0) << 16)
        # LEDR9-8 are audio (top.v): 8 playing, 9 audio error
        errs = link and (sender.sw_used() >> 4) & 1
        leds = (1 if link else 0) | 2 | (4 if n_in else 0) | (16 if link else 0) \
            | (256 if link else 0) | ((8 | 32 | 512) if errs else 0)
        w[14] = sw | (self.sw_phys << 10) | (0b11 << 20) | (leds << 22)
        v = 0
        for n, x in enumerate(w):
            v |= x << (32 * n)
        self.probe = "%0120X" % v

    def _take_new_lines(self, receiver):
        key = "_sent_to_%d" % id(receiver)
        last = getattr(self, key, self.cnt["sent"])
        setattr(self, key, self.cnt["sent"])
        return max(self.cnt["sent"] - last, 0)

    def info(self):
        return "0 24 480 %s|demo" % self.cable

    def read_probe(self):
        with self.lock:
            self._advance()
            return self.probe

    def read_source(self):
        return "%06X" % self.source

    def write_source(self, hexval):
        with self.lock:
            new = int(hexval, 16)
            snap_changed = ((new ^ self.source) >> SRC_SNAP) & 1
            self.source = new
            self._advance()
            if snap_changed:
                self._snapshot()

    def close(self):
        pass


# ---------------------------------------------------------------------------
# Board: polling, rates, history, commands
# ---------------------------------------------------------------------------
class Board:
    HISTORY = 150                      # samples kept for the charts

    def __init__(self, bid, link, rate_hz):
        self.id = bid
        self.link = link
        self.period = 1.0 / rate_hz
        self.lock = threading.Lock()
        self.sw_val = 0
        self.sw_mask = 0
        self.snap = False
        self.connected = False
        self.error = ""
        self.instance = ""
        self.state = None
        self.recent = []               # [(time, counters)], about the last second
        self.rates = {}
        self.history = []              # [t, tput_mbps, good_lines_per_s, errors_per_s]
        self.stale = 0
        self.t0 = time.time()
        threading.Thread(target=self._run, daemon=True).start()

    # -- link helpers (call with self.lock held) --
    def _write(self, clear=False, reset=False):
        self.link.write_source(encode_source(self.sw_val, self.sw_mask, clear, reset, self.snap))

    def _sync_from_board(self):
        """Take over whatever a previous session left in the source bits."""
        info = self.link.info()
        self.instance = info
        src = int(self.link.read_source() or "0", 16)
        self.sw_val, self.sw_mask = src & 0x3FF, (src >> 10) & 0x3FF
        self.snap = bool((src >> SRC_SNAP) & 1)
        if src & ((1 << SRC_CLEAR) | (1 << SRC_RESET)):
            self._write()              # never leave clear/reset held

    def _poll_once(self):
        with self.lock:
            if not self.connected:
                self._sync_from_board()
                self.connected = True
            self.snap = not self.snap
            self._write()
            raw = self.link.read_probe()
        now = time.time()
        d = decode_probe(raw)
        if d["version"] != HMI_VERSION:
            raise RuntimeError("the board answers with HMI version %d, this app expects %d "
                               "(program the board with the matching build)" % (d["version"], HMI_VERSION))
        if self.state is not None and d["seq"] == self.state["seq"]:
            self.stale += 1            # snapshot did not move: design held in reset?
        else:
            self.stale = 0
        c = d["counters"]
        # Rates over the last ~1 s of snapshots (one JTAG round trip varies by
        # tens of ms, so rates from consecutive snapshots would jitter).
        self.recent.append((now, c))
        while len(self.recent) > 2 and now - self.recent[1][0] >= 1.0:
            self.recent.pop(0)
        t_old, pc = self.recent[0]
        dt = now - t_old
        if dt > 0:
            self.rates = {k: (c[k] - pc[k]) / dt if c[k] >= pc[k] else 0.0 for k in c}
        d["errors_total"] = sum(c[k] for k in ERROR_KEYS)
        err_rate = sum(self.rates.get(k, 0.0) for k in ERROR_KEYS)
        self.history.append([round(now - self.t0, 2), d["tput_x10"] / 10.0,
                             round(self.rates.get("good", 0.0), 1), round(err_rate, 1)])
        del self.history[:-self.HISTORY]
        self.state = d
        self.error = ""

    def _run(self):
        while True:
            t = time.time()
            try:
                self._poll_once()
            except Exception as e:                       # shown on the page
                self.error = str(e)
                with self.lock:
                    self.connected = False
                    self.link.close()
                time.sleep(2.0)
                continue
            time.sleep(max(self.period - (time.time() - t), 0.02))

    # -- commands from the page --
    def set_switch(self, n, value):
        with self.lock:
            self.sw_mask |= 1 << n
            if value:
                self.sw_val |= 1 << n
            else:
                self.sw_val &= ~(1 << n)
            self._write()

    def set_field(self, lo, width, value):
        with self.lock:
            m = ((1 << width) - 1) << lo
            self.sw_mask |= m
            self.sw_val = (self.sw_val & ~m) | ((value << lo) & m)
            self._write()

    def release(self, lo, width):
        with self.lock:
            self.sw_mask &= ~(((1 << width) - 1) << lo)
            self._write()

    def pulse(self, which):
        with self.lock:
            self._write(clear=(which == "clear"), reset=(which == "reset"))
            time.sleep(0.05)
            self._write()
            self.recent = []

    def snapshot(self):
        d = self.state
        return {
            "id": self.id,
            "cable": getattr(self.link, "cable", ""),
            "instance": self.instance,
            "connected": self.connected and self.state is not None,
            "error": self.error,
            "stale": self.stale,
            "state": d,
            "rates": self.rates,
            "sw_mask": self.sw_mask,
            "history": self.history,
            "counter_labels": [[k, label] for k, _, label in COUNTERS],
            "error_keys": ERROR_KEYS,
        }


# ---------------------------------------------------------------------------
# Quartus: find quartus_stp, list cables, start one bridge per cable
# ---------------------------------------------------------------------------
def find_quartus_stp(hint):
    exe = "quartus_stp.exe" if os.name == "nt" else "quartus_stp"
    cands = []
    if hint:
        cands += [os.path.join(hint, exe), os.path.join(hint, "bin64", exe), os.path.join(hint, "quartus", "bin64", exe)]
    w = shutil.which("quartus_stp")
    if w:
        cands.append(w)
    root = os.environ.get("QUARTUS_ROOTDIR")
    if root:
        cands += [os.path.join(root, "bin64", exe), os.path.join(root, "bin", exe)]
    for pat in (r"C:\intelFPGA_lite\*\quartus\bin64", r"C:\altera_lite\*\quartus\bin64",
                r"C:\intelFPGA\*\quartus\bin64", r"C:\altera\*\quartus\bin64",
                os.path.expanduser("~/intelFPGA_lite/*/quartus/bin"),
                os.path.expanduser("~/altera_lite/*/quartus/bin")):
        cands += [os.path.join(p, exe) for p in sorted(glob.glob(pat), reverse=True)]
    for c in cands:
        if c and os.path.isfile(c):
            return c
    return None


def start_bridges(stp, base_port):
    out = subprocess.run([stp, "-t", BRIDGE_TCL, "list"], capture_output=True, text=True, timeout=120)
    cables = [l[6:].strip() for l in out.stdout.splitlines() if l.startswith("CABLE ")]
    if not cables:
        print(out.stdout[-2000:], out.stderr[-2000:])
        sys.exit("No USB-Blaster found. Plug in a board (and install the USB-Blaster driver), then try again.")
    links = []
    for i, hw in enumerate(cables):
        port = base_port + i
        print("Starting bridge for %s on port %d ..." % (hw, port))
        proc = subprocess.Popen([stp, "-t", BRIDGE_TCL, "serve", str(port), hw],
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        ok = False
        t_end = time.time() + 120
        lines = []
        while time.time() < t_end:
            line = proc.stdout.readline()
            if not line:
                break
            lines.append(line.rstrip())
            if "listening on" in line:
                ok = True
                break
        if not ok:
            print("\n".join(lines[-15:]))
            print("Bridge for %s did not start (see above); skipping this cable." % hw)
            proc.kill()
            continue
        threading.Thread(target=lambda p=proc: [None for _ in p.stdout], daemon=True).start()  # drain
        links.append(BridgeLink("127.0.0.1", port, proc, hw))
    if not links:
        sys.exit("No board with the HMI build answered.")
    return links


# ---------------------------------------------------------------------------
# Web server
# ---------------------------------------------------------------------------
SWITCH_FIELDS = {                      # name -> (lowest switch, width)
    "source": (0, 2), "hex": (2, 2), "inject": (4, 1), "rate": (5, 2),
    "test": (7, 1), "loopback": (8, 1), "role": (9, 1),
}


LOCAL_NAMES = ("127.0.0.1", "localhost")


def make_handler(boards):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            pass

        def _local_host(self):
            """Refuse requests whose Host is not this PC's own name. A web page on
            another site can point its own name at 127.0.0.1 (DNS rebinding); the
            browser then sends that foreign name as Host and Origin, which the
            Origin check alone would accept."""
            name = self.headers.get("Host", "").rsplit(":", 1)[0].strip("[]").lower()
            if name in LOCAL_NAMES:
                return True
            self._send(403, '{"error":"open the dashboard as http://127.0.0.1:<port>/"}')
            return False

        def _send(self, code, body, ctype="application/json"):
            data = body if isinstance(body, bytes) else body.encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if not self._local_host():
                return
            if self.path in ("/", "/index.html"):
                with open(os.path.join(WEB_DIR, "index.html"), "rb") as f:
                    self._send(200, f.read(), "text/html; charset=utf-8")
            elif STATIC_PATH.match(self.path) and STATIC_PATH.match(self.path).group(3) in STATIC_TYPES:
                m = STATIC_PATH.match(self.path)
                f = os.path.join(WEB_DIR, m.group(1), m.group(2))
                if not os.path.isfile(f):
                    return self._send(404, '{"error":"not found"}')
                with open(f, "rb") as fh:
                    self._send(200, fh.read(), STATIC_TYPES[m.group(3)])
            elif self.path == "/api/state":
                self._send(200, json.dumps({"boards": [b.snapshot() for b in boards], "time": time.time()}))
            else:
                self._send(404, '{"error":"not found"}')

        def do_POST(self):
            if self.path != "/api/control":
                return self._send(404, '{"error":"not found"}')
            if not self._local_host():
                return
            # Same-origin only: a page on another site must not drive the boards.
            host = self.headers.get("Host", "")
            origin = self.headers.get("Origin")
            if origin and origin.split("://", 1)[-1] != host:
                return self._send(403, '{"error":"cross-origin request refused"}')
            try:
                n = int(self.headers.get("Content-Length", "0"))
                req = json.loads(self.rfile.read(n) or b"{}")
                bi = int(req["board"])
                if not 0 <= bi < len(boards):
                    raise ValueError("no board %d" % bi)
                b = boards[bi]
                act = req["action"]
                if act == "set":
                    lo, width = SWITCH_FIELDS[req["field"]]
                    value = int(req["value"])
                    if not 0 <= value < (1 << width):
                        raise ValueError("value out of range")
                    b.set_field(lo, width, value)
                elif act == "release":
                    if req.get("field") == "all":
                        b.release(0, 10)
                    else:
                        b.release(*SWITCH_FIELDS[req["field"]])
                elif act in ("clear", "reset"):
                    b.pulse(act)
                else:
                    raise ValueError("unknown action")
                self._send(200, '{"ok":true}')
            except Exception as e:
                self._send(400, json.dumps({"error": str(e)}))
    return Handler


def main():
    ap = argparse.ArgumentParser(description="PC dashboard for the FPGA video link")
    ap.add_argument("--demo", action="store_true", help="two simulated boards, no hardware")
    ap.add_argument("--bridge", action="append", default=[], help="host:port of a running hmi_bridge.tcl")
    ap.add_argument("--quartus", default="", help="folder that holds quartus_stp")
    ap.add_argument("--port", type=int, default=8080, help="web page port (the next free one is used if it is taken)")
    ap.add_argument("--bridge-port", type=int, default=2540, help="first port for the bridges")
    ap.add_argument("--rate", type=float, default=5.0, help="snapshots per second per board")
    ap.add_argument("--no-browser", action="store_true")
    a = ap.parse_args()

    if a.demo:
        la = DemoLink(role_b=False)
        lb = DemoLink(role_b=True, peer=la)
        la.peer = lb
        links = [la, lb]
    elif a.bridge:
        links = []
        for s in a.bridge:
            h, p = s.rsplit(":", 1)
            links.append(BridgeLink(h, int(p), cable=s))
    else:
        stp = find_quartus_stp(a.quartus)
        if not stp:
            sys.exit("quartus_stp not found. Pass --quartus <...\\quartus\\bin64> or add it to PATH "
                     "(or try --demo).")
        print("Using", stp)
        links = start_bridges(stp, a.bridge_port)

    boards = [Board(i, l, a.rate) for i, l in enumerate(links)]
    srv = None
    for port in range(a.port, a.port + 20):       # the port may be taken by another program
        try:
            srv = ThreadingHTTPServer(("127.0.0.1", port), make_handler(boards))
            break
        except OSError:
            print("Port %d is in use, trying %d" % (port, port + 1))
    if srv is None:
        sys.exit("No free port from %d to %d; pass --port <n>." % (a.port, a.port + 19))
    url = "http://127.0.0.1:%d/" % srv.server_address[1]
    print("Dashboard: %s  (Ctrl+C to stop)" % url)
    if not a.no_browser:
        threading.Timer(1.0, lambda: webbrowser.open(url)).start()
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        for l in links:
            p = getattr(l, "proc", None)
            if p:
                p.terminate()


if __name__ == "__main__":
    main()
