# CSRF: the middleware csrf of tfast, set up from web.csrf.
#
# web:
#   csrf: true            # the default; false turns it off
#   # or a dict:
#   csrf:
#     exempt: [/hooks/*]  # globs of paths without the check
#
# A POST, PUT, PATCH or DELETE needs the token: in the field _csrf of a
# form ({{csrf_field|safe}} in a template, ::trails::html::csrf in the
# HTML DSL) or in the header X-CSRF-Token (fetch: read it from a <meta>
# with {{csrf_token}}). The token is tied to the session: after the login
# the pages have a new one. Without the check: requests with a bearer token
# and no session cookie (a browser does not send those by itself), the
# routes of controllers with the option {csrf false}, and the routes of
# web.routes with csrf: false.
namespace eval ::trails::csrf {

  namespace import ::trails::configs::config

  # the paths of the routes without the check
  variable Exempt {}
  variable Opts {}

  proc enabled {} {
    set c [config getdef web csrf true]
    if {[string is boolean -strict $c]} { return [string is true $c] }
    string is true -strict [dict getdef $c enabled true]
  }

  proc cfg {key default} {
    set c [config getdef web csrf true]
    if {[string is boolean -strict $c]} { return $default }
    dict getdef $c $key $default
  }

  # The key of the tokens: from auth.secret when there is one, so that
  # every process of the site has the same
  proc secret {} {
    set s [cfg secret ""]
    if {$s ne ""} { return $s }
    if {[::trails::auth::enabled]} {
      binary scan [::trails::auth::crypto::hmac sha256 [::trails::auth::secret] "trails csrf"] H* h
      return $h
    }
    return ""
  }

  # A route of a controller or of web.routes without the check
  proc exempt {path} {
    variable Exempt
    dict set Exempt $path 1
  }

  # Called by tfast with the request: the session it is tied to
  proc bind {req} {
    if {![::trails::auth::enabled]} { return "" }
    ::tfast::req cookies $req $::trails::auth::cookie ""
  }

  proc skip {req} {
    variable Exempt
    if {[dict exists $Exempt [dict get $req route]]} { return 1 }
    # a bearer token, not a session cookie: not sent by the browser by itself
    expr {[regexp -nocase {^Bearer\s} [::tfast::req header $req authorization]]
          && [bind $req] eq ""}
  }

  # The middleware, in every path (web.middlewares run before it)
  proc configure {} {
    variable Opts
    if {![enabled]} { return }
    set Opts [dict create secret [secret] bind ::trails::csrf::bind skip ::trails::csrf::skip \
                exempt [cfg exempt {}] secure [expr {[::trails::auth::enabled]
                                                     && [string is true -strict [::trails::auth::cfg secure_cookie false]]}]]
    if {[dict get $Opts secret] eq ""} { dict unset Opts secret }
    ::tfast::tfast use * [::tfast::middleware::csrf {*}$Opts]
  }

  # The token of the request, or "" (csrf off)
  proc token {req} {
    ::tfast::middleware::csrf_token $req
  }

  # The hidden input of a form (HTML), or ""
  proc field {req} {
    if {[token $req] eq ""} { return "" }
    ::tfast::middleware::csrf_field $req
  }

  # For the tests: a token that the middleware takes for a request with
  # this session cookie
  proc token_for {{session ""}} {
    variable Opts
    set secret [expr {[dict exists $Opts secret] ? [dict get $Opts secret] : [tsv::get tfast_csrf secret]}]
    ::tfast::middleware::csrf_new $secret $session
  }
}
