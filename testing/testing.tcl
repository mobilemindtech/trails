package require tcltest

# Helpers for the tests of an application.
#
#   package require trails
#   ::trails::testing::boot                  ;# env test, database, migrations, routes
#   set resp [::trails::testing::request GET /person -accept application/json]
#   dict get $resp status
#
# The requests go through the filters, the routes and the interceptors of
# tfast, without a server.
namespace eval ::trails::testing {

  variable booted 0

  namespace export boot request reset_database mails clear_mails run_jobs

  # Start the application in the environment test (once per interpreter)
  # args: -config FILE -env ENV -migrate 0|1
  proc boot {args} {
    variable booted
    if {$booted} { return }
    set opts [dict merge {-config "" -env test -migrate 1} $args]
    ::trails::configs::setenv [dict get $opts -env]
    if {![info exists ::env(TRAILS_LOG_LEVEL)]} {
      set ::env(TRAILS_LOG_LEVEL) warn
    }
    ::trails::app::boot -config [dict get $opts -config] -migrate [dict get $opts -migrate] -quiet 1
    set booted 1
  }

  # The messages sent (mail transport test), and to forget them
  proc mails {} {
    ::trails::mail::deliveries
  }

  proc clear_mails {} {
    ::trails::mail::clear
  }

  # Run the jobs that are due (when jobs.mode is not inline). Returns how many
  proc run_jobs {} {
    set n 0
    while {[::trails::jobs::work_once]} { incr n }
    return $n
  }

  # Delete the rows of the tables of the models (not the migrations'), and
  # the jobs
  proc reset_database {args} {
    set tables $args
    if {![llength $tables]} {
      foreach cls [models] {
        lappend tables [[$cls domain] table]
      }
      # (the table exists once a job was kept)
      if {![catch {$::tcldb::ds select {select 1 from trails_jobs where 1 = 0}}]} {
        lappend tables trails_jobs
      }
    }
    foreach t $tables {
      $::tcldb::ds exec "DELETE FROM $t"
      # the ids start again from 1
      if {[$::tcldb::ds driver] eq "sqlite3"} {
        catch {$::tcldb::ds exec {DELETE FROM sqlite_sequence WHERE name = :t} [dict create t $t]}
      }
    }
  }

  proc models {} {
    set result {}
    set queue [info class subclasses ::tcldb::record::DBModel]
    while {[llength $queue]} {
      set queue [lassign $queue cls]
      lappend queue {*}[info class subclasses $cls]
      if {"tcldb_model_config" in [info object methods $cls]} {
        lappend result $cls
      }
    }
    return $result
  }

  # Answer a request: METHOD PATH ?options?
  #   -form DICT      urlencoded form
  #   -json TEXT      JSON body
  #   -body BYTES     body (with -content-type)
  #   -content-type T
  #   -accept T       Accept header
  #   -headers DICT
  #   -csrf 0         without the CSRF token (it goes with POST, PUT, PATCH
  #                   and DELETE, as from a page of the site)
  # Returns the response, a dict: status headers body kind ctype error
  proc request {method path args} {
    set opts [dict merge {-form {} -json {} -body {} -content-type {} -accept {} -headers {} -csrf 1} $args]
    set headers {}
    dict for {k v} [dict get $opts -headers] {
      dict set headers [string tolower $k] $v
    }
    # the CSRF token a page would have given (-csrf 0: without it)
    if {[string toupper $method] in {POST PUT PATCH DELETE} && [dict get $opts -csrf]
        && [::trails::csrf::enabled] && ![dict exists $headers x-csrf-token]} {
      set session ""
      if {[::trails::auth::enabled]} {
        set cookies [::tfast::http::parse_cookies [dict getdef $headers cookie ""]]
        set session [dict getdef $cookies $::trails::auth::cookie ""]
      }
      set t [::trails::csrf::token_for $session]
      dict set headers x-csrf-token $t
      dict set headers cookie [string trimleft "[dict getdef $headers cookie ""]; csrf=$t" "; "]
    }
    set body [dict get $opts -body]
    set ctype [dict get $opts -content-type]
    if {[dict size [dict get $opts -form]]} {
      set body [form_encode [dict get $opts -form]]
      set ctype application/x-www-form-urlencoded
    } elseif {[dict get $opts -json] ne ""} {
      set body [dict get $opts -json]
      set ctype application/json
    }
    if {$ctype ne ""} {
      dict set headers content-type $ctype
    }
    if {[dict get $opts -accept] ne ""} {
      dict set headers accept [dict get $opts -accept]
    }
    set body [encoding convertto utf-8 $body]
    dict set headers content-length [string length $body]

    set target $path
    set query {}
    if {[set i [string first ? $path]] >= 0} {
      foreach pair [split [string range $path [expr {$i + 1}] end] &] {
        # the value is what follows the first = (it can have others)
        set eq [string first = $pair]
        if {$eq < 0} {
          set k $pair
          set v ""
        } else {
          set k [string range $pair 0 [expr {$eq - 1}]]
          set v [string range $pair [expr {$eq + 1}] end]
        }
        dict set query [url_decode $k] [url_decode $v]
      }
      set path [string range $path 0 [expr {$i - 1}]]
    }

    set req [::tfast::http::new_request [dict create \
      method $method path $path target $target query $query \
      headers $headers body $body remote 127.0.0.1]]
    ::tfast::http::filter_and_dispatch $req
  }

  # Run every *.test below dir, each in its own process, and print the
  # totals. args: ?-file GLOB? and options of tcltest (-match, -verbose...).
  # Returns 0, or 1 when a test failed
  proc run_all {dir args} {
    set pattern *.test
    set rest {}
    foreach {k v} $args {
      if {$k eq "-file"} { set pattern $v } else { lappend rest $k $v }
    }
    set files [lsort [find_tests $dir $pattern]]
    set totals [dict create Total 0 Passed 0 Skipped 0 Failed 0]
    set failed_files {}
    foreach f $files {
      puts "==== $f"
      set rc [catch {exec [info nameofexecutable] $f {*}$rest 2>@1} out]
      puts $out
      set found [regexp {Total\s+(\d+)\s+Passed\s+(\d+)\s+Skipped\s+(\d+)\s+Failed\s+(\d+)} $out -> t p s fl]
      if {$found} {
        foreach k {Total Passed Skipped Failed} v [list $t $p $s $fl] {
          dict incr totals $k $v
        }
      }
      if {!$found || $fl > 0} {
        lappend failed_files $f
        if {!$found} { dict incr totals Failed }
      }
    }
    puts "\nall:\tTotal\t[dict get $totals Total]\tPassed\t[dict get $totals Passed]\tSkipped\t[dict get $totals Skipped]\tFailed\t[dict get $totals Failed]"
    if {[llength $failed_files]} {
      puts "failed: [join $failed_files {, }]"
      return 1
    }
    return 0
  }

  proc find_tests {dir pattern} {
    set result [glob -nocomplain -directory $dir -types f $pattern]
    foreach d [glob -nocomplain -directory $dir -types d *] {
      lappend result {*}[find_tests $d $pattern]
    }
    return $result
  }

  # The value of a header of a response, in any case
  proc header {resp name} {
    foreach {k v} [dict get $resp headers] {
      if {[string equal -nocase $k $name]} {
        return $v
      }
    }
    return ""
  }

  proc form_encode {d} {
    set pairs {}
    dict for {k v} $d {
      lappend pairs "[url_encode $k]=[url_encode $v]"
    }
    join $pairs &
  }

  proc url_encode {s} {
    set out ""
    foreach b [split [encoding convertto utf-8 $s] ""] {
      if {[string is alnum -strict $b] && [scan $b %c] < 128 || $b in {. _ ~ -}} {
        append out $b
      } else {
        append out [format %%%02X [scan $b %c]]
      }
    }
    return $out
  }

  proc url_decode {s} {
    set s [string map {+ " "} $s]
    encoding convertfrom utf-8 [subst -nocommands -novariables [regsub -all {%([0-9A-Fa-f]{2})} $s {\\u00\1}]]
  }
}
