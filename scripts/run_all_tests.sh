#!/usr/bin/env bash
# ============================================================================
# run_all_tests.sh  --  Builds every test vector and runs every testbench with
#                       Icarus Verilog (12 or newer). Run from anywhere:
#                           bash scripts/run_all_tests.sh          (all)
#                           bash scripts/run_all_tests.sh quick    (skip the 1-3 min system tests)
#                       Then runs scripts/run_audio_tests.sh (same quick option).
#                       Testbenches run in parallel, one per CPU core (set JOBS=n
#                       to change that, JOBS=1 to run them one by one).
# Prints one PASS/FAIL line per testbench and a summary. Work files go to sim/.
# Needs: iverilog, python3, Pillow (for the image ROM and the PNG check).
# ============================================================================
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIM="$ROOT/sim"
mkdir -p "$SIM"
cd "$SIM"

python3 "$ROOT/scripts/make_test_frame.py" --out test_frame.hex > /dev/null
python3 "$ROOT/scripts/ref_model.py" vectors --out-dir . > /dev/null
python3 "$ROOT/scripts/png_to_mif.py" --demo --mif image_rom.mif --hex image_rom.hex > /dev/null
python3 "$ROOT/scripts/stress_gen.py" --frames 1500 --seed 1 --out-dir . > /dev/null

R="$ROOT/rtl"
IV="iverilog -g2005 -DSIMULATION -I $R"
CDC="$R/async_fifo.v $R/sync_2ff.v $R/reset_sync.v"
RX="$R/mii_rx.v $R/mac_rx.v"
AUD="$R/audio/*.v"                       # audio blocks used by top.v (not board_tests/)
TX="$R/udp_ip_tx.v $R/ip_checksum.v $R/mac_tx.v $R/crc32.v $R/error_injector.v $R/mii_tx.v $R/ip/tx_dcfifo.v $R/ip/ddr_clk_out.v"

declare -a NAMES CMDS
add() { NAMES+=("$1"); CMDS+=("$2"); }
add tb_sync_2ff          "$IV -o tb_sync_2ff.vvp $ROOT/tb/tb_sync_2ff.v $CDC"
add tb_async_fifo        "$IV -o tb_async_fifo.vvp $ROOT/tb/tb_async_fifo.v $R/async_fifo.v"
add tb_async_fifo_stress "$IV -o tb_async_fifo_stress.vvp $ROOT/tb/tb_async_fifo_stress.v $R/async_fifo.v $R/reset_sync.v"
add tb_rx_path           "$IV -o tb_rx_path.vvp $ROOT/tb/tb_rx_path.v $RX $CDC"
add tb_rx_test_top       "$IV -o tb_rx_test_top.vvp $ROOT/tb/tb_rx_test_top.v $R/test/frame_blaster.v $R/test/rx_test_top.v $RX $CDC"
add tb_crc32             "$IV -o tb_crc32.vvp $ROOT/tb/tb_crc32.v $R/crc32.v"
add tb_ip_checksum       "$IV -o tb_ip_checksum.vvp $ROOT/tb/tb_ip_checksum.v $R/ip_checksum.v"
add tb_udp_ip_tx         "$IV -o tb_udp_ip_tx.vvp $ROOT/tb/tb_udp_ip_tx.v $R/udp_ip_tx.v $R/ip_checksum.v"
add tb_mac_tx            "$IV -o tb_mac_tx.vvp $ROOT/tb/tb_mac_tx.v $R/mac_tx.v $R/crc32.v"
add tb_error_injector    "$IV -o tb_error_injector.vvp $ROOT/tb/tb_error_injector.v $R/error_injector.v"
add tb_tx_link           "$IV -o tb_tx_link.vvp $ROOT/tb/tb_tx_link.v $TX $RX $CDC"
add tb_udp_ip_rx         "$IV -o tb_udp_ip_rx.vvp $ROOT/tb/tb_udp_ip_rx.v $R/udp_ip_rx.v"
add tb_line_scheduler    "$IV -o tb_line_scheduler.vvp $ROOT/tb/tb_line_scheduler.v $R/line_scheduler.v"
add tb_video_source      "$IV -o tb_video_source.vvp $ROOT/tb/tb_video_source.v $R/video_source.v $R/image_rom.v"
add tb_vga_timing        "$IV -o tb_vga_timing.vvp $ROOT/tb/tb_vga_timing.v $R/vga_timing.v"
add tb_preview           "$IV -o tb_preview.vvp $ROOT/tb/tb_preview.v $R/preview.v $R/vga_timing.v $R/video_source.v $R/image_rom.v"
add tb_perf_monitor      "$IV -o tb_perf_monitor.vvp $ROOT/tb/tb_perf_monitor.v $R/perf_monitor.v"
add tb_bin2bcd16       "$IV -o tb_bin2bcd16.vvp $ROOT/tb/tb_bin2bcd16.v $R/bin2bcd16.v"
add tb_stats_display     "$IV -o tb_stats_display.vvp $ROOT/tb/tb_stats_display.v $R/stats_display.v $R/bin2bcd16.v"
add tb_hmi_status       "$IV -o tb_hmi_status.vvp $ROOT/tb/tb_hmi_status.v $R/hmi_status.v $R/sync_2ff.v"
add tb_sdram_frame_store "$IV -o tb_sdram_frame_store.vvp $ROOT/tb/tb_sdram_frame_store.v $ROOT/tb/avalon_mem_model.v $R/sdram_frame_store.v $R/sdram_mem_test.v $CDC"
add tb_sdram_ctrl       "$IV -o tb_sdram_ctrl.vvp $ROOT/tb/tb_sdram_ctrl.v $ROOT/tb/sdram_model.v $R/sdram_ctrl.v $R/sdram_mem_test.v"
add tb_rx_stress        "$IV -o tb_rx_stress.vvp $ROOT/tb/tb_rx_stress.v $RX $R/udp_ip_rx.v $CDC"
add tb_vga_dither       "$IV -o tb_vga_dither.vvp $ROOT/tb/tb_vga_dither.v $R/vga_dither.v"
add tb_seg7_mux         "$IV -o tb_seg7_mux.vvp $ROOT/tb/tb_seg7_mux.v $R/seg7_mux.v"
add tb_board_io         "$IV -o tb_board_io.vvp $ROOT/tb/tb_board_io.v $R/board_io.v $R/sync_2ff.v"
add hmi_app_tests       "python3 -m unittest discover -s $ROOT/hmi/test"
add script_tests        "python3 -m unittest discover -s $ROOT/scripts/test"
if [ "${1:-}" != "quick" ]; then
add tb_frame_buffer_rx   "$IV -o tb_frame_buffer_rx.vvp $ROOT/tb/tb_frame_buffer_rx.v $R/frame_buffer_rx.v $R/vga_timing.v $R/dpram_2clk.v $R/sync_2ff.v $R/reset_sync.v"
add tb_top_loopback      "$IV -DSIM_FAST_LINES -o tb_top_loopback.vvp $ROOT/tb/tb_top_loopback.v $R/*.v $R/ip/*.v $AUD"
add tb_top_loopback_sdram "$IV -DSIM_LINE_CLKS=3000 -DTB_SDRAM -o tb_top_loopback_sdram.vvp $ROOT/tb/tb_top_loopback.v $ROOT/tb/sdram_model.v $R/*.v $R/ip/*.v $AUD"
# Overload: a line slot (1 250 clocks) shorter than one frame on the cable (1 258):
# lines must be skipped (sender late), never sent with the wrong pixels.
add tb_top_loopback_overload "$IV -DSIM_LINE_CLKS=1250 -DTB_OVERLOAD -o tb_top_loopback_overload.vvp $ROOT/tb/tb_top_loopback.v $R/*.v $R/ip/*.v $AUD"
# Two whole boards cross-wired (crystals 100 ppm apart): video both ways, audio
# A -> B on the pins, cable pull and replug, a receive-clock glitch.
add tb_top_two_boards    "$IV -DSIM_FAST_LINES -o tb_top_two_boards.vvp $ROOT/tb/tb_top_two_boards.v $R/*.v $R/ip/*.v $AUD"
add tb_fb_stress         "$IV -o tb_fb_stress.vvp $ROOT/tb/tb_fb_stress.v $R/frame_buffer_rx.v $R/vga_timing.v $R/dpram_2clk.v $R/sync_2ff.v $R/reset_sync.v"
fi

# One testbench: compile, run, write its PASS/FAIL line(s) to <name>.result
run_one() {
    local n="$1" cmd="$2" line
    if [ "${n%_tests}" != "$n" ]; then          # Python unittest suites (hmi_app_tests, script_tests)
        if eval "$cmd" > "$n.log" 2>&1; then line="$n: $(grep -E '^Ran ' "$n.log") -> PASS"
        else line="$n: $(tail -1 "$n.log") -> FAIL (see sim/$n.log)"; fi
        echo "$line" > "$n.result"; return
    fi
    if ! eval "$cmd" > "$n.compile.log" 2>&1; then
        echo "$n: COMPILE ERROR (see sim/$n.compile.log)" > "$n.result"; return
    fi
    line=$(vvp -n "$n.vvp" 2>&1 | tee "$n.log" | grep -E "PASS|FAIL" | tail -1)
    echo "${line:-$n: no PASS/FAIL line -> FAIL}" > "$n.result"
    if [ "$n" = tb_video_source ]; then
        python3 "$ROOT/scripts/frames_to_png.py" --dir . | tail -1 >> "$n.result"
    fi
}

JOBS="${JOBS:-$(nproc 2>/dev/null || echo 2)}"
# Longest first, so the slow system tests do not end up last
order=()
for i in "${!NAMES[@]}"; do case "${NAMES[$i]}" in tb_top_loopback*|tb_fb_stress|tb_rx_stress) order+=("$i");; esac; done
for i in "${!NAMES[@]}"; do case "${NAMES[$i]}" in tb_top_loopback*|tb_fb_stress|tb_rx_stress) ;; *) order+=("$i");; esac; done
running=0
for i in "${order[@]}"; do
    rm -f "${NAMES[$i]}.result"
    run_one "${NAMES[$i]}" "${CMDS[$i]}" &
    running=$((running+1))
    if [ "$running" -ge "$JOBS" ]; then wait -n; running=$((running-1)); fi
done
wait

pass=0; fail=0
for i in "${!NAMES[@]}"; do
    n="${NAMES[$i]}"
    while IFS= read -r line; do
        echo "$line"
        if [[ "$line" == *"-> PASS"* ]]; then pass=$((pass+1)); else fail=$((fail+1)); fi
    done < <(cat "$n.result" 2>/dev/null || echo "$n: did not run -> FAIL")
done
echo "=== $pass passed, $fail failed ==="

echo "--- audio tests (scripts/run_audio_tests.sh) ---"
bash "$ROOT/scripts/run_audio_tests.sh" "${1:-}"; aud=$?
[ "$fail" -eq 0 ] && [ "$aud" -eq 0 ]
