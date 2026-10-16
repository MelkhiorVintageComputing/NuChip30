# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# Quartus analysis and synthesis, and optionally the fit.
#
#   quartus_sh -t scripts/quartus.tcl <stage> <build> <top> <family> <part>
#
# <stage> is "map" (analysis and synthesis, the front-end check) or "fit" (place and
# route, for a second post-route frequency).
#
# Every port but the two clocks is made a virtual pin: the core has split _i/_o/_oe
# pins, far more than a package has, and the fit should be about the logic -- which
# is also what Vivado's out-of-context mode does.

package require ::quartus::project
package require ::quartus::flow

# quartus_sh reports a failed script as "Error (23031): Evaluation of Tcl script
# unsuccessful" and throws the message away, which tells you nothing. Catch it here
# and print the stack, or every failure costs a bisection.
proc main {} {

    set stage   [lindex $::quartus(args) 0]
    set build   [lindex $::quartus(args) 1]
    set top     [lindex $::quartus(args) 2]
    set family  [lindex $::quartus(args) 3]
    set part    [lindex $::quartus(args) 4]

    set proj $build/$top

    # project_new/project_open change the working directory to the project's, so
    # every path taken from the command line has to be made absolute first or it
    # silently stops resolving. Measured: "couldn't open build/rtl.f".
    set here [pwd]
    set rtlf [file join $here $build rtl.f]
    set sdc  [file join $here scripts nc30.sdc]

    if {[project_exists $proj]} {
        project_open -revision $top $proj
    } else {
        project_new -revision $top $proj
    }

    set_global_assignment -name FAMILY $family
    set_global_assignment -name DEVICE $part
    set_global_assignment -name TOP_LEVEL_ENTITY $top
    set_global_assignment -name PROJECT_OUTPUT_DIRECTORY [file join $here $build quartus_out]
    set_global_assignment -name SDC_FILE $sdc
    set_global_assignment -name VERILOG_INPUT_VERSION SYSTEMVERILOG_2005
    set_global_assignment -name NUM_PARALLEL_PROCESSORS 8

    set fp [open $rtlf r]
    foreach f [split [string trim [read $fp]] "\n"] {
        if {[string length [string trim $f]] > 0} {
            set_global_assignment -name SYSTEMVERILOG_FILE [file join $here $f]
        }
    }
    close $fp

    # Out of context, by hand: everything but the clock becomes a virtual pin.
    set_instance_assignment -name VIRTUAL_PIN ON -to *
    set_instance_assignment -name VIRTUAL_PIN OFF -to clk_cpu
    set_instance_assignment -name VIRTUAL_PIN OFF -to nub_clk

    export_assignments

    if {$stage eq "map"} {
        if {[catch {execute_module -tool map} result]} {
            puts "QUARTUS: analysis and synthesis FAILED: $result"
            project_close
            exit 1
        }
        puts "QUARTUS: analysis and synthesis ok"
    } elseif {$stage eq "fit"} {
        foreach tool {map fit sta} {
            if {[catch {execute_module -tool $tool} result]} {
                puts "QUARTUS: $tool FAILED: $result"
                project_close
                exit 1
            }
        }
        puts "QUARTUS: fit ok"
    } else {
        puts "QUARTUS: unknown stage '$stage'"
        project_close
        exit 1
    }

    project_close
}

if {[catch {main} result]} {
    puts "QUARTUS: script failed: $result"
    puts $::errorInfo
    exit 1
}
