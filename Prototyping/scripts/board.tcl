if {$argc ni {5 6}} {
    error "Usage: board.tcl BUILD_DIRECTORY BUILD_ID_HEX HISTORICAL REPEAT_COUNT OUTPUT_DIRECTORY ?p0|visibility?"
}
lassign $argv build build_id historical repeat_count output suite
if {$suite eq ""} { set suite p0 }
set build [file normalize $build]
set output [file normalize $output]
if {![regexp {^[0-9a-fA-F]{8}$} $build_id] || $historical ni {0 1} ||
    ![string is integer -strict $repeat_count] || $repeat_count < 1 || $repeat_count > 10 ||
    $suite ni {p0 visibility} || ($suite eq "visibility" && ($historical || $repeat_count != 1))} {
    error "Invalid board run arguments"
}
if {[file exists $output]} { error "Use a fresh board output directory" }
foreach suffix {bit ltx} {
    if {![file isfile [file join $build bx71_dc_proto.$suffix]]} { error "Missing .$suffix file" }
}
scan $build_id %x expected_id
file mkdir $output

proc only {items label} {
    if {[llength $items] != 1} { error "Expected one $label, got $items" }
    return [lindex $items 0]
}

proc debug_probe {object signal {allow_slice_rename 0}} {
    set matches {}
    foreach probe [get_hw_probes -quiet -of_objects $object] {
        set name [get_property NAME $probe]
        set stem [lindex [split [regsub {\[[0-9]+(:[0-9]+)?\]$} $name {}] /] end]
        if {$stem eq $signal || ($allow_slice_rename && [regexp [format {^%s_[0-9]+$} $signal] $stem])} {
            lappend matches $probe
        }
    }
    return [only $matches "probe $signal on $object"]
}

proc value {probe} {
    set hex [get_property INPUT_VALUE $probe]
    if {![regexp {^(?:0[xX])?([0-9a-fA-F]+)$} $hex -> digits]} {
        error "Unrecognized VIO value on $probe: $hex"
    }
    return [expr "0x$digits"]
}

proc field {value lsb width} {
    return [expr {($value >> $lsb) & ((1 << $width) - 1)}]
}

proc execute_case {case_id profile fault expected_verdict expected_error capture} {
    upvar 1 vio vio ila ila probes probes command_probe command_probe
    upvar 1 expected_id expected_id toggle toggle output output
    refresh_hw_vio $vio
    set previous [field [value [dict get $probes status]] 24 8]
    if {$capture} {
        set probe [debug_probe $ila status 1]
        set_property CONTROL.TRIGGER_POSITION 32 $ila
        # Capture CLEAN A in F06, or the first observer checkpoint in S01-S03.
        set step [expr {$case_id == 6 ? 3 : 2}]
        set trace [expr {$case_id == 6 ? "clean_a" : "visibility_$case_id"}]
        set_property TRIGGER_COMPARE_VALUE [format {eq32'bXXXXXXXXXXXXXXXX%06bXXXXXXXXXX} $step] $probe
        run_hw_ila $ila
    }
    set toggle [expr {1 ^ $toggle}]
    set payload [expr {($toggle << 8) | ($fault << 6) | ($profile << 4) | $case_id}]
    set_property OUTPUT_VALUE [format %03x $payload] $command_probe
    commit_hw_vio $command_probe
    set deadline [expr {[clock milliseconds] + 10000}]
    while {1} {
        refresh_hw_vio $vio
        set status [value [dict get $probes status]]
        if {[field $status 32 32] != $expected_id} { error "Unexpected FPGA build identity" }
        if {[field $status 24 8] == (($previous + 1) & 255) && [field $status 2 1]} { break }
        if {[clock milliseconds] >= $deadline} { error "JTAG run did not finish: case=$case_id profile=$profile fault=$fault" }
        after 50
    }
    if {[field $status 20 4] != $case_id || [field $status 18 2] != $profile ||
        [field $status 16 2] != $fault || [field $status 3 1]} {
        error "FPGA readback does not match the requested run"
    }
    set counts [value [dict get $probes counts]]
    set error_bus [value [dict get $probes error_bus]]
    set verdict [field $status 0 2]
    set error [field $status 4 6]
    puts "PROTO case=$case_id profile=$profile fault=$fault run=[field $status 24 8] verdict=$verdict error=$error step=[field $status 10 6] cpu=[field $counts 80 16] fetch=[field $counts 64 16] wb=[field $counts 48 16] beats=[field $counts 32 16] ack=[field $counts 16 16] checks=[field $counts 0 16] cycles=[value [dict get $probes cycles]] addr=[format %014x [value [dict get $probes error_address]]] exp=[format %016x [value [dict get $probes error_expected]]] act=[format %016x [value [dict get $probes error_actual]]] fault_fired=[field $error_bus 19 1] bus_id=[field $error_bus 0 16] beat=[field $error_bus 16 3]"
    if {$verdict != $expected_verdict || $error != $expected_error ||
        ($fault && ![field $error_bus 19 1])} {
        error "Unexpected FPGA verdict: case=$case_id profile=$profile fault=$fault"
    }
    if {$capture} {
        wait_on_hw_ila -timeout 0.1 $ila
        set data [upload_hw_ila_data $ila]
        write_hw_ila_data -csv_file [file join $output $trace.csv] $data
        write_hw_ila_data [file join $output $trace.ila] $data
    }
}

open_hw_manager
connect_hw_server -url localhost:3121
current_hw_target [only [get_hw_targets -quiet */Digilent/*] Digilent]
open_hw_target
set device [only [get_hw_devices -quiet xc7z020*] XC7Z020]
set_property PROGRAM.FILE [file join $build bx71_dc_proto.bit] $device
set_property PROBES.FILE [file join $build bx71_dc_proto.ltx] $device
program_hw_devices $device
refresh_hw_device $device
set vio [only [get_hw_vios -of_objects $device] VIO]
set ila [only [get_hw_ilas -of_objects $device] ILA]
set command_probe [debug_probe $vio command]
foreach signal {status counts cycles error_address error_expected error_actual error_bus} {
    dict set probes $signal [debug_probe $vio $signal]
}
refresh_hw_vio $vio
if {[field [value [dict get $probes status]] 32 32] != $expected_id} {
    error "Unexpected FPGA build identity before first run"
}
set toggle 0
puts "PROTO_BOARD_START build_id=$build_id historical=$historical"

if {$suite eq "visibility"} {
    for {set profile 0} {$profile < 2} {incr profile} {
        foreach case_id {10 11 12} {
            execute_case $case_id $profile 0 1 0 [expr {$profile == 0}]
        }
    }
} elseif {$historical} {
    for {set profile 0} {$profile < 3} {incr profile} {
        execute_case 6 $profile 0 2 0 [expr {$profile == 0}]
    }
} else {
    for {set repeat 0} {$repeat < $repeat_count} {incr repeat} {
        for {set case_id 1} {$case_id <= 9} {incr case_id} {
            execute_case $case_id 0 0 1 0 [expr {$repeat == 0 && $case_id == 6}]
        }
    }
    for {set profile 1} {$profile < 3} {incr profile} {
        foreach case_id {2 4 6} { execute_case $case_id $profile 0 1 0 0 }
    }
    execute_case 1 0 1 3 4 0
    execute_case 1 0 2 3 7 0
    execute_case 6 0 0 1 0 0
}
puts "PROTO_BOARD_PASS build_id=$build_id historical=$historical"
close_hw_target
disconnect_hw_server
close_hw_manager
