# ============================================================================
# hmi_bridge.tcl  --  Talks to one DE10-Lite through its USB-Blaster, for the
#                     PC dashboard (hmi_app.py). Runs inside Quartus:
#
#   quartus_stp -t hmi_bridge.tcl list
#       prints one line per JTAG cable:  CABLE <hardware name>
#   quartus_stp -t hmi_bridge.tcl serve <port> [<cable text>]
#       opens the cable whose name contains <cable text> (default: the first),
#       finds the In-System Sources and Probes instance named HMI0 (see
#       rtl/ip/hmi_jtag.v) and serves it on 127.0.0.1:<port>.
#
# hmi_app.py starts these by itself; you only run them by hand to debug.
#
# Line protocol on the socket (one request per line, one answer per line):
#   INFO        -> OK <instance index> <source bits> <probe bits> <hardware>|<device>
#   R           -> OK <probe value, hex, MSB first>
#   S           -> OK <source value, hex, MSB first> (what the PC last wrote)
#   W <hex>     -> OK              (writes the 24 source bits, hex MSB first)
#   anything that fails -> ERR <message>
# Only connections from this PC are accepted (127.0.0.1).
#
# Quartus commands used (package ::quartus::insystem_source_probe, loaded by
# default in quartus_stp): get_hardware_names, get_device_names,
# get_insystem_source_probe_instance_info, start_insystem_source_probe,
# read_probe_data, read_source_data, write_source_data (all -value_in_hex),
# end_insystem_source_probe.
# ============================================================================

set HMI_NAME "HMI0"

proc log {msg} { puts "hmi_bridge: $msg"; flush stdout }

proc find_cable {want} {
    set names [get_hardware_names]
    if {[llength $names] == 0} { error "no JTAG cable found (is the USB-Blaster plugged in?)" }
    foreach hw $names {
        if {$want eq "" || [string first $want $hw] >= 0} { return $hw }
    }
    error "no cable matching '$want' (cables: [join $names {, }])"
}

proc find_device {hw} {
    set devs [get_device_names -hardware_name $hw]
    foreach d $devs { if {[string first "10M50" $d] >= 0} { return $d } }
    if {[llength $devs] == 0} { error "no device on $hw" }
    return [lindex $devs 0]
}

proc find_instance {hw dev} {
    global HMI_NAME
    set info [get_insystem_source_probe_instance_info -hardware_name $hw -device_name $dev]
    foreach inst $info {
        if {[lindex $inst 3] eq $HMI_NAME} { return $inst }
    }
    error "no '$HMI_NAME' instance on $dev (program the board with the HMI build first)"
}

proc open_board {} {
    global HW DEV INST IDX
    set DEV  [find_device $HW]
    set INST [find_instance $HW $DEV]
    set IDX  [lindex $INST 0]
    start_insystem_source_probe -hardware_name $HW -device_name $DEV
    log "open: $HW | $DEV | instance $INST"
}

proc close_board {} {
    catch {end_insystem_source_probe}
}

# One request. On a JTAG failure the board is reopened once (for example
# after it was reprogrammed) and the request is tried again.
proc handle {line} {
    global HW DEV INST IDX
    set cmd [lindex $line 0]
    for {set attempt 0} {$attempt < 2} {incr attempt} {
        if {[catch {
            switch -- $cmd {
                INFO { set r "OK [lindex $INST 0] [lindex $INST 1] [lindex $INST 2] $HW|$DEV" }
                R    { set r "OK [read_probe_data -instance_index $IDX -value_in_hex]" }
                S    { set r "OK [read_source_data -instance_index $IDX -value_in_hex]" }
                W    {
                    set v [lindex $line 1]
                    if {![regexp {^[0-9A-Fa-f]{1,6}$} $v]} { error "bad value '$v'" }
                    write_source_data -instance_index $IDX -value $v -value_in_hex
                    set r "OK"
                }
                default { set r "ERR unknown command '$cmd'" }
            }
        } msg]} {
            if {$attempt == 0 && $cmd ne "INFO"} {
                log "JTAG error ($msg), reopening"
                close_board
                if {[catch {open_board} msg2]} { return "ERR $msg2" }
                continue
            }
            return "ERR $msg"
        }
        return $r
    }
}

proc on_read {chan} {
    if {[catch {gets $chan line} n] || $n < 0} {
        if {[eof $chan]} { catch {close $chan} }
        return
    }
    set line [string trim $line]
    if {$line eq ""} return
    puts $chan [handle $line]
    flush $chan
}

proc on_connect {chan addr port} {
    if {$addr ne "127.0.0.1"} { close $chan; return }
    fconfigure $chan -buffering line -translation lf
    fileevent $chan readable [list on_read $chan]
}

# ---- main ----
set mode [lindex $quartus(args) 0]
if {$mode eq "list"} {
    foreach hw [get_hardware_names] { puts "CABLE $hw" }
    exit 0
} elseif {$mode eq "serve"} {
    set port [lindex $quartus(args) 1]
    set HW   [find_cable [lindex $quartus(args) 2]]
    open_board
    socket -server on_connect -myaddr 127.0.0.1 $port
    log "listening on 127.0.0.1:$port"
    vwait forever
} else {
    puts "usage: quartus_stp -t hmi_bridge.tcl list | serve <port> \[<cable text>\]"
    exit 1
}
