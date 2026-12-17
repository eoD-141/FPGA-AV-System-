# Design rationale

This document explains why the design is built the way it is. Every number
below comes from a named file in this repository. Where a section of the usual
template (plant model, LQR, observers, solvers) has no counterpart in this
design, it says so instead of inventing one.

The design is a two-board, hardware-only audio-video link on an Intel
Cyclone IV E `EP4CE6E22C8` (6,272 logic elements). It has no soft processor,
no floating point and no continuous-time plant. It contains exactly one
closed control loop: the audio playback rate control in
`rtl/audio/rx_playback.v`. Everything else is fixed-point datapath, counting
and protocol logic, so most of the reasoning below is about word lengths,
saturation, clock-domain crossing and logic-versus-memory trade-offs.

Notation: `clk_sys` = 50 MHz (`SYS_CLK_HZ`), one tick = 20 ns.

## 1. System model

### 1.1 What is being controlled

There is no physical plant with continuous-time nonlinear dynamics. The only
dynamic system is the audio jitter buffer that sits between two independent
crystals. In this repository those crystals are the two boards' 50 MHz
oscillators. The sender's microphone clock comes from `i2s_clkgen.v`, which is
a fixed divide of its `clk_sys`. The receiver's DAC clock comes from the
numerically controlled oscillator `i2s_clkgen_nco.v`.

Nominal sample rate (both sides), from the divide in `i2s_clkgen.v` and
`i2s_clkgen_nco.v` (64 BCLK periods per stereo frame, BCLK = `clk_sys`/16):

$$f_s = \frac{50\,\text{MHz}}{16 \cdot 64} = \frac{50\,\text{MHz}}{1024} = 48\,828.125\ \text{Hz}$$

Let the sender's sample clock be $f_w = f_s(1+\delta)$, where $\delta$ is the
crystal mismatch, and the receiver's DAC clock be $f_r = f_s(1+r)$, where $r$
is the rate correction applied by the controller.

### 1.2 State, input and update period

- State: the jitter-buffer fill level $L$ in samples. This is `level`, the
  `count` output of `sync_fifo #(.DW(24), .AW(10))` in `audio_rx.v`, which
  holds 1,024 samples.
- Input: the rate correction $r$. In hardware this is the signed register
  `rate` in units of $2^{-20}$ of the nominal step, so one unit is
  $0.954$ ppm.
- Disturbance: the clock mismatch $\delta$.
- Sampling: the controller updates once every 120 played frames (`fcnt`
  counts 0..119), so the update period is

$$T_u = \frac{120}{f_s} = \frac{120 \cdot 1024}{50\,\text{MHz}} = 2.4576\ \text{ms}.$$

During one update period the receiver plays 120 samples and the sender
delivers $120\,f_w/f_r \approx 120(1+\delta-r)$ samples, to first order in
$\delta$ and $r$, which are both below $5\times10^{-3}$. The plant is
therefore a pure discrete integrator:

$$L[k+1] = L[k] + 120\,(\delta - r[k]).$$

There is no nonlinearity to linearize and no continuous-time model to
discretize. The "$A$, $B$" of the plant are the scalars $A = 1$ and
$B = -120$, with the disturbance entering as $+120\,\delta$. Packet arrival
adds a sawtooth on top: 80 samples arrive at once every 1.64 ms, which is
80 samples / $f_s$. This is why the controller works on the 120-frame average
of the level, not the instantaneous level.

### 1.3 Why this update period

$T_u$ = 2.4576 ms spans exactly 1.5 audio packets: 120 samples per update and
80 samples per packet (`audio_pkt_source.v`). Averaging over 120 frames
smooths out most of the packet sawtooth. The average is computed without a
divider:

$$\bar L = \frac{\sum_{i=0}^{119} L_i \cdot 273}{2^{15}}, \qquad \frac{273}{32768} = \frac{1}{120.03}$$

This is `prod_avg <= (lsum + level) * 27'd273` and `prod_avg[25:15]`. The
error of the constant is −0.024%. Crystal mismatch drifts on a timescale of
seconds to minutes, so a 2.5 ms control period is at least two orders of
magnitude faster than the disturbance it has to follow.

## 2. Control law and tuning

### 2.1 Equations, as implemented

From `rx_playback.v` (three pipeline stages `upd[0..2]`; the 3-clock delay is
negligible against $T_u$):

$$e[k] = \operatorname{sat}_{\pm 16}\left(\bar L[k] - 300\right) \qquad (`EMAX = 16`, `TARGET_AVG = 300`)$$

$$I[k+1] = \operatorname{sat}_{\pm 5242}\left(I[k] + K_i\, e[k]\right), \qquad K_i = 1$$

$$r[k] = \operatorname{sat}_{\pm 5242}\left(K_p\, e[k] + I[k+1]\right), \qquad K_p = 210$$

$$\text{step} = 2^{20} + r[k] \qquad\Rightarrow\qquad f_r = f_s\,(1 + r\cdot 2^{-20})$$

All quantities are integers. `LIM = 5242` units is 4,999.3 ppm. $K_p$ is a
shift-add, `err_kp = (e<<<7)+(e<<<6)+(e<<<4)+(e<<<1)` = $210\,e$, so the
controller needs no multiplier. The NCO accumulator is 23 bits wide
(`i2s_clkgen_nco #(.W(23))`). One BCLK half-period passes per accumulator
overflow, so the nominal `step` of $2^{20}$ gives exactly 8 clocks per half
period.

### 2.2 Closed loop and why these gains

In relative units ($K_p = 210\cdot2^{-20} = 2.003\times10^{-4}$ per sample,
$K_i = 2^{-20} = 9.54\times10^{-7}$ per sample per update) and away from
the clamps, the loop with state $x = [e,\ I]^T$ is

$$x[k+1] = \begin{bmatrix} 1 - 120K_p & -120 \\ K_i & 1 \end{bmatrix} x[k] + \begin{bmatrix}120\\0\end{bmatrix}\delta .$$

Its characteristic polynomial is $z^2 - (2-a)z + (1-a+b)$, with
$a = 120K_p = 0.02403$ and $b = 120K_i = 1.144\times10^{-4}$. Since
$a^2/4 - b = 3.0\times10^{-5} > 0$, the two poles are real:

$$z_{1,2} = 1 - \tfrac{a}{2} \pm \sqrt{\tfrac{a^2}{4} - b} = 0.99346,\ 0.98251$$

The equivalent damping ratio is $\zeta = a/(2\sqrt b) = 1.12$, which makes
the loop slightly overdamped. The time constants are
$-T_u/\ln z$ = 0.37 s (slow pole) and 0.14 s (fast pole). The integrator
gives zero steady-state level error for any constant $\delta$, with
$I \to \delta$ in the limit.

Why the ratio $K_p/K_i = 210$: a ratio near 200 places the PI zero so that
the loop is just past critical damping, $\zeta \approx 1.1$. The buffer then
settles without overshoot in the linear region. An underdamped loop would
swing the level by many samples on every packet-loss event, while the cushion
is only three packets. The original 32-bit controller used `KP = 107374` and
`KI = 537` in $2^{-29}$ units: 200 ppm and 1 ppm, a ratio of 200. The
17 Dec 2026 word-length change kept the ratio at 210/1.

Why `EMAX = 16`: a lost packet removes 80 samples at once. Without the clamp,
one loss would put $e \approx -80$ into the integrator and wind the rate
towards the 5,000 ppm limit (see the header comment of `rx_playback.v`). With
the clamp, one loss moves $r$ by at most $16 \cdot 200 = 3{,}200$ ppm for one
update and moves $I$ by 16 units (15 ppm).

Why `START_LEVEL = 360` and `TARGET_AVG = 300`: 300 samples is about three
80-sample packets. A single lost packet still leaves about 120 samples while
`audio_pkt_sink` writes the concealment copy. Starting at 360 gives one
packet of headroom above the set-point while the loop pulls in.

The clamp on $I$ (`clamp(i_sum)`) is the anti-windup. The integrator cannot
grow beyond the same ±5,000 ppm that the output can use. That range is
100 times the ±50 ppm of two typical crystals, and still well inside what
the DAC tolerates.

### 2.3 Quantization of the rate

One rate unit is $2^{-20}$ = 0.954 ppm, or 0.047 Hz at $f_s$. Over one
update period that is $120 \cdot 9.54\times10^{-7} = 1.1\times10^{-4}$
samples of level drift, far below the 1-sample resolution of $\bar L$. So any
limit cycle caused by rate quantization is invisible in the level, and the
integrator settles to within one unit of $\delta$. The NCO quantizes the time
of each BCLK edge to one `clk_sys` tick, which adds up to 20 ns of edge
jitter whenever `step` ≠ $2^{20}$. Its effect on the audio has not been
measured on the boards.

### 2.4 Template items with no counterpart here

There is no LQR ($Q$, $R$), no observer or Kalman filter, no derivative term
or derivative filter coefficient $N$, no ODE integration (`rtol`/`atol`) and
no optimizer (ADMM $\rho$). The controller is PI only. A derivative term
would amplify the 80-sample packet sawtooth that the 120-frame average is
there to remove.

## 3. Architectural decision records

### ADR 1: Event counters in block RAM with one time-shared adder (`hmi_status.v`)

**Context.** The PC dashboard needs eleven 32-bit saturating event counters,
plus a snapshot that the PC reads over JTAG. Built as eleven registers with
eleven 32-bit incrementers and saturation, the block cost 1,203 LEs, about a
fifth of the EP4CE6 (`docs/PERFORMANCE.md`, 15 Dec build).

**Alternatives.**
- (a) Keep the counters in logic and narrow them to 16 bits. That loses
  range: `line_sent` passes 65,535 in 9.2 s at 7,143 lines/s (18 s at the 30 fps rate used until 17 Dec 2026).
- (b) Put the counters in an M9K block with one adder that visits them in
  turn.
- (c) Drop the counters. Rejected, because the dashboard is a kept feature.

**Decision: (b).** `cnt[0:15]` is an M9K block. A 5-bit pending count
`pend[k]` per counter holds events not yet added. The service loop reads one
counter per clock, adds `pend + ev`, saturates at `32'hFFFF_FFFF` and writes
back. A counter waits at most 11 service clocks plus a 15-clock snapshot copy
between visits. At one event per clock that is at most 26 events, which fits
in 5 bits (the comment says `<= 11 + 17`). Since 17 Dec 2026 the snapshot copy
uses the same add step instead of a frozen copy of all pending counts. The
counters in one snapshot can then be up to 11 clocks (220 ns) apart instead
of exact to one clock edge, which saves the 55 registers of `frz`.

**Trade-off.** 1,203 → 526 LEs (d18092d/fa7bfd7 builds), and 526 → 380 LEs
after the 17 Dec changes (no `frz`, and the switches come already
synchronized from `board_io`; build ac0526b), in exchange for one M9K and a
2-clock read pipeline (`rd_addr` combinational, `q` registered).
Saturation is checked once, on the 33-bit `sum`, instead of eleven times.

### ADR 2: Word length of the playback rate control (`rx_playback.v`, `i2s_clkgen_nco.v`)

**Context.** The first version kept `step`, `p_term`, `i_new`, `integ` and
`rate_adj` at 32 bits in $2^{-29}$ units, used 32-bit constant multipliers
(`err * KP`, `err * KI`) and a 32-bit NCO accumulator. It cost 453 LEs
(fa7bfd7 report, before the trim).

**Bit-growth analysis.**
- $|e| \le 16$ needs a 6-bit signed register (`err`).
- $|K_p e| \le 3{,}360$ needs 13 bits (`p_term`).
- $|I| \le 5{,}242$ needs 14 bits plus sign, and so does $|K_p e + I| \le 8{,}602$
  (15-bit `i_new`, `integ`, `rate`, `pi_sum`).
- `step` $= 2^{20} \pm 5{,}242$ needs 22 bits, and the NCO needs one bit more
  for the carry, so 23 bits.
- In $2^{-29}$ units every step was a multiple of $2^9$, so the low 9
  accumulator bits were always zero.

**Alternatives.**
- (a) Keep 32 bits.
- (b) Rescale to $2^{-20}$ units with 15-bit arithmetic and shift-add gains.
- (c) Keep $2^{-29}$ resolution but narrow only the multipliers.

**Decision: (b).** The gains moved by +0.1% ($K_p$) and −4.6% ($K_i$). In
simulation the result tracks like the old one: at +1,000 ppm after 0.6 s it
reads 1,068 ppm versus 1,090 ppm for the old controller
(`tb/audio/tb_playback.v`). 453 → 281 LEs, and the 75 LEs of logic-built
constant multipliers are gone. `rate_adj` keeps its old $2^{-29}$ scale
(`{rate, 9'd0}`), so the port and the testbench's `/536.87` stay valid.

### ADR 3: Latency arithmetic: 22-bit path and one shared multiplier (`perf_monitor.v`)

**Context.** Latency arrives in 32-bit ticks (`udp_ip_rx`:
`latency <= timestamp - r_ts`). The readings are 16-bit microseconds, so the
largest value that can be shown is 65,535 µs = 3,276,100 ticks at
`TICKS_TO_US_MUL = 1311` (`us = ticks * 1311 >> 16`; 1311/65536 = 1/49.99,
a +0.021% bias).

**Word length.**
- `LW = 22` holds $2^{22}-1$ = 4,194,303 ticks = 83.9 ms, which is above
  3,276,100. Samples beyond that are clamped (`lat_c`), and the `over` flag
  makes the average read `16'hFFFF`.
- The sum of 256 samples needs `SW = LW + 8 = 30` bits.
- The conversion product needs `LW + 11 = 33` bits, and its overflow test is
  `p[LW+10:16] > 65535`.

**MAC scheduling.**
- 15 Dec: three conversions (avg, min, max), each in its own multiplier,
  taking 12 nine-bit multiplier elements.
- 17 Dec: one conversion per clock over 3 clocks (`cv` one-hot, `end_*`
  shifted down), giving 4 elements.

The three outputs now change up to 2 clocks apart, once per 256 frames. This
is acceptable for a display that the PC reads milliseconds later.

**Trade-off.** Measured in build ac0526b: 12 → 4 multiplier elements, and
450 → 447 LEs, because the multiplexing is folded into the shift of `end_*`.
In a design that is logic-bound rather than DSP-bound, this matters mainly
for the reported resource figure. The two-stage split (store `end_*`, convert
on the next clock) was kept, so that add, multiply and compare never share one
clock.

### ADR 4: IPv4 header checksum stays sequential (`udp_ip_tx.v`)

**Context.** Only `ip_id` and the four address words vary per packet. The
other header words are `localparam`s in `project_params.vh`.

**Alternatives.**
- (a) Sequential ones'-complement accumulation over 10 words (`ip_checksum.v`,
  11 clocks of `S_PREP` per packet).
- (b) Add the 4 constant words at compile time and the 5 variable words in one
  clock: a 20-bit sum ($7\cdot(2^{16}-1) < 2^{19}$, so no overflow), then two
  end-around folds. After the first fold the value is at most $2^{16}+6$, so
  the second fold cannot carry again.

**Decision: (a).** I built and compiled (b) on 17 Dec 2026 (commit `34755d5`).
It did not pay: `udp_ip_tx` went from 451 to 454 logic cells, and the
`ip_id` → `ip_csum` path became the slowest `clk_sys` path in both
revisions. `clk_sys` Fmax (slow 85 °C) fell from 66.81 to 62.29 MHz in
`av_system` and from 76.93 to 63.84 MHz in `av_core`. Saving 10 clocks
(200 ns) in front of a 25.12 µs frame slot does not buy anything, so I
reverted to (a). The receive side (`udp_ip_rx.v`) also accumulates word by
word as the bytes arrive.

### ADR 5: Clocks, crossings and the SDRAM interface (`constraints/top.sdc`, `sdram_ctrl.v`)

**Context.** The design has five unrelated clock sources: `clk_sys` 50 MHz,
PLL c0/c1/c2/c3 (25, 25, 100 and 100 MHz) and the forwarded link clock
`clk_eth_rx` (about 25 MHz from the other board).

**Decision.**
- Every crossing goes through one of four patterns: `sync_2ff`, the
  Gray-pointer `async_fifo`, the DCFIFO in `mii_tx`, or hold-and-toggle
  (`docs/cdc_and_fifo_usage.md`). The clocks are declared asynchronous groups,
  so no false timing path is analyzed.
- MII data is launched on the rising edge and sampled on the falling edge
  (`mii_rx.v`), giving 20 ns of margin in each direction without a PHY.
- The SDRAM controller is close-page, with burst length 1 and CAS latency 3
  (`CAS_LAT = 3`), and refreshes every `REFRESH_CLKS = 700` clocks (7.0 µs,
  inside the 15.6 µs that 4,096 refreshes per 64 ms require).
- `DRAM_CLK` comes from PLL c3 at `DRAM_CLK_PHASE_PS = -3000`, with a
  multicycle-2 read capture (`set_multicycle_path -setup -end 2`).

**Alternatives.**
- Intel's SDRAM controller IP: no longer shipped as current IP in Quartus 25.1
  (`sdram_ctrl.v` header).
- An open-page controller: higher bandwidth, but the frame store needs only
  about 24 µs per 160-pixel line out of a 140 µs slot
  (`frame_buffer_sdram.v`).

**Trade-off.** Close-page wastes bandwidth that is not needed, in exchange
for a simple state machine (144 LEs). The worst setup slack of the whole
design is on these pins (+1.065 ns at slow 85C, `docs/PERFORMANCE.md`), and
the −3,000 ps phase still has to be confirmed with `sdram_test` on the board.

### ADR 6: Cut-through start in `mii_tx` (`mii_tx.v`)

**Context.** Until 17 Dec 2026, `mii_tx` started a frame only once its last
byte (eop) was in the transmit FIFO (store and forward). Writing the 302
bytes at one byte per `clk_sys` clock takes about 6 µs, and that wait was
part of every line's latency: 31 µs in `tb_top_loopback`, of which 24.2 µs
is the frame on the cable.

**Alternatives.**
- (a) Keep store and forward.
- (b) Start once a fixed number of bytes is in the FIFO. That needs the
  DCFIFO's `rdusedw` count and a comparator.
- (c) Start as soon as the FIFO is not empty. Frames are written back to
  back, so when `mii_tx` is idle the FIFO head is always a sop byte.

**Decision: (c).** The writer is far faster than the cable. `udp_ip_tx` and
`mac_tx` give one byte per `clk_sys` clock (50 MB/s) with no pause inside a
frame, and the cable takes one byte every 80 ns (12.5 MB/s). By the time the
sop toggle has crossed `sync_2ff` and the FIFO shows not empty, several bytes
are already stored, and the lead grows by about 3 bytes for every byte sent.
The DCFIFO's own synchronized `rdempty` flag is all the start needs, so the
eop toggle, its `sync_2ff` and the 5-bit "frames waiting" counter are gone:
the change removes logic instead of adding it.

**Verification.** In simulation `mii_tx` stops the run with a FAIL line if the
FIFO is empty while it sends a frame, or if a frame starts on a byte that is
not a sop. No testbench hit it, including
`tb_top_loopback_overload` (a line every 1,250 clocks, the cable full) and
`tb_top_two_boards`. Loopback latency went from 31 µs to 25 µs
(`tb_top_loopback`) and 24 µs (`tb_top_loopback_sdram`).

**Trade-off.** The rule "a frame starts only when its end is in the FIFO"
(`REVIEW.md` section 2) no longer holds. If a future change makes the sender
pause inside a frame for longer than the bytes it is ahead, the cable would
carry a broken frame, which the receiver drops on its FCS. The simulation
check above catches such a change.

### ADR 7: Frame rate locked to the VGA refresh (`project_params.vh`)

**Context.** The sender made 30 frames/s (`LINE_PERIOD_CLKS` = 13,889), while
VGA refreshes at 59.52 Hz, so every picture was shown twice. The link was
10.6% busy.

**Decision.** `LINE_PERIOD_CLKS` = 7,000. One VGA frame is 800 × 525 pixel
clocks at 25 MHz = 16.8 ms = 840,000 `clk_sys` clocks = 120 × 7,000, so the
sender makes exactly 59.52 frames/s, one per refresh. Only a constant changes;
the line counter needs fewer bits. Video then uses 7,142.9 lines/s × 314 byte
times × 8 = 17.9 Mbps of the cable, and 19.5% with audio. A frame (25.1 µs)
still leaves most of each 140 µs slot free, so an audio packet never makes a
line late. The SDRAM frame store needs 1.14 M writes and 1.14 M reads per
second, 32% of its close-page capacity (`REVIEW.md` section 4). The two boards
have their own crystals, so the receiver's triple buffer still drops or repeats
a frame now and then (about once every 170 s at 100 ppm).

A side effect: the preview of the own source (`preview.v`) already stepped
once per VGA frame, so it now moves at the same speed as the sent video. The
moving square moves twice as fast as before (2 pixels per frame at 59.52
frames/s).

### ADR 8: Key debounce on a shared 1 ms tick (`board_io.v`)

**Context.** The 30 logic elements (0.9%) that the 59.52 fps build added to
the core-only revision (3,241 to 3,271) came from how the fitter packed
cells, not from new logic (2,779 to 2,783 combinational functions). Eyad's
rule is that a performance change must not raise resource use, so the
margin had to come from real logic, not from fitter settings, which move the
count by tens of LEs from build to build either way. `board_io` gave each of
its four key nets a 20-bit clock counter (20 ms at 50 MHz) and KEY4 a 26-bit
long-press counter (1 s): 106 counter bits for four buttons.

**Alternatives.**
- (a) Keep the clock counters.
- (b) One 16-bit prescaler makes a 1 ms tick, each net counts ticks in a
  5-bit counter, and the long press counts ticks in 10 bits: 51 counter bits.
- (c) Fitter settings or seeds. Rejected: they do not change the logic, and
  the next unrelated edit can undo the gain.

**Decision: (b).** Debounce becomes "stable for 21 ticks", so a level stable
for less than 20 ms is never taken and one stable for 21 ms or more always
is; the long press takes 0.999 to 1 s. Both are well inside what a person can
notice. `tb_board_io` checks the two bounds at every phase of the tick.

**Trade-off.** Debounce time is now known to within one tick (1 ms) instead of
one clock. The keys and DIP switches are the only inputs that use it.

## 4. Edge cases and verification

| Failure mode | Where it could happen | How the design prevents it | Test that checks it |
| --- | --- | --- | --- |
| Integrator windup | `rx_playback` after packet loss or a large $\delta$ | error clamp `EMAX`, integrator and output clamp `LIM` | `tb_playback` at +1,000, +3,000 and −3,000 ppm (`DRIFT_PPM`), checking order, no underrun, $\bar L$ in 270..330 and the rate within 100 ppm + 15% of $\delta$ |
| Counter wrap-around | `hmi_status` counters | 33-bit sum, saturate at `32'hFFFF_FFFF` | `tb_hmi_status` part 5 (saturation with held and new events) |
| Lost or double-counted events | `hmi_status` pending counts and snapshot | 5-bit `pend` bound (ADR 1); the copy uses the same add-and-clear step | `tb_hmi_status` part 6 (event at every offset −3..+20 around a snapshot) and part 10 (random soak, 30 snapshots, exact reference counts) |
| Overflow of the latency conversion | `perf_monitor` | 22-bit clamp, `over` flag, conversion saturates at 65,535 | `tb_perf_monitor`: 254 × 3,000,000 + 4,194,303 + `0xFFFFFFFF` → avg 65535; all 256 samples at 3,276,000 → 65533 |
| Ones'-complement carry | IPv4 checksum, transmit and receive | sequential end-around carry (ADR 4); receive accepts the sum `16'hFFFF` | `tb_udp_ip_tx` (bytes checked against `scripts/ref_model.py`), `tb_udp_ip_rx`, `tb_rx_stress` (wrong-checksum cases) |
| BCD conversion error | `bin2bcd16` (sequential, 17 clocks) | exhaustive check | `tb_bin2bcd16`, all 65,536 inputs |
| Metastability or pointer corruption | `async_fifo`, `mii_rx` link clock that can stop | Gray pointers, `sync_2ff`, `rd_rst` held while `wr_rst` is asserted | `tb_async_fifo_stress`; `tb_rx_stress` part 3 (failed on the old code, bug 1 in `docs/STRESS_TESTS.md`) |
| Damaged frames reaching the screen | `mac_rx`, `udp_ip_rx` | store-and-forward: commit only on `frame_good` and a passing IP/UDP check | `tb_rx_stress`: 1,500 frames with 17 kinds of damage, outcomes compared with a software model; seeds 2–6 add 10,000 more (`docs/STRESS_TESTS.md`) |
| Tearing | triple frame buffer | FILL / READY / SHOW roles, switch in vertical blanking | `tb_fb_stress` (39 pictures, each a single colour) |
| Sender falling behind | `line_scheduler`, `link_arbiter` | `late` pulse, the line is skipped, the picture stays correct | `tb_top_loopback_overload` (failed on the old code, bug 2) |
| Transmit FIFO running dry mid-frame | `mii_tx` (cut-through start, ADR 6) | the writer gives 50 MB/s against the cable's 12.5 MB/s and never pauses inside a frame | a simulation-only check in `mii_tx` stops any run with a FAIL line on an underrun or a start on a non-sop byte; no run hits it, including `tb_top_loopback_overload` and `tb_top_two_boards` |
| Key bounce taken as presses | `board_io` (1 ms tick debounce, ADR 8) | a level must stay for 21 ticks before it is taken | `tb_board_io` parts 4 and 5: glitches, 20 bouncy presses, and both debounce bounds at every phase of the tick |
| Audio packet loss | `audio_pkt_sink` | gaps of 1–2 packets filled with the neighbouring packet; a backwards jump is a restart | `tb_audio_pkt_sink` (1/2/5 missing, broken, wrap, reset, overflow), `tb_audio_link` |

All tests run with `bash scripts/run_all_tests.sh`, which also runs
`scripts/run_audio_tests.sh`. The repository has no word-length sweep script
and no plots. The word-length choices above rest on the bit-growth bounds in
ADR 2 and ADR 3 and on the pass/fail tests in this table, not on a sweep.
Resource and timing results for each decision are in `docs/PERFORMANCE.md`
(full design) and `docs/CORE_BUILD.md` (core-only build).
