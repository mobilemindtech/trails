package require tcltest
namespace import ::tcltest::*
source [file join [file dirname [file normalize [info script]]] .. helper.tcl]

set values __SAMPLE__
# the instance of the application, with its injections
set service [::trails::di::get __NAME__Service]

test __VAR___service_crud {} -setup {
  ::trails::testing::reset_database __TABLE__
} -body {
  set e [$service create $values]
  set id [$e prop id]
  $e destroy

  set n1 [llength [set all [$service list]]]
  foreach it $all { $it destroy }

  set e [$service update $id $values]
  set updated [expr {$e ne ""}]
  $e destroy

  set deleted [$service delete $id]
  list $n1 $updated $deleted [$service count]
} -result {1 1 1 0}

cleanupTests
