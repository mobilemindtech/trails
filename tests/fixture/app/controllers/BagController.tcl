namespace import ::trails::controllers::Controller
namespace eval ::controllers {
  # The session and the flash (tests/session.test)
  oo::class create BagController {
    Controller {}
    method add {req} {
      set items [my session get items {}]
      lappend items [req query $req item]
      my session set items $items
      my render -text [join $items ,]
    }
    method show {req} { my render -text [join [my session get items {}] ,] }
    method clear {req} { my session destroy; my render -text cleared }
    method rotate {req} { my session regenerate; my render -text rotated }
    method saved {req} {
      my flash notice "Saved [req query $req n]"
      my redirect /bag/page 303
    }
    method now {req} {
      my flash notice "right now" -now
      my render -tpl-text {N={{flash.notice}}}
    }
    method page {req} { my render -tpl-text {N={{flash.notice}}} }
  }
}
