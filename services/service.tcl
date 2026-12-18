package require TclOO

# Services: the business logic of a model.
#
# namespace eval ::services {
#   oo::class create PersonService {
#     Service {
#       domain ::domain::Person   ;# default: ::domain::<Name> of <Name>Service
#       inject {AuditService}     ;# variable auditService (see di)
#     }
#     method adults {} { my list {age >= :n} {n 18} }
#   }
# }
#
# The controller PersonController gets the service PersonService in the
# variable personService, and from [my service]. There is one instance of
# each service per interpreter (::trails::di::get).
namespace eval ::trails::services {

  variable Configs {}

  namespace export Service AppService

  # Declare a service, in the body of its class
  proc Service {{cfg {}}} {
    variable Configs
    uplevel 1 {superclass ::trails::services::AppService}
    dict set Configs [uplevel 1 self] $cfg
  }

  proc config_of {cls} {
    variable Configs
    foreach c [concat [list $cls] [info class superclasses $cls]] {
      if {[dict exists $Configs $c]} {
        return [dict get $Configs $c]
      }
    }
    return {}
  }

  # The class of the domain of a service class: from its config, else
  # ::domain::<Name> for <Name>Service. "" when there is none
  proc domain_of {cls} {
    set cfg [config_of $cls]
    if {[dict exists $cfg domain]} {
      set d [dict get $cfg domain]
      if {![string match ::* $d]} {
        set d ::domain::$d
      }
      return $d
    }
    set name [namespace tail $cls]
    if {[string match *Service $name]} {
      set d ::domain::[string range $name 0 end-7]
      if {[::trails::domain::is_model $d]} {
        return $d
      }
    }
    return ""
  }

  catch {
    oo::class create AppService {}
  }

  oo::define AppService {
    variable Domain

    constructor {args} {
      set Domain [::trails::services::domain_of [info object class [self]]]
    }

    # The model class
    method domain {} {
      if {![info exists Domain] || $Domain eq ""} {
        set Domain [::trails::services::domain_of [info object class [self]]]
      }
      if {$Domain eq ""} {
        return -code error -errorcode {TRAILS SERVICE} \
          "[info object class [self]] has no domain"
      }
      return $Domain
    }

    # Entities, with the arguments of find_all: ?where? ?params? ?options?
    method list {args} {
      [my domain] find_all {*}$args
    }

    # An entity by its key, or ""
    method get {id args} {
      if {$id eq ""} { return "" }
      [my domain] get $id {*}$args
    }

    method find {args} {
      [my domain] find {*}$args
    }

    method count {args} {
      [my domain] count {*}$args
    }

    method exists {args} {
      [my domain] exists {*}$args
    }

    # A new entity, not saved, with the fields found in values (a dict
    # that can have other keys, as a form)
    method build {values} {
      set cls [my domain]
      $cls new {*}[::trails::domain::pick $cls $values]
    }

    # Save a new entity made from values. Returns the entity
    method create {values} {
      set entity [my build $values]
      try {
        my validate $entity
        $entity save
      } on error {err opts} {
        $entity destroy
        return -options $opts $err
      }
      return $entity
    }

    # Change the entity of the key with the fields found in values.
    # Returns the entity, or "" when there is no such entity
    method update {id values} {
      set entity [my get $id]
      if {$entity eq ""} { return "" }
      try {
        $entity props {*}[::trails::domain::pick [my domain] $values]
        my validate $entity
        $entity save
      } on error {err opts} {
        $entity destroy
        return -options $opts $err
      }
      return $entity
    }

    # Delete the entity of the key. Returns 1, or 0 when there is none
    method delete {id} {
      set entity [my get $id]
      if {$entity eq ""} { return 0 }
      try {
        $entity delete
      } finally {
        $entity destroy
      }
      return 1
    }

    method save {entity} {
      my validate $entity
      $entity save
      return $entity
    }

    # Override to check an entity before it is saved: raise an error with
    # the errorcode {TRAILS VALIDATION} and a dict {field message ...}
    method validate {entity} {}

    # Run the body in a transaction, in the caller's scope
    method with_transaction {args} {
      tailcall [my domain] with_transaction {*}$args
    }

    method with_new_transaction {args} {
      tailcall [my domain] with_new_transaction {*}$args
    }
  }

  # Raise a validation error: errors is a dict {field message ...}
  proc invalid {errors} {
    return -code error -level 2 -errorcode [list TRAILS VALIDATION $errors] \
      "invalid: [join [dict values $errors] {; }]"
  }
  namespace export invalid
}
