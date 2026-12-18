package require tcltest
namespace import ::tcltest::*
source [file join [file dirname [file normalize [info script]]] .. helper.tcl]

namespace import ::trails::testing::request

set values __SAMPLE__

test __VAR___controller_html {index, save from a form, show, edit, delete} -setup {
  ::trails::testing::reset_database __TABLE__
} -body {
  set r1 [dict get [request GET /__VAR__] status]

  set resp [request POST /__VAR__ -form $values]
  set location [::trails::testing::header $resp location]
  set r2 [dict get $resp status]

  set r3 [dict get [request GET $location] status]
  set r4 [dict get [request GET $location/edit] status]
  set r5 [dict get [request POST $location -form [dict merge $values {_method PUT}]] status]
  set r6 [dict get [request POST $location -form {_method DELETE}] status]
  set r7 [dict get [request GET $location] status]
  list $r1 $r2 $r3 $r4 $r5 $r6 $r7
} -result {200 303 200 200 303 303 404}

test __VAR___controller_json {} -setup {
  ::trails::testing::reset_database __TABLE__
} -body {
  set json [::sjson::encode dict $values -indent false]
  set resp [request POST /__VAR__ -json $json -accept application/json]
  set created [dict get $resp status]
  set id [dict get [::sjson::decode [dict get $resp body]] id]
  set list [::sjson::decode [dict get [request GET /__VAR__ -accept application/json] body]]
  set deleted [dict get [request DELETE /__VAR__/$id -accept application/json] status]
  list $created [llength $list] $deleted
} -result {201 1 204}

cleanupTests
