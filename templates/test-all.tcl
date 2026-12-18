# Run the tests: ./app.tcl test ?-file PATTERN? ?tcltest options?
cd [file dirname [file dirname [file normalize [info script]]]]
set ::auto_path [linsert $::auto_path 0 [file normalize ./.tcl]]
package require trails
exit [::trails::testing::run_all ./tests {*}$::argv]
