package require logger

# Hooks of the life of the application, and the signals that stop it.
#
#   app/bootstrap.tcl:
#
#   trails::on boot {
#     # each interpreter (the main one and each worker), after the
#     # configuration, the database and the files of app/, before the routes
#   }
#   trails::on start {
#     # once, in the main process, before it serves (not in tests)
#   }
#   trails::on stop {
#     # each interpreter, when the server stops (SIGTERM, SIGINT, tfast stop)
#   }
#
# The scripts run in the global namespace, in the order they were added.
# An error in boot or start stops the application; one in stop is logged.
namespace eval ::trails::lifecycle {

  variable log [logger::init ::trails::lifecycle]
  variable hooks {boot {} start {} stop {}}
  variable ran {}

  proc on {event script} {
    variable hooks
    if {![dict exists $hooks $event]} {
      return -code error -errorcode {TRAILS LIFECYCLE} "unknown event $event: use boot, start or stop"
    }
    dict lappend hooks $event $script
    return
  }

  # Run the hooks of an event (once per interpreter)
  proc run {event} {
    variable hooks
    variable ran
    variable log
    if {$event in $ran} { return }
    lappend ran $event
    foreach script [dict get $hooks $event] {
      if {$event eq "stop"} {
        if {[catch {uplevel #0 $script} err opts]} {
          ${log}::error "stop: [dict get $opts -errorinfo]"
        }
      } else {
        uplevel #0 $script
      }
    }
  }

  proc reset {} {
    variable hooks {boot {} start {} stop {}}
    variable ran {}
  }

  # ---- signals: SIGTERM and SIGINT stop the server gracefully.
  # They are blocked in the main thread before the workers are created (the
  # threads inherit the mask) and polled with sigtimedwait, so no Tcl runs
  # in a signal handler. Without libc's sigtimedwait (macOS), nothing
  # changes: the signals kill the process as before.

  variable signals_ready 0
  variable sigset ""

  proc watch_signals {on_signal} {
    variable signals_ready
    variable sigset
    if {$signals_ready} { return 1 }
    if {[catch {
      package require tjit
      tjit::ffi::lib trails_libc {libc.so.6 libc.so}
      tjit::ffi::struct trails_timespec {sec:long nsec:long}
      tjit::ffi::func trails_libc sigemptyset {set:bytes[128]:out} int
      tjit::ffi::func trails_libc sigaddset {set:bytes[128]:inout sig:int} int
      tjit::ffi::func trails_libc pthread_sigmask {how:int set:bytes oldset:pointer} int
      tjit::ffi::func trails_libc sigtimedwait {set:bytes info:pointer ts:struct.trails_timespec} int
      sigemptyset set
      sigaddset set 2
      sigaddset set 15
      if {[pthread_sigmask 0 $set NULL] != 0} {
        error "pthread_sigmask failed"
      }
      set sigset $set
    } err]} {
      ${::trails::lifecycle::log}::debug "signals are not watched: $err"
      return 0
    }
    set signals_ready 1
    after 250 [list ::trails::lifecycle::PollSignals $on_signal]
    return 1
  }

  proc PollSignals {on_signal} {
    variable sigset
    set n [sigtimedwait $sigset NULL {sec 0 nsec 0}]
    if {$n > 0} {
      ${::trails::lifecycle::log}::info "signal [expr {$n == 15 ? "SIGTERM" : $n == 2 ? "SIGINT" : $n}]: stopping"
      uplevel #0 $on_signal
      return
    }
    after 250 [list ::trails::lifecycle::PollSignals $on_signal]
  }
}

namespace eval ::trails {
  proc on {event script} {
    tailcall ::trails::lifecycle::on $event $script
  }
  namespace export on
}

# Events: what happened (a job done, a mail sent), for whoever wants to know
# (metrics, logs, the application). The subscribers are of the interpreter
# (each worker has its own); an error in one goes to the log.
#
#   ::trails::events::on job.done {apply {{data} { ... }}}
#   ::trails::events::emit job.done [dict create job ::jobs::Clean ms 12]
#
# The events of trails:
#   job.done    {job ms}          job.failed {job ms error stack}
#   mail.sent   {to subject ms}   mail.failed {to subject ms error}
namespace eval ::trails::events {

  variable Subs {}
  variable log [logger::init ::trails::events]

  namespace export on emit off

  # (the same command twice is one subscription)
  proc on {event cmd} {
    variable Subs
    if {$cmd ni [dict getdef $Subs $event {}]} {
      dict lappend Subs $event $cmd
    }
    return
  }

  proc off {event cmd} {
    variable Subs
    if {[dict exists $Subs $event]} {
      dict set Subs $event [lsearch -all -inline -not -exact [dict get $Subs $event] $cmd]
    }
    return
  }

  proc emit {event data} {
    variable Subs
    if {![dict exists $Subs $event]} { return }
    foreach cmd [dict get $Subs $event] {
      if {[catch {{*}$cmd $data} err]} {
        variable log
        ${log}::warn "event $event, $cmd: $err"
      }
    }
  }
}
