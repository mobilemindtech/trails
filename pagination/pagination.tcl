# Pages of a list: the page of the request (?page=3&per=20), the items of
# that page and the links to the others.
#
#   method index {req} {
#     my render -model [dict create products \
#       [my paginate $req ::domain::Product {active = 1} {} -orderby {name}]]
#   }
#
#   {% for p in products.items %} ... {% endfor %}
#   {{products|pager|safe}}
#
# The result (a dict): items (dicts of the entities), total, page, per,
# pages, and for the links: first last (0|1), prev_url next_url ("" when
# there is none) and links, a list of {number url current gap} with the
# pages near the current one (gap 1: a "..." between them).
#
# web:
#   pagination: {per: 20, max_per: 100}
namespace eval ::trails::pagination {

  namespace import ::trails::configs::config

  proc cfg {key default} {
    dict getdef [config getdef web pagination {}] $key $default
  }

  # {page per} of the request: per in the query only up to max_per
  proc of {req {per ""}} {
    set q [dict get $req query]
    set page [dict getdef $q page 1]
    if {![string is integer -strict $page] || $page < 1} { set page 1 }
    if {$per eq ""} { set per [cfg per 20] }
    set asked [dict getdef $q per ""]
    if {[string is integer -strict $asked] && $asked > 0} {
      set per [expr {min($asked, [cfg max_per 100])}]
    }
    list $page $per
  }

  # The page of a model (or a service with paginate): the arguments of
  # tcldb's paginate after page and per (?where? ?params? ?options?).
  # -objects 1 keeps the entities (the caller destroys them); else dicts
  proc page {req source args} {
    set objects 0
    if {[set i [lsearch -exact $args -objects]] >= 0} {
      set objects [string is true -strict [lindex $args $i+1]]
      set args [lreplace $args $i $i+1]
    }
    set per ""
    if {[set i [lsearch -exact $args -per]] >= 0} {
      set per [lindex $args $i+1]
      set args [lreplace $args $i $i+1]
    }
    lassign [of $req $per] page per
    set r [$source paginate $page $per {*}$args]
    if {!$objects} {
      dict set r items [::trails::domain::to_dicts [dict get $r items] true]
    }
    links $req $r
  }

  # The links of a result of paginate, for the request
  proc links {req r {window 2}} {
    set page [dict get $r page]
    set pages [dict get $r pages]
    set q [dict remove [dict get $req query] page]
    set path [dict get $req path]
    set links {}
    set last 0
    for {set n 1} {$n <= $pages} {incr n} {
      if {$n != 1 && $n != $pages && abs($n - $page) > $window} continue
      if {$last && $n > $last + 1} {
        lappend links [dict create number "" url "" current 0 gap 1]
      }
      lappend links [dict create number $n url [Url $path $q $n] current [expr {$n == $page}] gap 0]
      set last $n
    }
    dict set r links $links
    dict set r first [expr {$page <= 1}]
    dict set r last [expr {$page >= $pages}]
    dict set r prev_url [expr {$page > 1 ? [Url $path $q [expr {$page - 1}]] : ""}]
    dict set r next_url [expr {$page < $pages ? [Url $path $q [expr {$page + 1}]] : ""}]
    return $r
  }

  proc Url {path query n} {
    if {$n > 1} { dict set query page $n }
    if {![dict size $query]} { return $path }
    set parts {}
    dict for {k v} $query {
      lappend parts [::tfast::http::urlencode $k]=[::tfast::http::urlencode $v]
    }
    return $path?[join $parts &]
  }

  proc Esc {s} {
    string map {& &amp; < &lt; > &gt; \" &quot; ' &#39;} $s
  }

  # The filter pager: the links as HTML (Bootstrap's pagination classes),
  # "" with one page. {{result|pager|safe}}
  proc pager {r args} {
    if {![dict exists $r pages] || [dict get $r pages] <= 1} { return "" }
    set prev [::trails::i18n::t pagination.prev]
    set next [::trails::i18n::t pagination.next]
    if {$prev eq "pagination.prev"} { set prev "&laquo;" } else { set prev [Esc $prev] }
    if {$next eq "pagination.next"} { set next "&raquo;" } else { set next [Esc $next] }
    set out "<nav aria-label=\"pages\"><ul class=\"pagination\">"
    append out [Item $prev [dict get $r prev_url] disabled]
    foreach l [dict get $r links] {
      if {[dict get $l gap]} {
        append out "<li class=\"page-item disabled\"><span class=\"page-link\">&hellip;</span></li>"
      } elseif {[dict get $l current]} {
        append out "<li class=\"page-item active\" aria-current=\"page\"><span class=\"page-link\">[dict get $l number]</span></li>"
      } else {
        append out [Item [dict get $l number] [dict get $l url] ""]
      }
    }
    append out [Item $next [dict get $r next_url] disabled]
    append out "</ul></nav>"
  }

  proc Item {label url off} {
    if {$url eq ""} {
      return "<li class=\"page-item $off\"><span class=\"page-link\">$label</span></li>"
    }
    return "<li class=\"page-item\"><a class=\"page-link\" href=\"[Esc $url]\">$label</a></li>"
  }

  proc configure {} {
    ::SimpleTemplater::registerFilter -filter pager -proc ::trails::pagination::pager
  }
}
