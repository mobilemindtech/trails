namespace import ::trails::controllers::Controller
proc ::plain_handler {req} { render -text "plain [req method $req]" }
namespace eval ::controllers {
  oo::class create PagesController {
    Controller {
      route-prefix /site
      filters {* {Audit enter *}}
      allowed-methods {saved post hello any}
    }
    # no next: the controller must work anyway
    constructor {} {}
    method Audit {req} {
      if {[req query $req deny] ne ""} { return [render -status 403 -text denied] }
      req set $req audited 1
    }
    method enter {req} { error "not used: there are config filters" }
    method hello {req} { my render -text "hello [req get $req audited]" }
    method dsl {req} { my render -html [ul { foreach i {1 2} { li - $i } }] }
    method noargs {} { my render -text "no args [my action]" }
    method list1 {req} { return {201 created text/plain} }
    method list2 {req} { return {json {{"a": 1}}} }
    method plain {req} { return "just text" }
    method page {req} { my render -model {name <b>ana</b>} }
    method other_view {req} { my render -view /shared -model {v 1} }
    method tpl {req} { my render -tpl-text {T={{x}}} -model {x 7} }
    method i18n {req} {
      my render -tpl-text {{{t.status.paid}}|{{locale}}|{{n|number:"2"}}|{{st|t:"status."}}|{{when|date}}} \
        -model [dict create n 1234.5 st paid when 0 hi [my t hello name Ana]]
    }
    method form {req} { my render -tpl-text {<form>{{csrf_field|safe}}</form>|{{csrf_token}}} -model {} }
    method data {req} { my json {n 1 s 01} {n int s str} }
    method boom {req} { error kaboom }
    method saved {req} { my render -json [::sjson::encode dict [my input $req] -indent false] }
  }
  # an API that is not called from the pages of the site
  oo::class create HookController {
    Controller { csrf false allowed-methods {receive post} }
    method receive {req} { my render -text received }
  }
  oo::class create BrokenController {
    Controller {}
    method fail {req} { error broken }
    method recover {req err} { render -status 418 -text "recovered: $err" }
    method leave {req resp} { resp header $resp X-Leave 1 }
    method ok {req} { my render -text ok }
  }
}
