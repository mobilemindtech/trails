# Run the tests: ./app.tcl test ?-file PATTERN? ?tcltest options?
cd [file dirname [file dirname [file normalize [info script]]]]
if {[file exists deps.tcl]} { source deps.tcl }
# ./.tcl once, at the start: its packages win over installed ones
set local [file normalize ./.tcl]
set ::auto_path [linsert [lsearch -all -inline -not -exact $::auto_path $local] 0 $local]
package require trails
exit [::trails::testing::run_all ./tests {*}$::argv]
