# Messages between the workers of the server (the threads of a process) and,
# with Redis, between processes: the broadcast of websockets, warnings that a
# cache is stale, anything an application wants to tell every worker.
#
# pubsub:
#   store: process         # process (default: the workers of this process)
#                          # or redis (every process with the same redis)
#   redis: {host: localhost, port: 6379, password: "", db: 0, prefix: "trails:pubsub:"}
#
#   ::trails::pubsub::subscribe prices {apply {{topic message} { ... }}}
#   ::trails::pubsub::publish prices {usd 5.42}
#
# A subscriber is called in the thread that subscribed, with the topic and
# the message, for each message published after it subscribed, in any
# worker (and any process, with redis); the worker that publishes gets it
# too. Delivery is asynchronous and at most once: a message published while
# a process is not connected to Redis is lost for that process.
namespace eval ::trails::pubsub {

  namespace import ::trails::configs::config

  variable log [logger::init ::trails::pubsub]
  # of this thread: topic -> {cmd ...}
  variable Subs {}
  # {kind conn prefix}
  variable Store ""
  # the id of this thread among the processes: pid:thread
  variable Me ""

  proc cfg {key {default ""}} {
    config getdef pubsub $key $default
  }

  proc me {} {
    variable Me
    if {$Me eq ""} { set Me [pid]:[thread::id] }
    return $Me
  }

  proc Topic {topic} {
    if {$topic eq "" || [regexp {[\s\x00-\x1f*?\[\]]} $topic]} {
      return -code error -errorcode {TRAILS PUBSUB} "bad topic \"$topic\""
    }
    return $topic
  }

  proc subscribe {topic cmd} {
    variable Subs
    Topic $topic
    if {$cmd ni [dict getdef $Subs $topic {}]} {
      dict lappend Subs $topic $cmd
    }
    # this thread gets the messages of the others
    tsv::set trails_pubsub threads,[thread::id] 1
    Listen
    return
  }

  proc unsubscribe {topic {cmd ""}} {
    variable Subs
    if {![dict exists $Subs $topic]} return
    if {$cmd eq ""} {
      dict unset Subs $topic
    } else {
      set left [lsearch -all -inline -exact -not [dict get $Subs $topic] $cmd]
      if {[llength $left]} { dict set Subs $topic $left } else { dict unset Subs $topic }
    }
    return
  }

  proc topics {} {
    variable Subs
    dict keys $Subs
  }

  # Sends a message to the subscribers of the topic in every worker
  proc publish {topic message} {
    Topic $topic
    lassign [StoreOf] kind conn prefix
    if {$kind eq "redis"} {
      # every process gets it from Redis, this one too
      ::trails::redis::call $conn PUBLISH $prefix$topic $message
    } else {
      Fanout $topic $message
    }
    return
  }

  # To every thread of this process with subscribers (this one at once)
  proc Fanout {topic message} {
    set self [thread::id]
    foreach key [tsv::array names trails_pubsub threads,*] {
      set tid [string range $key 8 end]
      if {$tid eq $self} continue
      if {![thread::exists $tid]} {
        catch {tsv::unset trails_pubsub $key}
        continue
      }
      thread::send -async $tid [list ::trails::pubsub::Deliver $topic $message]
    }
    if {[tsv::exists trails_pubsub threads,$self]} {
      Deliver $topic $message
    }
  }

  # Calls the subscribers of this thread
  proc Deliver {topic message} {
    variable Subs
    variable log
    foreach cmd [dict getdef $Subs $topic {}] {
      if {[catch {{*}$cmd $topic $message} err opts]} {
        ${log}::error "subscriber of $topic: [dict get $opts -errorinfo]"
      }
    }
  }

  proc StoreOf {} {
    variable Store
    if {$Store ne ""} { return $Store }
    set kind [cfg store process]
    switch $kind {
      process { set Store [list process] }
      redis {
        set r [cfg redis {}]
        set conn [::trails::redis::connect {*}[dict remove $r prefix]]
        set Store [list redis $conn [dict getdef $r prefix trails:pubsub:]]
      }
      default {
        return -code error -errorcode {TRAILS PUBSUB} "unknown pubsub.store \"$kind\": process or redis"
      }
    }
    return $Store
  }

  # With redis: one thread of the process listens (PSUBSCRIBE prefix*) and
  # hands the messages to the workers
  proc Listen {} {
    lassign [StoreOf] kind conn prefix
    if {$kind ne "redis"} return
    tsv::lock trails_pubsub {
      if {![tsv::exists trails_pubsub listener]
          || ![thread::exists [tsv::get trails_pubsub listener]]} {
        set r [cfg redis {}]
        set cfg [dict merge {host localhost port 6379 password "" timeout 5000} [dict remove $r prefix db]]
        set tid [thread::create]
        thread::send $tid [list set ::auto_path $::auto_path]
        thread::send $tid [list source [file join $::trails::home session redis.tcl]]
        thread::send $tid [list source [file join $::trails::home pubsub listener.tcl]]
        thread::send -async $tid [list ::trails::pubsub::listener::start $cfg $prefix]
        tsv::set trails_pubsub listener $tid
      }
    }
  }

  # Ready to get messages (redis: subscribed), or a timeout in ms: for tests
  # and for a start that must not lose the first messages
  proc wait_ready {{timeout 5000}} {
    lassign [StoreOf] kind
    if {$kind ne "redis"} { return 1 }
    set end [expr {[clock milliseconds] + $timeout}]
    while {[clock milliseconds] < $end} {
      if {[tsv::exists trails_pubsub ready] && [tsv::get trails_pubsub ready]} { return 1 }
      after 20
    }
    return 0
  }

  # Ends the listener (a stop, a test)
  proc stop {} {
    if {[tsv::exists trails_pubsub listener]} {
      set tid [tsv::get trails_pubsub listener]
      catch {tsv::unset trails_pubsub listener}
      catch {tsv::unset trails_pubsub ready}
      if {[thread::exists $tid]} {
        catch {thread::send $tid ::trails::pubsub::listener::stop}
        catch {thread::release $tid}
      }
    }
  }

  proc reset {} {
    variable Store ""
    variable Subs {}
    stop
    foreach key [tsv::array names trails_pubsub threads,*] { catch {tsv::unset trails_pubsub $key} }
  }
}
