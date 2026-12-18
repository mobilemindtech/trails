# A DSL for HTML: Tcl commands named after the tags.
#
#   tag ?-attribute value ...? ?- text?
#   tag ?-attribute value ...? ?script?
#
#   div -class card {
#     h1 - "Hello, $name"                     ;# text, escaped
#     ul {
#       foreach p $people { li - [dict get $p name] }
#     }
#     input -type checkbox -name ok -checked $ok
#     p { t "plain "; b - bold; t " text" }
#     raw $html                               ;# HTML as it is
#   }
#
# Scripts run in the caller's scope: its variables, loops and commands.
# A tag called inside the script of another goes into it; a tag called
# alone returns its HTML. capture {script} returns the HTML of a script
# that is inside another tag.
#
# Attributes: values are escaped; boolean attributes (checked, disabled,
# selected...) are written bare when true and left out when false; an
# attribute with an empty value is left out unless it is value, alt or
# a data- or aria- attribute.
#
# Tags that are also Tcl commands (source, time) are not defined: use
# tag source -src ..., tag time - ...
namespace eval ::trails::html {

  # the HTML of each tag being made, innermost last
  variable Stack {}

  variable Void {area base br col embed hr img input link meta param source track wbr}

  variable Boolean {
    allowfullscreen async autofocus autoplay checked controls default defer
    disabled formnovalidate hidden inert ismap loop multiple muted nomodule
    novalidate open playsinline readonly required reversed selected
  }

  variable Tags {
    a abbr address area article aside audio b base bdi bdo blockquote body
    br button canvas caption cite code col colgroup data datalist dd del
    details dfn dialog div dl dt em embed fieldset figcaption figure footer
    form h1 h2 h3 h4 h5 h6 head header hgroup hr html i iframe img input
    ins kbd label legend li link main map mark menu meta meter nav noscript
    object ol optgroup option output p param picture pre progress q rp rt
    ruby s samp script section select slot small span strong style sub
    summary sup table tbody td template textarea tfoot th thead title tr
    track u ul var video wbr
  }

  namespace export tag t raw comment doctype capture document escape attrs csrf

  proc escape {text} {
    string map {& &amp; < &lt; > &gt; \" &quot; ' &#39;} $text
  }

  # The attributes, from {-name value ...}
  proc attrs {list} {
    variable Boolean
    set out ""
    foreach {k v} $list {
      set name [string range $k 1 end]
      if {![string match -* $k] || ![regexp {^[A-Za-z_:][-A-Za-z0-9_:.]*$} $name]} {
        return -code error -errorcode {TRAILS HTML} "invalid attribute \"$k\""
      }
      if {$name in $Boolean} {
        if {[string is true -strict $v] || ($v ne "" && ![string is boolean -strict $v])} {
          append out " $name"
        }
        continue
      }
      if {$v eq "" && $name ni {value alt} && ![string match data-* $name] && ![string match aria-* $name]} {
        continue
      }
      append out " $name=\"[escape $v]\""
    }
    return $out
  }

  # Add HTML to the tag being made, or return it when there is none
  proc Emit {html} {
    variable Stack
    if {[llength $Stack]} {
      lset Stack end "[lindex $Stack end]$html"
      return ""
    }
    return $html
  }

  # Run a script in the scope of level, and return the HTML it made
  proc Collect {level script} {
    variable Stack
    lappend Stack ""
    try {
      uplevel [expr {$level + 1}] $script
    } finally {
      set html [lindex $Stack end]
      set Stack [lrange $Stack 0 end-1]
    }
    return $html
  }

  # tag NAME ?-attribute value ...? ?- text? ?script?
  proc tag {name args} {
    variable Void
    if {![regexp {^[A-Za-z][A-Za-z0-9-]*$} $name]} {
      return -code error -errorcode {TRAILS HTML} "invalid tag \"$name\""
    }
    set attrs {}
    set content ""
    set n [llength $args]
    for {set i 0} {$i < $n} {incr i} {
      set a [lindex $args $i]
      if {$a eq "-"} {
        if {$i != $n - 2} {
          return -code error -errorcode {TRAILS HTML} "$name: the text must be the last argument, after -"
        }
        set content [escape [lindex $args end]]
        break
      }
      if {[string match -* $a] && $i + 1 < $n} {
        lappend attrs $a [lindex $args [incr i]]
        continue
      }
      if {$i != $n - 1} {
        return -code error -errorcode {TRAILS HTML} "$name: expected -attribute value, - text or a script, got \"$a\""
      }
      set content [Collect 1 $a]
    }
    set html "<$name[attrs $attrs]>"
    if {$name ni $Void} {
      append html "$content</$name>"
    } elseif {$content ne ""} {
      return -code error -errorcode {TRAILS HTML} "$name has no content"
    }
    Emit $html
  }

  # Text, escaped
  proc t {args} {
    Emit [escape [join $args ""]]
  }

  # HTML as it is
  proc raw {args} {
    Emit [join $args ""]
  }

  # The hidden input with the CSRF token of the request (in a form)
  proc csrf {req} {
    set t [::trails::csrf::token $req]
    if {$t ne ""} { tag input -type hidden -name _csrf -value $t }
  }

  proc comment {text} {
    Emit "<!-- [string map {-- {- -}} $text] -->"
  }

  proc doctype {} {
    Emit "<!doctype html>\n"
  }

  # The HTML of a script, even inside a tag
  proc capture {script} {
    Collect 1 $script
  }

  # A whole page:
  # document ?-title T? ?-lang L? ?-css {URL ...}? ?-js {URL ...}? ?-head SCRIPT?
  #          ?-body-attrs {-class x ...}? SCRIPT
  proc document {args} {
    set script [lindex $args end]
    set opts [dict merge {-title "" -lang en -css {} -js {} -head "" -body-attrs {}} [lrange $args 0 end-1]]
    set head [Collect 1 [dict get $opts -head]]
    set body [Collect 1 $script]
    set html "<!doctype html>\n<html[attrs [list -lang [dict get $opts -lang]]]><head><meta charset=\"utf-8\">"
    append html {<meta name="viewport" content="width=device-width, initial-scale=1">}
    if {[dict get $opts -title] ne ""} {
      append html "<title>[escape [dict get $opts -title]]</title>"
    }
    foreach css [dict get $opts -css] {
      append html "<link[attrs [list -rel stylesheet -href $css]]>"
    }
    append html $head "</head><body[attrs [dict get $opts -body-attrs]]>" $body
    foreach js [dict get $opts -js] {
      append html "<script[attrs [list -src $js]]></script>"
    }
    append html "</body></html>"
    Emit $html
  }

  # the tags, as commands of ::trails::html::tags (imported here too)
  namespace eval tags {}
  foreach name $Tags {
    interp alias {} ::trails::html::tags::$name {} ::trails::html::tag $name
  }
  namespace eval tags { namespace export * }
  namespace import tags::*
  namespace export {*}$Tags
}
