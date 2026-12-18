package require tcldb
package require sjson

# Models: classes of tcldb (DBRecord) declared with ActiveRecord.
#
# oo::class create Person {
#   ActiveRecord {
#     table_name person
#     fields {
#       id   {{id_ int key}    {json id int}}
#       name {{name_ string}   {json name string}}
#     }
#     validate {
#       name {required {max_length 120}}   ;# see validation/validation.tcl
#     }
#   }
# }
#
# The model has the class methods get, find, find_all, count, exists,
# insert_many, with_transaction and with_new_transaction, and the
# methods save, update, delete, to_json, to_json_string, to_dict,
# from_dict... See the README of tcldb.
namespace eval ::trails::domain {

  namespace export ActiveRecord

  proc ActiveRecord {cfg} {
    # the rules are of trails, not of tcldb
    if {[dict exists $cfg validate]} {
      ::trails::validation::declare [uplevel 1 self] [dict get $cfg validate]
      dict unset cfg validate
    }
    # DBRecord changes the class it is called in: run it there
    uplevel 1 [list ::tcldb::record::DBRecord $cfg]
  }

  # Is it a model class?
  proc is_model {cls} {
    if {![info object isa class $cls]} {
      return 0
    }
    set queue [info class superclasses $cls]
    while {[llength $queue]} {
      set queue [lassign $queue c]
      if {$c eq "::tcldb::record::DBModel"} {
        return 1
      }
      lappend queue {*}[info class superclasses $c]
    }
    return 0
  }

  # The name of the key field of a model
  proc key {cls} {
    [$cls domain] key
  }

  # The names of the fields of a model, in the order they were declared
  proc fields {cls} {
    dict keys [[$cls domain] fields]
  }

  # The type of a field: int, string, bool...
  proc field_type {cls field} {
    lindex [dict get [[$cls domain] fields] $field] 0 1
  }

  # The values of an entity as a dict of fields
  proc to_dict {entity} {
    set d [dict create]
    foreach f [fields [info object class $entity]] {
      dict set d $f [$entity prop $f]
    }
    return $d
  }

  # Dicts of the entities, which are destroyed when destroy is true
  proc to_dicts {entities {destroy false}} {
    set result [lmap e $entities { to_dict $e }]
    if {$destroy} {
      foreach e $entities { $e destroy }
    }
    return $result
  }

  # Only the fields of the model, from a dict that may have other keys
  # (a form): the key is left out unless with_key is true
  proc pick {cls values {with_key false}} {
    set key [key $cls]
    set d [dict create]
    foreach f [fields $cls] {
      if {$f eq $key && !$with_key} { continue }
      if {[dict exists $values $f]} {
        dict set d $f [normalize $cls $f [dict get $values $f]]
      }
    }
    return $d
  }

  # A value for a field, of a form or of JSON, in the type of the field:
  # booleans (true, on, yes...) 1 or 0; numbers without spaces ("59,90"
  # is 59.90; "007" is 7); a datetime-local 2026-01-31T10:00 is
  # 2026-01-31 10:00:00. A value that is not of the type stays as it came,
  # for the validation to tell (and the form to show it again)
  proc normalize {cls field value} {
    switch -- [string tolower [field_type $cls $field]] {
      bool - boolean {
        if {[string is boolean -strict $value]} {
          return [expr {[string is true -strict $value] ? 1 : 0}]
        }
      }
      int - integer - long {
        set v [string trim $value]
        if {[regexp {^([+-]?)0*([0-9]+)$} $v -> sign digits]} {
          return [expr {$sign eq "-" && $digits ne "0" ? "-$digits" : $digits}]
        }
        return $v
      }
      double - float - number - numeric - decimal {
        set v [string trim $value]
        if {[regexp {^[+-]?[0-9]*,[0-9]+$} $v]} { set v [string map {, .} $v] }
        return $v
      }
      date { return [string trim $value] }
      datetime - timestamp {
        set v [string trim $value]
        if {[regexp {^([0-9]{4}-[0-9]{2}-[0-9]{2})[T ]([0-9]{2}:[0-9]{2})(:[0-9]{2})?$} $v -> d hm s]} {
          return "$d $hm[expr {$s eq "" ? ":00" : $s}]"
        }
        return $v
      }
    }
    return $value
  }

  # The values of a form or of JSON for a model: the fields of permit (or
  # every field but the key), in their types (see normalize). Strings are
  # trimmed, but text fields. checkboxes: a bool field of permit that is
  # not in values is 0 (an HTML form does not send a checkbox unchecked)
  proc bind {cls values args} {
    set o [dict merge {-permit {} -checkboxes 0 -with_key 0} $args]
    set key [key $cls]
    set all [fields $cls]
    set permit [dict get $o -permit]
    if {![llength $permit]} {
      set permit [lsearch -all -inline -not -exact $all $key]
      if {[dict get $o -with_key]} { lappend permit $key }
    }
    set d [dict create]
    foreach f $permit {
      if {$f ni $all} {
        return -code error -errorcode {TRAILS BIND} "$cls has no field $f"
      }
      set type [string tolower [field_type $cls $f]]
      if {[dict exists $values $f]} {
        set v [dict get $values $f]
        if {$type in {string str}} {
          set v [string trim $v]
        } elseif {$type ne "text"} {
          set v [normalize $cls $f $v]
        }
        dict set d $f $v
      } elseif {$type in {bool boolean} && [dict get $o -checkboxes]} {
        dict set d $f 0
      }
    }
    return $d
  }

  # JSON of an entity, with the json definitions of its fields
  proc to_json {entity} {
    $entity to_json_string
  }

  # JSON array of entities
  proc list_to_json {entities} {
    return "\[[join [lmap e $entities { $e to_json_string }] ,]\]"
  }
}
