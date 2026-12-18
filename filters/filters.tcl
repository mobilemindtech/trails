package require TclOO

# Filters of every request (tfast register filter) and the error pages.
namespace eval ::trails::filters {

  namespace import ::trails::configs::config

  namespace export MethodOverride register_error_pages

  # An HTML form can only send GET and POST: a POST with the field
  # _method PUT, PATCH or DELETE (or the header X-HTTP-Method-Override)
  # is routed as that method
  proc method_override {req} {
    if {[dict get $req method] ne "POST"} {
      return $req
    }
    set m [::tfast::req header $req x-http-method-override]
    set ctype [dict get $req ctype]
    if {$m eq "" && ([string match -nocase application/x-www-form-urlencoded* $ctype]
                     || [string match -nocase multipart/form-data* $ctype])} {
      # parsed once: the next ones read it from ctx
      lassign [::tfast::http::parse_form $req] fields files
      set req [::tfast::http::req_set $req form $fields]
      set req [::tfast::http::req_set $req files $files]
      set m [dict getdef $fields _method ""]
    }
    set m [string toupper $m]
    if {$m in {PUT PATCH DELETE}} {
      dict set req method $m
    }
    return $req
  }

  # The codes that a '*' in web.template.errors stands for
  variable AnyStatus {400 401 403 404 405 413 415 422 429 500 501 502 503}

  # Error pages: web.template.errors is a list of {status N template FILE};
  # status '*' is every error without a page of its own. They answer
  # requests that want HTML, when the response is not HTML already
  proc register_error_pages {} {
    variable AnyStatus
    set pages {}
    set any ""
    foreach e [config getdef web template errors {}] {
      set status [dict getdef $e status ""]
      set tpl [dict getdef $e template ""]
      if {$tpl eq ""} { continue }
      if {$status eq "*"} {
        set any $tpl
      } elseif {![dict exists $pages $status]} {
        dict set pages $status $tpl
      }
    }
    if {$any ne ""} {
      foreach s $AnyStatus {
        if {![dict exists $pages $s]} {
          dict set pages $s $any
        }
      }
    }
    dict for {status tpl} $pages {
      ::tfast::tfast $status * [list req resp "::trails::filters::error_page [list $tpl] \$req \$resp"]
    }
    return $pages
  }

  proc error_page {tpl req resp} {
    if {[string match text/html* [dict get $resp ctype]] || [dict get $resp kind] ne "text"} {
      return $resp
    }
    set accept [string tolower [::tfast::req header $req accept]]
    if {[string match *json* $accept] && ![string match *html* $accept]} {
      return $resp
    }
    if {[string match *json* [string tolower [dict get $req ctype]]]} {
      return $resp
    }
    set file [::trails::views::find $tpl]
    if {$file eq ""} {
      return $resp
    }
    set status [dict get $resp status]
    set ctx [dict create status $status \
               message [::tfast::http::server::Reason $status] \
               path [dict get $req path] \
               env [config getenv]]
    if {[config is_dev]} {
      dict set ctx error [dict get $resp error]
    }
    try {
      set html [::trails::views::render_file $file $ctx]
    } on error {err} {
      return $resp
    }
    ::tfast::resp content-type [::tfast::resp body $resp $html] text/html
  }
}
