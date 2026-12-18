# The thread of a process that listens to Redis (pubsub.store redis) and
# hands each message to the workers with subscribers. It connects again,
# every second, when the connection fails.
namespace eval ::trails::pubsub::listener {

  variable Cfg {}
  variable Prefix ""
  variable Chan ""
  variable Stopped 0

  proc start {cfg prefix} {
    variable Cfg $cfg
    variable Prefix $prefix
    Connect
  }

  proc Connect {} {
    variable Cfg
    variable Prefix
    variable Chan
    variable Stopped
    if {$Stopped} return
    tsv::set trails_pubsub ready 0
    try {
      set Chan [::trails::redis::Open [dict get $Cfg host] [dict get $Cfg port] [dict get $Cfg timeout]]
      if {[dict get $Cfg password] ne ""} {
        ::trails::redis::Send $Chan [list AUTH [dict get $Cfg password]]
        ::trails::redis::Read $Chan
      }
      ::trails::redis::Send $Chan [list PSUBSCRIBE $Prefix*]
      ::trails::redis::Read $Chan
      fileevent $Chan readable [namespace code Readable]
      tsv::set trails_pubsub ready 1
    } on error {err} {
      Drop
      after 1000 [namespace code Connect]
    }
  }

  proc Readable {} {
    variable Chan
    variable Prefix
    if {[catch {::trails::redis::Read $Chan} reply]} {
      Drop
      after 1000 [namespace code Connect]
      return
    }
    lassign $reply kind pattern channel message
    if {$kind ne "pmessage"} return
    set topic [string range $channel [string length $Prefix] end]
    foreach key [tsv::array names trails_pubsub threads,*] {
      set tid [string range $key 8 end]
      if {[thread::exists $tid]} {
        thread::send -async $tid [list ::trails::pubsub::Deliver $topic $message]
      } else {
        catch {tsv::unset trails_pubsub $key}
      }
    }
  }

  proc Drop {} {
    variable Chan
    if {$Chan ne ""} {
      catch {fileevent $Chan readable {}}
      catch {close $Chan}
      set Chan ""
    }
    tsv::set trails_pubsub ready 0
  }

  proc stop {} {
    variable Stopped 1
    foreach id [after info] { after cancel $id }
    Drop
  }
}
