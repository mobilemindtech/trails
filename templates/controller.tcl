package require TclOO

namespace import ::trails::controllers::Controller

namespace eval ::controllers {

  # permit: the fields a form (or JSON) may set
  oo::class create __NAME__Controller {
    Controller {
      scaffold true
      permit {__PERMIT__}
    }

    # Actions: public methods that take the request, at /__VAR__/<action>
    # method hello {req} {
    #   my render -text "hello, [my param $req name]"
    # }

    # Filters of every action
    # method enter {req} { return $req }
    # method leave {req resp} { return $resp }
  }

  namespace export __NAME__Controller
}
