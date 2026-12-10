# mock_quartus.tcl -- stand-ins for the Quartus ISSP commands, to test
# hmi_bridge.tcl with a plain tclsh (no Quartus, no board):
#   tclsh hmi/test/mock_quartus.tcl 2600 hmi
#   python hmi/hmi_app.py --bridge 127.0.0.1:2600
set quartus(args) [list serve [lindex $argv 0] "USB-1"]
set SRC 0
set SEQ 0
set FAIL_ONCE 0
proc get_hardware_names {} { return {"USB-Blaster [USB-0]" "USB-Blaster [USB-1]"} }
proc get_device_names {args} { return {"@1: 10M50DA(.|ES)/10M50DC (0x031050DD)"} }
proc get_insystem_source_probe_instance_info {args} { return {{0 8 8 OTHR} {1 24 480 HMI0}} }
proc start_insystem_source_probe {args} { puts "mock: start $args" }
proc end_insystem_source_probe {} { puts "mock: end" }
proc write_source_data {args} {
    global SRC SEQ
    array set a [lrange $args 0 3]
    if {$a(-instance_index) != 1} { error "wrong index" }
    set new [expr 0x$a(-value)]
    if {(($new ^ $SRC) >> 22) & 1} { incr SEQ }
    set SRC $new
}
proc read_source_data {args} { global SRC; return [format %06X $SRC] }
proc read_probe_data {args} {
    global SEQ SRC FAIL_ONCE
    if {$FAIL_ONCE} { set FAIL_ONCE 0; error "JTAG chain broken" }
    # w0: seq, version 1, flags 0111; w2 good = 1234; w14 sw_used = SRC low 10 bits
    set w0 [expr {($SEQ & 0xFF) | (1 << 8) | (7 << 12) | (42 << 16)}]
    set v [expr {$w0 | (1234 << 64) | (90 << 384) | (31 << 400) | (($SRC & 0x3FF) << 448)}]
    return [format %llX $v]
}
source [file join [lindex $argv 1] hmi_bridge.tcl]
