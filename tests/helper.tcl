# Loaded by each test: trails from this checkout, and the fixture app
set trails_home [file dirname [file dirname [file normalize [info script]]]]
# dependencies next to trails (an app's .tcl), then the installed ones
set ::auto_path [linsert $::auto_path 0 [file dirname $trails_home]]
if {![namespace exists ::trails::app]} {
  source [file join $trails_home trails.tcl]
}
cd [file join $trails_home tests fixture]
