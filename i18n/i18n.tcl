package require yaml
package require huddle

# Internationalization: the messages of each locale, the locale of each
# request, plurals and the format of numbers and dates.
#
# i18n:
#   default: pt-BR          # the locale when nothing else says (default en)
#   locales: [pt-BR, en]    # those the site offers (default: the default)
#   dir: ./app/i18n         # <locale>.yaml: pt-BR.yaml, en.yaml...
#   param: lang             # ?lang=en changes the locale (and keeps it in
#   cookie: lang            # this cookie); else the cookie, else the
#                           # Accept-Language of the browser
#   timezone: :America/Sao_Paulo   # of the dates (default: the server's)
#
# app/i18n/pt-BR.yaml:
#   cart:
#     empty: Seu carrinho está vazio
#     items:
#       one: "{count} item"
#       other: "{count} itens"
#   status:
#     pending: Pendente
#
#   ::trails::i18n::t cart.empty
#   ::trails::i18n::t cart.items -count 3        ;# 3 itens
#   ::trails::i18n::t greeting name Ana          ;# "Olá, {name}"
#   my t cart.empty                              ;# in a controller
#   {{t.cart.empty}}                             ;# in a template
#   {{order.status|t:"status."}}                 ;# a key in a value
#   {{order.total|number:"2"}} {{order.created_at|date}}
#
# A locale falls back to its language (pt-BR to pt), then to the default
# locale; a key that is in none is shown as it is.
namespace eval ::trails::i18n {

  namespace import ::trails::configs::config

  namespace export t with current locales

  # locale -> flat dict {key message}
  variable Messages {}
  # locale -> flat dict with the fallbacks; locale -> tree (templates)
  variable Flat {}
  variable Tree {}
  # the locale of the request being answered (one at a time per thread)
  variable Current ""
  variable Loaded 0
  variable Dirs {}
  variable log [logger::init ::trails::i18n]

  proc cfg {key default} { config getdef i18n $key $default }

  proc default_locale {} { cfg default en }

  # The locales the site offers
  proc locales {} {
    set l [cfg locales {}]
    if {![llength $l]} { set l [list [default_locale]] }
    return $l
  }

  # The locale of the request being answered, else the default
  proc current {} {
    variable Current
    expr {$Current eq "" ? [default_locale] : $Current}
  }

  # Run script with the locale (a job, a mail, a test)
  proc with {locale script} {
    variable Current
    set old $Current
    set Current $locale
    try {
      uplevel 1 $script
    } finally {
      set Current $old
    }
  }

  # ---- the messages

  # A directory of <locale>.yaml files (trails, the plugins and the
  # application add theirs: the last one wins)
  proc add_dir {dir} {
    variable Dirs
    variable Loaded
    if {$dir ni $Dirs} { lappend Dirs $dir }
    set Loaded 0
  }

  # Messages of a locale, a flat dict {key message} (tests, plugins)
  proc add {locale messages} {
    variable Messages
    Load
    dict set Messages $locale [dict merge [dict getdef $Messages $locale {}] $messages]
    Reset
  }

  proc Reset {} {
    variable Flat
    variable Tree
    set Flat {}
    set Tree {}
  }

  proc Load {} {
    variable Loaded
    variable Messages
    variable Dirs
    if {$Loaded} { return }
    set Loaded 1
    set Messages {}
    set dirs [list [file join $::trails::home i18n] {*}$Dirs [cfg dir ./app/i18n]]
    foreach dir $dirs {
      foreach f [lsort [glob -nocomplain -directory $dir -types f *.yaml]] {
        set locale [file rootname [file tail $f]]
        set fd [open $f r]
        fconfigure $fd -encoding utf-8
        set text [read $fd]
        close $fd
        if {[catch {yaml::yaml2huddle $text} h]} {
          return -code error -errorcode {TRAILS I18N} "$f: $h"
        }
        set flat {}
        Flatten $h "" flat
        dict set Messages $locale [dict merge [dict getdef $Messages $locale {}] $flat]
      }
    }
    Reset
  }

  # The leaves of a YAML mapping as keys with dots
  proc Flatten {h prefix varName} {
    upvar 1 $varName flat
    if {[huddle type $h] eq "mapping"} {
      foreach k [huddle keys $h] {
        Flatten [huddle get $h $k] $prefix$k. flat
      }
    } else {
      dict set flat [string range $prefix 0 end-1] [huddle get_stripped $h]
    }
  }

  # pt-BR -> pt-BR pt <default> <its language>
  proc Chain {locale} {
    set chain [list $locale]
    set lang [lindex [split $locale -_] 0]
    if {$lang ne $locale} { lappend chain $lang }
    set d [default_locale]
    foreach l [list $d [lindex [split $d -_] 0]] {
      if {$l ni $chain} { lappend chain $l }
    }
    return $chain
  }

  # The messages of a locale with its fallbacks: a flat dict
  proc messages {{locale ""}} {
    variable Flat
    variable Messages
    Load
    if {$locale eq ""} { set locale [current] }
    if {![dict exists $Flat $locale]} {
      set d {}
      foreach l [lreverse [Chain $locale]] {
        set d [dict merge $d [dict getdef $Messages $l {}]]
      }
      dict set Flat $locale $d
    }
    dict get $Flat $locale
  }

  # The messages as a tree, for the templates ({{t.cart.empty}})
  proc tree {{locale ""}} {
    variable Tree
    if {$locale eq ""} { set locale [current] }
    if {![dict exists $Tree $locale]} {
      set tree {}
      dict for {k v} [messages $locale] {
        set path [split $k .]
        # a key that is also a branch (a.b and a.b.c) keeps the branch
        if {[catch {dict set tree {*}$path $v}]} { continue }
      }
      dict set Tree $locale $tree
    }
    dict get $Tree $locale
  }

  # Is there a message for the key?
  proc has {key {locale ""}} {
    dict exists [messages $locale] $key
  }

  # The message of a key: t key ?-locale L? ?-count N? ?name value ...?
  # {name} in the message is the value of name; with -count, the key
  # key.one, key.other... of the plural of the locale ({count} too)
  proc t {key args} {
    set locale ""
    set vars {}
    while {[llength $args]} {
      set args [lassign $args a]
      switch -- $a {
        -locale { set args [lassign $args locale] }
        -count { set args [lassign $args n]; dict set vars count $n }
        default { set args [lassign $args v]; dict set vars $a $v }
      }
    }
    if {$locale eq ""} { set locale [current] }
    set msgs [messages $locale]
    set k $key
    if {[dict exists $vars count]} {
      set form [plural $locale [dict get $vars count]]
      foreach c [list $key.$form $key.other $key] {
        if {[dict exists $msgs $c]} { set k $c; break }
      }
    }
    if {![dict exists $msgs $k]} {
      return $key
    }
    set map {}
    dict for {name v} $vars { lappend map "{$name}" $v }
    string map $map [dict get $msgs $k]
  }

  # The plural form of n in a locale: one or other (zero when the
  # messages have it: key.zero)
  variable PluralCmds {}
  proc plural {locale n} {
    variable PluralCmds
    set lang [lindex [split $locale -_] 0]
    if {[dict exists $PluralCmds $locale]} { return [{*}[dict get $PluralCmds $locale] $n] }
    if {[dict exists $PluralCmds $lang]} { return [{*}[dict get $PluralCmds $lang] $n] }
    if {![string is double -strict $n]} { return other }
    switch -- $lang {
      pt - fr { return [expr {abs($n) < 2 && $n == int($n) ? "one" : "other"}] }
      ja - zh - ko { return other }
      default { return [expr {$n == 1 ? "one" : "other"}] }
    }
  }

  # The plural of a language: cmd n returns one, other...
  proc register_plural {lang cmd} {
    variable PluralCmds
    dict set PluralCmds $lang $cmd
  }

  # ---- numbers and dates (format.* of the messages)

  # 1234567.891 -> 1.234.567,89 (pt-BR) or 1,234,567.89 (en)
  proc number {n {decimals 0} {locale ""}} {
    if {![string is double -strict $n]} { return $n }
    set dec [t format.decimal -locale $locale]
    set th [t format.thousands -locale $locale]
    if {$dec eq "format.decimal"} { set dec . }
    if {$th eq "format.thousands"} { set th , }
    set s [format %.${decimals}f [expr {abs($n)}]]
    lassign [split $s .] int frac
    set out ""
    while {[string length $int] > 3} {
      set out $th[string range $int end-2 end]$out
      set int [string range $int 0 end-3]
    }
    set out $int$out
    if {$frac ne ""} { append out $dec$frac }
    if {$n < 0 && [string trim $out "0.,"] ne ""} { set out -$out }
    return $out
  }

  # A date (seconds) in the format format.date (default %Y-%m-%d), or
  # format.datetime; the names of months and days in the locale
  proc date {seconds {kind date} {locale ""}} {
    if {![string is entier -strict $seconds]} { return $seconds }
    if {$locale eq ""} { set locale [current] }
    set fmt [t format.$kind -locale $locale]
    if {$fmt eq "format.$kind"} {
      set fmt [expr {$kind eq "date" ? "%Y-%m-%d" : "%Y-%m-%d %H:%M"}]
    }
    set loc [string tolower [string map {- _} $locale]]
    set tz [cfg timezone ""]
    set tzopt [expr {$tz eq "" ? {} : [list -timezone $tz]}]
    if {[catch {clock format $seconds -format $fmt -locale $loc {*}$tzopt} s]} {
      set s [clock format $seconds -format $fmt {*}$tzopt]
    }
    return $s
  }

  # Filters of the templates: t (a key in a value, with a prefix),
  # number, date and datetime
  proc FilterT {value args} { t [lindex $args 0]$value }
  proc FilterNumber {value args} { number $value [expr {[llength $args] ? [lindex $args 0] : 0}] }
  proc FilterDate {value args} { date $value date }
  proc FilterDatetime {value args} { date $value datetime }

  proc register_filters {} {
    ::SimpleTemplater::registerFilter -filter t -proc ::trails::i18n::FilterT
    ::SimpleTemplater::registerFilter -filter number -proc ::trails::i18n::FilterNumber
    ::SimpleTemplater::registerFilter -filter date -proc ::trails::i18n::FilterDate
    ::SimpleTemplater::registerFilter -filter datetime -proc ::trails::i18n::FilterDatetime
  }

  # ---- the locale of a request

  # The locale a request asks for: ?lang=, the cookie, Accept-Language
  # (the first of the site's locales it takes), else the default
  proc negotiate {req} {
    set offered [locales]
    if {[llength $offered] < 2} { return [lindex $offered 0] }
    set q [::tfast::req query $req [cfg param lang] ""]
    if {[set l [Match $q $offered]] ne ""} { return $l }
    set c [::tfast::req cookies $req [cfg cookie lang] ""]
    if {[set l [Match $c $offered]] ne ""} { return $l }
    set accepted {}
    foreach part [split [::tfast::req header $req accept-language] ,] {
      set fields [split [string trim $part] {;}]
      set tag [string trim [lindex $fields 0]]
      set weight 1.0
      foreach f [lrange $fields 1 end] {
        if {[regexp {^\s*q=([0-9.]+)\s*$} $f -> w] && [string is double -strict $w]} { set weight $w }
      }
      if {$tag ne "" && $weight > 0} { lappend accepted [list $tag $weight] }
    }
    foreach a [lsort -real -decreasing -index 1 $accepted] {
      if {[set l [Match [lindex $a 0] $offered]] ne ""} { return $l }
    }
    default_locale
  }

  # The offered locale of a tag: the same (in any case), else the same
  # language
  proc Match {tag offered} {
    if {$tag eq ""} { return "" }
    foreach l $offered {
      if {[string equal -nocase $l $tag]} { return $l }
    }
    set lang [lindex [split $tag -_] 0]
    foreach l $offered {
      if {[string equal -nocase [lindex [split $l -_] 0] $lang]} { return $l }
    }
    return ""
  }

  # The middleware: the locale in ctx locale and for t; ?lang= keeps it
  # in the cookie
  proc middleware {} {
    dict create enter {req { ::trails::i18n::Enter $req }} leave {{req resp} { ::trails::i18n::Leave $req $resp }}
  }

  proc Enter {req} {
    variable Current
    set Current [negotiate $req]
    ::tfast::req set $req locale $Current
  }

  proc Leave {req resp} {
    variable Current
    set q [::tfast::req query $req [cfg param lang] ""]
    set l [::tfast::req get $req locale]
    set Current ""
    if {$q ne "" && $l ne "" && [string equal -nocase $q $l]
        && [::tfast::req cookies $req [cfg cookie lang] ""] ne $l} {
      set resp [::tfast::resp cookie $resp [cfg cookie lang] $l -maxage [expr {365 * 86400}] -path / -httponly 1]
    }
    return $resp
  }

  proc configure {} {
    variable Loaded
    set Loaded 0
    register_filters
    ::tfast::tfast use * [middleware]
  }
}
