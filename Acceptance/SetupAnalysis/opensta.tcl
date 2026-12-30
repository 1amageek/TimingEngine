# Environment: LEFS, LIBS, TOP, CALC, OUT and optionally SPEF. /d holds mapped.v and mapped.sdc, /o the results.
foreach lef $::env(LEFS) { read_lef $lef }
foreach lib $::env(LIBS) { read_liberty $lib }
read_verilog /d/mapped.v
link_design $::env(TOP)
read_sdc /d/mapped.sdc
if {[info exists ::env(SPEF)]} { read_spef $::env(SPEF) }
set_delay_calculator $::env(CALC)
puts "CHECKSETUP"
check_setup -verbose
puts "ENDCHECK"
puts "WNS [worst_slack -max] TNS [total_negative_slack -max]"
set f [open /o/$::env(OUT).ends w]
foreach pe [find_timing_paths -path_delay max -group_path_count 10000000 -endpoint_path_count 1 -sort_by_slack] {
  puts $f "[get_property [get_property $pe endpoint] full_name] [get_property $pe slack] [get_property [get_property $pe startpoint] full_name]"
}
close $f
report_checks -path_delay max -format full_clock_expanded -digits 7 -fields {slew cap input_pin net}
report_checks -path_delay max -format end -group_path_count 10000000 -digits 7 > /o/$::env(OUT).end
exit
