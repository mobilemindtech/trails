# trails create NAME: a new application, from templates/app
#
#   trails create myapp ?-dir PARENT? ?-title TITLE? ?-force?
#
# In the files, @@NAME@@ is the name, @@TITLE@@ the title and @@SECRET@@ a
# random secret of dev (auth.secret); the file "gitignore" is .gitignore.
namespace eval ::trails::create {

  namespace export app

  proc app {name args} {
    set o [dict merge [dict create -dir . -title "" -force 0 -quiet 0] $args]
    if {![regexp {^[A-Za-z][A-Za-z0-9_-]*$} $name]} {
      return -code error -errorcode {TRAILS CREATE} \
        "bad name \"$name\": letters, digits, _ and -, starting with a letter"
    }
    set dst [file normalize [file join [dict get $o -dir] $name]]
    if {[file exists $dst] && [llength [glob -nocomplain -directory $dst * .*]] > 2
        && ![string is true -strict [dict get $o -force]]} {
      return -code error -errorcode {TRAILS CREATE} "$dst exists and is not empty (-force to write in it)"
    }
    set title [dict get $o -title]
    if {$title eq ""} { set title [Title $name] }
    set map [list @@NAME@@ $name @@TITLE@@ $title @@SECRET@@ [Secret]]
    set src [file join $::trails::home templates app]
    set files [Copy $src $dst $map]
    file attributes [file join $dst app.tcl] -permissions u+x
    if {![dict get $o -quiet]} {
      foreach f $files { puts "::> create [file join $name $f]" }
      puts "\n::> $name is ready:\n\n  cd [file join [dict get $o -dir] $name]\n  ./app.tcl dev        # http://localhost:3000\n  ./app.tcl test\n"
    }
    return $dst
  }

  # my-app -> My App
  proc Title {name} {
    join [lmap w [split [string map {_ " " - " "} $name] " "] { string totitle $w }] " "
  }

  proc Secret {} {
    set s ""
    if {![catch {open /dev/urandom rb} fd]} {
      binary scan [read $fd 24] H* s
      close $fd
    } else {
      for {set i 0} {$i < 24} {incr i} { append s [format %02x [expr {int(rand() * 256)}]] }
    }
    return dev-$s
  }

  # The files of src in dst (the placeholders replaced): their paths
  proc Copy {src dst map {rel ""}} {
    set out {}
    file mkdir [file join $dst $rel]
    foreach f [lsort [glob -nocomplain -directory [file join $src $rel] -tails * .*]] {
      if {$f in {. ..}} { continue }
      set r [expr {$rel eq "" ? $f : [file join $rel $f]}]
      if {[file isdirectory [file join $src $r]]} {
        lappend out {*}[Copy $src $dst $map $r]
        continue
      }
      set target [expr {$f eq "gitignore" ? [file join [file dirname $r] .gitignore] : $r}]
      set target [string trimleft [string map {./ ""} $target] /]
      set in [open [file join $src $r] r]
      fconfigure $in -encoding utf-8
      set text [read $in]
      close $in
      set fd [open [file join $dst $target] w]
      fconfigure $fd -encoding utf-8
      puts -nonewline $fd [string map $map $text]
      close $fd
      lappend out $target
    }
    return $out
  }
}
