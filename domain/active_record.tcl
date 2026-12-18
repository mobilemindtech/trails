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

  # A value for a field: booleans (true, on, yes... of JSON and forms)
  # become 1 or 0, so that queries as {active = 1} find them
  proc normalize {cls field value} {
    if {[field_type $cls $field] in {bool boolean} && [string is boolean -strict $value]} {
      return [expr {[string is true -strict $value] ? 1 : 0}]
    }
    return $value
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
