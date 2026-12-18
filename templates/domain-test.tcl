package require tcltest
namespace import ::tcltest::*
source [file join [file dirname [file normalize [info script]]] .. helper.tcl]

set values __SAMPLE__

test __VAR___save_get_delete {} -setup {
  ::trails::testing::reset_database __TABLE__
} -body {
  set e [::domain::__NAME__ new {*}$values]
  $e save
  set id [$e prop id]
  $e destroy

  set found [::domain::__NAME__ get $id]
  set ok [expr {$found ne ""}]
  $found delete
  $found destroy
  list $ok [::domain::__NAME__ count]
} -result {1 0}

cleanupTests
