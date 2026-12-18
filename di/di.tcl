package require TclOO

# Dependency injection: one instance of each service (or mailer, or any
# class) per interpreter, given to the objects that ask for it.
#
#   oo::class create OrderService {
#     Service {
#       inject {CartService ProductService {mail OrderMailer}}
#     }
#     method place {cart} { $cartService items $cart ... ; $mail confirmation ... }
#   }
#
# Each item of inject is a class name, or {variable class}. The variable is
# the name with the first letter in lower case (CartService: cartService).
# A name without :: is looked for in ::services, ::mailers, then ::.
# Controllers, services, mailers and jobs take the option inject.
namespace eval ::trails::di {

  variable instances {}

  namespace export get resolve

  # The class of a name
  proc resolve {name} {
    if {[string match ::* $name]} {
      set candidates [list $name]
    } else {
      set candidates [list ::services::$name ::mailers::$name ::$name]
    }
    foreach c $candidates {
      if {[info object isa class $c]} {
        return $c
      }
    }
    return -code error -errorcode {TRAILS DI} "cannot inject $name: no class [join $candidates {, }]"
  }

  # The instance of a class (or name) in this interpreter
  proc get {name} {
    variable instances
    set cls [resolve $name]
    if {[dict exists $instances $cls] && [info object isa object [dict get $instances $cls]]} {
      return [dict get $instances $cls]
    }
    set obj [$cls new]
    # registered before its own injections: cycles find it
    dict set instances $cls $obj
    if {[info object isa typeof $obj ::trails::services::AppService]} {
      inject $obj [dict getdef [::trails::services::config_of $cls] inject {}]
    } elseif {[info object isa typeof $obj ::trails::mail::AppMailer]} {
      inject $obj [dict getdef [::trails::mail::config_of $cls] inject {}]
    }
    return $obj
  }

  # Give obj the instances of spec, in variables of its class
  proc inject {obj spec} {
    set classes [App_classes [info object class $obj]]
    foreach item $spec {
      if {[llength $item] == 2} {
        lassign $item var name
      } else {
        set name $item
        set tail [namespace tail $name]
        set var [string tolower [string index $tail 0]][string range $tail 1 end]
      }
      declare $classes $var
      set [info object namespace $obj]::$var [get $name]
    }
  }

  # The class and its superclasses of the application (not those of
  # trails and TclOO): a variable declared in all of them is seen by
  # methods defined in any of them
  proc App_classes {cls} {
    set skip {::oo::object ::oo::class ::trails::controllers::AppController ::trails::services::AppService
      ::trails::mail::AppMailer ::trails::jobs::AppJob ::tools::props::Props}
    set result {}
    set queue [list $cls]
    while {[llength $queue]} {
      set queue [lassign $queue c]
      if {$c in $skip || $c in $result} { continue }
      lappend result $c
      lappend queue {*}[info class superclasses $c]
    }
    return $result
  }

  proc declare {classes var} {
    foreach c $classes {
      if {$var ni [info class variables $c]} {
        oo::define $c variable -append $var
      }
    }
  }

  # Forget the instances (tests)
  proc reset {} {
    variable instances
    dict for {cls obj} $instances {
      catch {$obj destroy}
    }
    set instances {}
  }
}
