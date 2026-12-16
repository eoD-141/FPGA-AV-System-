#!/usr/bin/env bash
# Runs every audio test with Icarus Verilog. From the repository root:
#     bash scripts/run_audio_tests.sh          # all tests
#     bash scripts/run_audio_tests.sh quick    # skips tb_audio_link (about 4 min per scenario)
# Each test prints one PASS or FAIL line. tb_audio_link needs the video
# link modules in rtl/ (udp_ip_tx.v ... udp_ip_rx.v, link_arbiter.v).
# scripts/run_all_tests.sh runs this script after the video tests.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/sim/audio"; mkdir -p "$OUT"; cd "$OUT"
A="$ROOT/rtl/audio"; B="$A/board_tests"; T="$ROOT/tb/audio"; R="$ROOT/rtl"
AUDIO="$A/sync_fifo.v $A/i2s_clkgen.v $A/i2s_rx.v $A/audio_pkt_source.v $A/audio_tx.v \
       $A/audio_pkt_sink.v $A/rx_playback.v $A/i2s_clkgen_nco.v $A/i2s_tx.v $A/audio_rx.v"
pass=0; fail=0

run() {   # name, compile command
    if eval "$2" > "$1.log" 2>&1 && line=$(vvp -n "$1.vvp" 2>&1 | grep -E "PASS|FAIL" | tail -1); then :; else line=""; fi
    [ -z "$line" ] && line="FAIL: $1 did not compile or run (see sim/audio/$1.log)"
    echo "$1: $line"
    case "$line" in PASS*) pass=$((pass+1));; *) fail=$((fail+1));; esac
}

IV="iverilog -g2005"
run tb_sync_fifo        "$IV -o tb_sync_fifo.vvp $T/tb_sync_fifo.v $A/sync_fifo.v"
run tb_i2s_clkgen       "$IV -o tb_i2s_clkgen.vvp $T/tb_i2s_clkgen.v $A/i2s_clkgen.v"
run tb_i2s_rx           "$IV -o tb_i2s_rx.vvp $T/tb_i2s_rx.v $A/i2s_clkgen.v $A/i2s_rx.v"
run tb_i2s_tx           "$IV -o tb_i2s_tx.vvp $T/tb_i2s_tx.v $A/i2s_clkgen.v $A/i2s_tx.v"
run tb_playback         "$IV -o tb_playback.vvp $T/tb_playback.v $AUDIO"
run tb_playback_fast    "$IV -P tb_playback.DRIFT_PPM=3000 -o tb_playback_fast.vvp $T/tb_playback.v $AUDIO"
run tb_playback_slow    "$IV -P tb_playback.DRIFT_PPM=-3000 -o tb_playback_slow.vvp $T/tb_playback.v $AUDIO"
run tb_mic_test         "$IV -o tb_mic_test.vvp $T/tb_mic_test.v $B/mic_test_top.v $B/reset_sync_n.v $AUDIO"
run tb_dac_test         "$IV -o tb_dac_test.vvp $T/tb_dac_test.v $B/dac_test_top.v $B/reset_sync_n.v $AUDIO"
run tb_audio_pkt_source "$IV -o tb_audio_pkt_source.vvp $T/tb_audio_pkt_source.v $A/sync_fifo.v $A/audio_pkt_source.v"
run tb_audio_pkt_sink   "$IV -o tb_audio_pkt_sink.vvp $T/tb_audio_pkt_sink.v $A/audio_pkt_sink.v"
run tb_audio_loop       "$IV -o tb_audio_loop.vvp $T/tb_audio_loop.v $B/audio_loop_top.v $B/reset_sync_n.v $AUDIO"

if [ "${1:-}" = "quick" ]; then
    echo "tb_audio_link: skipped (quick)"
elif [ ! -f "$R/udp_ip_tx.v" ]; then
    echo "tb_audio_link: skipped (the video link modules are not in rtl/ yet)"
else
    LINK="$R/reset_sync.v $R/sync_2ff.v $R/async_fifo.v $R/udp_ip_tx.v $R/ip_checksum.v $R/mac_tx.v \
          $R/crc32.v $R/mii_tx.v $R/ip/tx_dcfifo.v $R/ip/ddr_clk_out.v $R/mii_rx.v $R/mac_rx.v $R/udp_ip_rx.v $R/link_arbiter.v"
    for s in 0 1; do
        run tb_audio_link_$s "$IV -DSIMULATION -I $R -o tb_audio_link_$s.vvp -Ptb_audio_link.SCENARIO=$s $T/tb_audio_link.v $AUDIO $LINK"
    done
fi
echo "=== $pass passed, $fail failed ==="
[ "$fail" -eq 0 ]
