# Dev mode: a supervisor process that runs the server in a child process
# and starts it again when a source file changes. The supervisor does not
# listen on the port, so the new server finds it free.
namespace eval ::trails::dev {

  variable child ""
  variable mtimes {}
  variable interval 1000
  variable cmd {}

  # what is watched: .tcl, .yaml and .sql files below these directories.
  # Templates and public files are read on each request: no restart
  variable dirs {./app/conf ./app/controllers ./app/domain ./app/services ./app/filters ./app/handlers ./app/views ./app/migrations ./.tcl/trails}
  variable files {./app.tcl}

  proc scan {} {
    variable dirs
    variable files
    set result {}
    foreach f $files {
      if {[file isfile $f]} {
        dict set result $f [file mtime $f]
      }
    }
    foreach d $dirs {
      foreach f [find $d] {
        dict set result $f [file mtime $f]
      }
    }
    return $result
  }

  proc find {dir} {
    set result {}
    if {![file isdirectory $dir]} { return $result }
    foreach f [glob -nocomplain -directory $dir -types f *.tcl *.yaml *.yml *.sql] {
      lappend result $f
    }
    foreach d [glob -nocomplain -directory $dir -types d *] {
      if {[file tail $d] in {.git tests}} { continue }
      lappend result {*}[find $d]
    }
    return $result
  }

  proc start {} {
    variable child
    variable cmd
    # the server exits when the supervisor is gone (see watch_parent)
    set ::env(TRAILS_DEV_PARENT) [pid]
    set child [exec {*}$cmd >@stdout 2>@stderr &]
    puts "::> trails dev: server started (pid $child)"
  }

  proc stop {} {
    variable child
    if {$child eq ""} { return }
    catch {exec kill $child}
    # wait for it to exit, so the port is free
    for {set i 0} {$i < 50} {incr i} {
      if {[catch {exec kill -0 $child}]} { break }
      after 100
    }
    catch {exec kill -9 $child}
    set child ""
  }

  proc restart {changed} {
    puts "::> trails dev: [join $changed {, }] changed, restarting"
    stop
    start
  }

  proc check {} {
    variable mtimes
    variable interval
    set now [scan]
    set changed {}
    dict for {f t} $now {
      if {![dict exists $mtimes $f] || [dict get $mtimes $f] != $t} {
        lappend changed $f
      }
    }
    foreach f [dict keys $mtimes] {
      if {![dict exists $now $f]} {
        lappend changed $f
      }
    }
    set mtimes $now
    if {[llength $changed]} {
      restart $changed
    }
    after $interval ::trails::dev::check
  }

  # In the server started by the supervisor: exit when the supervisor
  # is gone (killed by a signal, it cannot stop its child)
  proc watch_parent {} {
    if {![info exists ::env(TRAILS_DEV_PARENT)] || $::env(TRAILS_DEV_PARENT) eq ""} {
      return
    }
    set ppid $::env(TRAILS_DEV_PARENT)
    if {[file isdirectory /proc]} {
      set alive [file isdirectory /proc/$ppid]
    } else {
      set alive [expr {![catch {exec kill -0 $ppid}]}]
    }
    if {!$alive} {
      puts "::> trails dev: the supervisor is gone, stopping"
      exit 0
    }
    after 1000 ::trails::dev::watch_parent
  }

  # Run the server command (a list: the program and its arguments) until
  # the supervisor is stopped
  proc supervise {command} {
    variable cmd
    variable mtimes
    variable interval
    set cmd $command
    set mtimes [scan]
    start
    after $interval ::trails::dev::check
    vwait ::trails::dev::forever
  }
}
