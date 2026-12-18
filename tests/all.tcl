# tclsh tests/all.tcl ?-file GLOB? ?tcltest options?
source [file join [file dirname [file normalize [info script]]] helper.tcl]
exit [::trails::testing::run_all [file join $trails_home tests] {*}$::argv]
