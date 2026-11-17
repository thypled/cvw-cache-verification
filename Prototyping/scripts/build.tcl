if {$argc != 4} {
    error "Usage: build.tcl SNAPSHOT NEW_OUTPUT_DIR BUILD_ID_HEX HISTORICAL"
}
lassign $argv snapshot output build_id historical
set snapshot [file normalize $snapshot]
set output [file normalize $output]
if {![regexp {^[0-9a-fA-F]{8}$} $build_id] || $historical ni {0 1}} {
    error "Invalid build identity or RTL variant"
}
if {[file exists $output]} { error "Use a fresh output directory: $output" }
set part xc7z020clg400-2
if {[llength [get_parts -quiet $part]] != 1} { error "Vivado lacks support for $part" }
file mkdir [file join $output ip]
create_project -in_memory -part $part
set platform [file join $snapshot Prototyping]
set dut_files [open [file join $platform rtl dut.f] r]
while {[gets $dut_files source] >= 0} {
    read_verilog -sv [file join $snapshot $source]
}
close $dut_files
read_verilog -sv [file join $platform rtl dc_proto_pkg.sv]
read_verilog -sv [file join $snapshot generated dc_proto_vectors.sv]
foreach module {dc_proto_memory dc_proto_core bx71_dc_proto} {
    read_verilog -sv [file join $platform rtl $module.sv]
}
read_xdc [file join $platform constraints bx71_7020.xdc]

create_ip -name vio -vendor xilinx.com -library ip -module_name dc_proto_vio -dir [file join $output ip]
set_property -dict {
    CONFIG.C_NUM_PROBE_IN 7 CONFIG.C_NUM_PROBE_OUT 1
    CONFIG.C_PROBE_IN0_WIDTH 64 CONFIG.C_PROBE_IN1_WIDTH 96 CONFIG.C_PROBE_IN2_WIDTH 32
    CONFIG.C_PROBE_IN3_WIDTH 56 CONFIG.C_PROBE_IN4_WIDTH 64 CONFIG.C_PROBE_IN5_WIDTH 64
    CONFIG.C_PROBE_IN6_WIDTH 20 CONFIG.C_PROBE_OUT0_WIDTH 9 CONFIG.C_PROBE_OUT0_INIT_VAL 0
    CONFIG.C_EN_PROBE_IN_ACTIVITY 0
} [get_ips dc_proto_vio]
create_ip -name ila -vendor xilinx.com -library ip -module_name dc_proto_ila -dir [file join $output ip]
set_property -dict {
    CONFIG.C_NUM_OF_PROBES 4 CONFIG.C_DATA_DEPTH 1024
    CONFIG.C_PROBE0_WIDTH 32 CONFIG.C_PROBE1_WIDTH 32 CONFIG.C_PROBE2_WIDTH 56
    CONFIG.C_PROBE3_WIDTH 64
} [get_ips dc_proto_ila]
foreach module {dc_proto_vio dc_proto_ila} {
    set ip_file [file join $output ip $module $module.xci]
    set_property generate_synth_checkpoint false [get_files $ip_file]
}
generate_target all [get_ips]

synth_design -top bx71_dc_proto -part $part -include_dirs [file join $snapshot src config] \
    -generic [list BUILD_ID=32'h$build_id HISTORICAL=$historical]
opt_design
place_design
route_design
report_utilization -file [file join $output utilization.rpt]
report_utilization -hierarchical -file [file join $output hierarchy.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_drc -file [file join $output drc.rpt]
foreach kind {max min} {
    set path [get_timing_paths -quiet -delay_type $kind -max_paths 1]
    if {[llength $path] != 1 || [get_property SLACK $path] < 0} {
        error "Timing failed for delay_type=$kind"
    }
}
write_bitstream [file join $output bx71_dc_proto.bit]
write_debug_probes [file join $output bx71_dc_proto.ltx]
puts "PROTO_BUILD_PASS build_id=$build_id historical=$historical"
