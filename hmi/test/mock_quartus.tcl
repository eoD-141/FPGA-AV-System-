# mock_quartus.tcl -- stand-ins for the Quartus ISSP commands, to test
# hmi_bridge.tcl with a plain tclsh (no Quartus, no board). Models the paged
# probe of rtl/hmi_status.v: source bits [27:24] select the page, the probe
# is {page echo [35:32], word [31:0]}; the page echo lags one read behind a
# page change once in a while (LAG), as a slow clock crossing would.
#   tclsh hmi/test/mock_quartus.tcl 2600 hmi
#   python hmi/hmi_app.py --bridge 127.0.0.1:2600
set quartus(args) [list serve [lindex $argv 0] "USB-1"]
set SRC 0
set SEQ 0
set FAIL_ONCE 0
proc get_hardware_names {} { return {"USB-Blaster [USB-0]" "USB-Blaster [USB-1]"} }
proc get_device_names {args} { return {"@1: EP4CE6 (0x020F10DD)"} }
proc get_insystem_source_probe_instance_info {args} { return {{0 8 8 OTHR} {1 28 36 HMI0}} }
set LAG 0
set SHOWN 0
proc start_insystem_source_probe {args} { puts "mock: start $args" }
proc end_insystem_source_probe {} { puts "mock: end" }
proc write_source_data {args} {
    global SRC SEQ
    array set a [lrange $args 0 3]
    if {$a(-instance_index) != 1} { error "wrong index" }
    set new [expr 0x$a(-value)]
    if {$new >> 28} { error "source value wider than 28 bits" }
    if {(($new ^ $SRC) >> 22) & 1} { incr SEQ }
    set SRC $new
}
proc read_source_data {args} { global SRC; return [format %07X $SRC] }
proc word {n} {
    global SEQ SRC
    # w0: seq, version 2, flags 0111; w2 good = 1234; w12 tput 90 / lat 31;
    # w14 sw_used = control bits 9..0
    switch -- $n {
        0  { return [expr {($SEQ & 0xFF) | (2 << 8) | (7 << 12) | (42 << 16)}] }
        2  { return 1234 }
        12 { return [expr {90 | (31 << 16)}] }
        14 { return [expr {$SRC & 0x3FF}] }
        default { return 0 }
    }
}
proc read_probe_data {args} {
    global SRC FAIL_ONCE LAG SHOWN
    if {$FAIL_ONCE} { set FAIL_ONCE 0; error "JTAG chain broken" }
    set page [expr {($SRC >> 24) & 0xF}]
    # Every third page change shows the old page once, as a slow crossing
    if {$page != $SHOWN} {
        incr LAG
        if {$LAG % 3 == 0} { set p $SHOWN; set SHOWN $page } else { set p $page; set SHOWN $page }
    } else { set p $page }
    return [format %X%08X $p [word $p]]
}
source [file join [lindex $argv 1] hmi_bridge.tcl]
