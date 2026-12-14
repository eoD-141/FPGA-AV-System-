# ============================================================================
# hmi_bridge.tcl  --  Talks to one RZ-EasyFPGA A2.2 board (Cyclone IV E
#                     EP4CE6) through its USB-Blaster, for the PC dashboard
#                     (hmi_app.py). Runs inside Quartus:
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
#   INFO        -> OK <instance index> 24 480 <hardware>|<device>
#   R           -> OK <the 480-bit snapshot, hex, MSB first>
#   S           -> OK <the 24 control source bits, hex, MSB first>
#   W <hex>     -> OK              (writes the 24 control source bits)
#
# Paging (rtl/hmi_status.v): the board's probe is only 36 bits, {page echo,
# word}, and source bits [27:24] select the page. R reads the 15 words one
# page at a time (writing the page, then reading until the echo matches)
# and returns them as one 480-bit value, word n at bits 32n+31..32n, so
# hmi_app.py sees exactly the layout of the 480-bit DE10-Lite build. W and
# S keep the page bits out of the app's view.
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
set PAGES 15
set CTRL 0          ;# the 24 control bits last written by the app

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
    foreach d $devs { if {[string first "EP4CE6" $d] >= 0} { return $d } }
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

proc write_src {page} {
    global IDX CTRL
    write_source_data -instance_index $IDX -value [format %07X [expr {($page << 24) | $CTRL}]] -value_in_hex
}

# Read the whole snapshot, page by page. The page change crosses into the
# board's clock through two flip-flops and a RAM read (a few clocks); one
# JTAG round trip takes milliseconds, so the first read normally matches.
proc read_all {} {
    global IDX PAGES CTRL
    set words {}
    for {set p 0} {$p < $PAGES} {incr p} {
        write_src $p
        set ok 0
        for {set try 0} {$try < 5} {incr try} {
            set v [read_probe_data -instance_index $IDX -value_in_hex]
            scan [string range [format %09s $v] 0 0] %x echo
            if {$echo == $p} { set ok 1; break }
        }
        if {!$ok} { error "page $p did not arrive (echo $echo)" }
        lappend words [string range [format %09s $v] 1 8]
    }
    write_src 0
    # Word 14 first (MSB first), word 0 last
    set out ""
    for {set p [expr {$PAGES - 1}]} {$p >= 0} {incr p -1} { append out [lindex $words $p] }
    return $out
}

# One request. On a JTAG failure the board is reopened once (for example
# after it was reprogrammed) and the request is tried again.
proc handle {line} {
    global HW DEV INST IDX CTRL
    set cmd [lindex $line 0]
    for {set attempt 0} {$attempt < 2} {incr attempt} {
        if {[catch {
            switch -- $cmd {
                INFO { set r "OK [lindex $INST 0] 24 480 $HW|$DEV" }
                R    { set r "OK [read_all]" }
                S    {
                    set v [read_source_data -instance_index $IDX -value_in_hex]
                    scan $v %x full
                    set CTRL [expr {$full & 0xFFFFFF}]
                    set r "OK [format %06X $CTRL]"
                }
                W    {
                    set v [lindex $line 1]
                    if {![regexp {^[0-9A-Fa-f]{1,6}$} $v]} { error "bad value '$v'" }
                    scan $v %x CTRL
                    write_src 0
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
