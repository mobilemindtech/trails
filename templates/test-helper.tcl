# Loaded by each test: the application, in the environment test
cd [file dirname [file dirname [file normalize [info script]]]]
# ./.tcl once, at the start: its packages win over installed ones
set local [file normalize ./.tcl]
set ::auto_path [linsert [lsearch -all -inline -not -exact $::auto_path $local] 0 $local]
package require trails
::trails::testing::boot
