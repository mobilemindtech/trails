# A small Redis (or Valkey) client: the RESP protocol over a socket, one
# connection per thread (each worker has its own), opened at the first
# command and opened again once when it fails.
#
#   set r [::trails::redis::connect host localhost port 6379 password "" db 0]
#   ::trails::redis::call $r SET k v EX 60
#   ::trails::redis::call $r GET k            ;# the value, or "" (nil)
#
# A reply of error is a Tcl error with the code {TRAILS REDIS reply}; a
# connection that fails, {TRAILS REDIS io}.
namespace eval ::trails::redis {

  # name -> {cfg chan}
  variable Conns {}

  # A name for the configuration (host, port, password, db, timeout ms)
  proc connect {args} {
    variable Conns
    set cfg [dict merge {host localhost port 6379 password "" db 0 timeout 5000} $args]
    set name [join [list [dict get $cfg host] [dict get $cfg port] [dict get $cfg db]] :]
    if {![dict exists $Conns $name]} {
      dict set Conns $name [dict create cfg $cfg chan ""]
    }
    return $name
  }

  proc call {name args} {
    variable Conns
    for {set try 0} {$try < 2} {incr try} {
      set chan [Chan $name]
      if {![catch {Send $chan $args; Read $chan} reply opts]} {
        return $reply
      }
      if {[lindex [dict get $opts -errorcode] 2] eq "reply"} {
        return -options $opts $reply
      }
      # the connection: close it, and once more with a new one
      catch {close $chan}
      dict set Conns $name chan ""
      if {$try == 1} {
        return -code error -errorcode {TRAILS REDIS io} "redis: $reply"
      }
    }
  }

  proc close_all {} {
    variable Conns
    dict for {name c} $Conns {
      catch {close [dict get $c chan]}
      dict set Conns $name chan ""
    }
  }

  proc Chan {name} {
    variable Conns
    set c [dict get $Conns $name]
    if {[dict get $c chan] ne ""} { return [dict get $c chan] }
    set cfg [dict get $c cfg]
    set chan [Open [dict get $cfg host] [dict get $cfg port] [dict get $cfg timeout]]
    dict set Conns $name chan $chan
    try {
      if {[dict get $cfg password] ne ""} {
        Send $chan [list AUTH [dict get $cfg password]]
        Read $chan
      }
      if {[dict get $cfg db] ne "" && [dict get $cfg db] != 0} {
        Send $chan [list SELECT [dict get $cfg db]]
        Read $chan
      }
    } on error {err opts} {
      catch {close $chan}
      dict set Conns $name chan ""
      return -options $opts $err
    }
    return $chan
  }

  # A socket, connected in at most timeout ms
  proc Open {host port timeout} {
    if {[catch {socket -async $host $port} chan]} {
      return -code error -errorcode {TRAILS REDIS io} "redis: $host:$port: $chan"
    }
    set var ::trails::redis::Ready$chan
    set $var ""
    fileevent $chan writable [list set $var ok]
    set timer [after $timeout [list set $var timeout]]
    vwait $var
    after cancel $timer
    fileevent $chan writable {}
    set state [set $var]
    unset $var
    set err [fconfigure $chan -error]
    if {$state ne "ok" || $err ne ""} {
      catch {close $chan}
      return -code error -errorcode {TRAILS REDIS io} \
        "redis: $host:$port: [expr {$err ne "" ? $err : "timeout"}]"
    }
    fconfigure $chan -translation binary -blocking 1 -buffering full
    return $chan
  }

  proc Send {chan words} {
    set out "*[llength $words]\r\n"
    foreach w $words {
      set b [encoding convertto utf-8 $w]
      append out "\$[string length $b]\r\n$b\r\n"
    }
    puts -nonewline $chan $out
    flush $chan
  }

  proc Line {chan} {
    if {[gets $chan line] < 0} {
      return -code error -errorcode {TRAILS REDIS io} "the connection was closed"
    }
    string range $line 0 end-1
  }

  # A reply: a string, an integer, a list; nil is ""
  proc Read {chan} {
    set line [Line $chan]
    set rest [string range $line 1 end]
    switch -- [string index $line 0] {
      + { return $rest }
      - { return -code error -errorcode {TRAILS REDIS reply} "redis: $rest" }
      : { return $rest }
      $ {
        if {$rest < 0} { return "" }
        set data [read $chan [expr {$rest + 2}]]
        return [encoding convertfrom utf-8 [string range $data 0 end-2]]
      }
      * {
        if {$rest < 0} { return "" }
        set out {}
        for {set i 0} {$i < $rest} {incr i} { lappend out [Read $chan] }
        return $out
      }
      default {
        return -code error -errorcode {TRAILS REDIS io} "a reply of an unknown kind: $line"
      }
    }
  }
}
