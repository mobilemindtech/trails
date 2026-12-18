#!/usr/bin/env tclsh
# @@NAME@@: ./app.tcl help
cd [file dirname [file normalize [info script]]]
if {[file exists deps.tcl]} { source deps.tcl }

# the packages of ./.tcl before the ones installed in the system, even of
# the same version: ./.tcl once, at the start of auto_path
set local [file normalize ./.tcl]
set ::auto_path [linsert [lsearch -all -inline -not -exact $::auto_path $local] 0 $local]

package require trails

namespace import ::trails::*

run_app
