# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# nc30_top_xc7_xcvr after routing and after impl.tcl's reports: the transceiver
# controls' clock-to-pad, from the edge of the clock pin that launches them (slow
# corner max, fast corner min), measured with a zero output delay on each.
#
# x_clkab_d is held to a limit: for a card read from a synchronous (STERM) port it
# must reach the 74ACT16651 within 68030 EC #30 less the transceiver's 1 ns hold
# (doc/design.md "Board timing"): EC #30 is 6 ns at 50 MHz, 8 ns at 25 MHz and
# 12 ns at 20 MHz; the trace on the board comes on top.

set pcpu [get_property PERIOD [get_clocks clk_cpu]]
if {$pcpu <= 30.0} { set hold30 6.0 } elseif {$pcpu <= 40.0} { set hold30 8.0 } else { set hold30 12.0 }
set limit [expr {$hold30 - 1.0}]

# The NuBus side is measured from the /CLK pin the cards see (the ODDR's output),
# not from the oscillator: the arrival of the same /CLK edge at its pin is
# subtracted. CLKBA rises after a falling (sample) edge, OEAB changes after a
# rising (driving) edge.
set_output_delay -clock clk_osc 0 [get_ports nub_clk]
foreach dt {max min} {
    foreach {e sense} {r rise f fall} {
        set t [get_timing_paths -to [get_ports nub_clk] -delay_type $dt -${sense}_to [get_ports nub_clk]]
        set ck($e,$dt) [expr {[get_property ARRIVAL_TIME $t] - [get_property STARTPOINT_CLOCK_EDGE $t]}]
    }
}
puts [format "NC30: /CLK pin from the NuBus clock's own edge: rise %.2f / %.2f ns, fall %.2f / %.2f ns" \
          $ck(r,max) $ck(r,min) $ck(f,max) $ck(f,min)]

foreach {p c} {x_clkab_d clk_cpu x_clkab_a clk_cpu x_oeba_d_n clk_cpu x_oeba_a_n clk_cpu} {
    set port [get_ports $p]
    set_output_delay -clock $c 0 $port
    foreach dt {max min} {
        set t [get_timing_paths -to $port -delay_type $dt]
        set v($dt) [format %.2f [expr {[get_property ARRIVAL_TIME $t] - [get_property STARTPOINT_CLOCK_EDGE $t]}]]
    }
    puts "NC30: $p clock-to-pad $v(max) ns (slow), $v(min) ns (fast)"
    if {$p eq "x_clkab_d"} {
        if {$v(max) < $limit} {
            puts "NC30: x_clkab_d within EC #30 less t_h: $v(max) < $limit ns, $limit - $v(max) ns left for the trace"
        } else {
            puts "NC30: x_clkab_d PAST EC #30 less t_h: $v(max) >= $limit ns"
        }
    }
}

# NuBus side -- the transceiver controls and the bridge's own NuBus outputs --
# relative to /CLK at its pin (slow-corner output against the slow
# /CLK, fast against fast; the real skew lies between).
foreach {p e} {x_clkba_d f x_clkba_a f x_oeab_d r x_oeab_a r x_sab_d r
               nub_start_n r nub_ack_n r nub_tm_n[0] r nub_ad_hi_n[0] r nub_rqst_n r} {
    set port [get_ports $p]
    set_output_delay -clock clk_osc 0 $port
    foreach dt {max min} {
        set t [get_timing_paths -to $port -delay_type $dt]
        set v($dt) [expr {[get_property ARRIVAL_TIME $t] - [get_property STARTPOINT_CLOCK_EDGE $t] - $ck($e,$dt)}]
    }
    puts [format "NC30: %s after the /CLK %s edge at the pins: %.2f ns (slow), %.2f ns (fast)" \
              $p [expr {$e eq "f" ? "falling" : "rising"}] $v(max) $v(min)]
}
