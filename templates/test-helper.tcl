# Loaded by each test: the application, in the environment test
cd [file dirname [file dirname [file normalize [info script]]]]
set ::auto_path [linsert $::auto_path 0 [file normalize ./.tcl]]
package require trails
::trails::testing::boot
