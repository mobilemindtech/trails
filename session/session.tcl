# Sessions: data of a visitor kept in the server between requests (a cart,
# the steps of a form, the flash messages), found by a random id in a cookie.
#
# session:
#   store: memory          # memory (default), database, redis, none, or a
#                          # command of the application (see Store below)
#   cookie: trails_sid
#   ttl: 604800            # seconds without a request before it ends (7 days)
#   max_age: ""            # of the cookie: "" ends it with the browser
#   secure_cookie: false   # true behind HTTPS (default: auth.secure_cookie)
#   samesite: Lax
#   table: trails_session  # store database: made when it does not exist
#   redis: {host: localhost, port: 6379, password: "", db: 0, prefix: "trails:session:"}
#
#   ::trails::session::set cart {3 1 7 2}      ;# my session set cart ... in a controller
#   ::trails::session::get cart {}
#   ::trails::session::flash notice "Product saved"   ;# shown in the next request
#   {% if flash.notice %}<p>{{flash.notice}}</p>{% endif %}
#
# A session is made only when something is written in it: a visitor who
# only reads pages gets no cookie. The id is 32 random bytes; the stores keep
# only its hash (who reads the store cannot take a session). A login changes
# the id (regenerate) and a logout ends the session (destroy).
#
# memory keeps the sessions in the process (all the workers): they end when
# it stops, and two processes do not share them; database and redis keep
# them for every process. Two requests of one session at the same time: the
# last one to end writes its data.
namespace eval ::trails::session {

  namespace import ::trails::configs::config

  namespace export get set unset exists all clear destroy regenerate id flash flash_now flashes

  variable log [logger::init ::trails::session]
  # of the request being answered in this thread
  variable Active 0
  variable Sid ""
  variable Data {}
  variable Loaded 0
  variable Dirty 0
  variable Fresh 0
  variable Gone 0
  variable Old ""
  variable Flash {}
  # the flash of the request before, until it is read
  variable Incoming {}
  # the store: {kind ...}
  variable Store ""
  variable Saves 0

  proc cfg {key {default ""}} {
    config getdef session $key $default
  }

  proc Ttl {} {
    ::set t [cfg ttl 604800]
    expr {[string is integer -strict $t] && $t > 0 ? $t : 604800}
  }

  # ---- the data of the session of this request

  proc get {key {default ""}} {
    Load
    variable Data
    dict getdef $Data $key $default
  }

  proc exists {key} {
    Load
    variable Data
    dict exists $Data $key
  }

  proc all {} {
    Load
    variable Data
    dict remove $Data _flash
  }

  proc set {key value} {
    Writable
    variable Data
    variable Dirty
    dict set Data $key $value
    ::set Dirty 1
    return $value
  }

  proc unset {key} {
    Load
    variable Data
    variable Dirty
    if {[dict exists $Data $key]} {
      dict unset Data $key
      ::set Dirty 1
    }
    return
  }

  # Empty data (the session and its cookie stay)
  proc clear {} {
    Load
    variable Data
    variable Dirty
    variable Incoming
    ::set Incoming {}
    ::set Data {}
    ::set Dirty 1
    return
  }

  # End the session: its data, in the store, and the cookie
  proc destroy {} {
    Writable
    variable Data
    variable Gone
    variable Flash
    ::set Data {}
    ::set Flash {}
    ::set Gone 1
    return
  }

  # A new id for the same data (after a login: the id the visitor had before
  # is no good anymore)
  proc regenerate {} {
    Writable
    variable Sid
    variable Old
    variable Dirty
    variable Fresh
    if {$Sid ne "" && $Old eq ""} { ::set Old $Sid }
    ::set Sid ""
    ::set Fresh 1
    ::set Dirty 1
    return
  }

  # In a request, with sessions on
  proc active? {} {
    variable Active
    expr {$Active && [Kind] ne "none"}
  }

  # The id of the session ("" when there is none)
  proc id {} {
    Load
    variable Sid
    return $Sid
  }

  # ---- flash: a message for the next request (after a redirect)

  proc flash {key value} {
    Writable
    variable Data
    variable Dirty
    dict set Data _flash $key $value
    ::set Dirty 1
    return
  }

  # A message for this request
  proc flash_now {key value} {
    Load
    variable Flash
    dict set Flash $key $value
    return
  }

  # The messages of this request: those of the request before, and
  # flash_now. Reading them uses them up: a request that does not read them
  # (a redirect, a login) leaves them for the next one
  proc flashes {} {
    variable Active
    if {!$Active} { return {} }
    Load
    variable Flash
    variable Incoming
    variable Dirty
    if {[dict size $Incoming]} {
      ::set Flash [dict merge $Incoming $Flash]
      ::set Incoming {}
      ::set Dirty 1
    }
    return $Flash
  }

  # ---- the request

  proc Writable {} {
    variable Active
    if {!$Active} {
      return -code error -errorcode {TRAILS SESSION} "no session outside a request"
    }
    if {[Kind] eq "none"} {
      return -code error -errorcode {TRAILS SESSION} "sessions are off (session.store: none)"
    }
    Load
  }

  # The data of the cookie's session, at the first use in the request
  proc Load {} {
    variable Active
    variable Loaded
    if {$Loaded || !$Active} { return }
    variable Sid
    variable Data
    variable Flash
    variable Dirty
    variable Req
    ::set Loaded 1
    ::set sid [::tfast::req cookies $Req [cfg cookie trails_sid] ""]
    if {![regexp {^[A-Za-z0-9_-]{43}$} $sid] || [Kind] eq "none"} { return }
    lassign [Do load [Key $sid] [Ttl]] found data
    if {!$found} { return }
    ::set Sid $sid
    ::set Data $data
    if {[dict exists $Data _flash]} {
      variable Incoming
      ::set Incoming [dict get $Data _flash]
      dict unset Data _flash
    }
  }

  proc Enter {req} {
    variable Active 1
    variable Req $req
    variable Sid ""
    variable Data {}
    variable Loaded 0
    variable Dirty 0
    variable Fresh 0
    variable Gone 0
    variable Old ""
    variable Flash {}
    variable Incoming {}
    return $req
  }

  proc Leave {req resp} {
    variable Active
    variable Sid
    variable Data
    variable Dirty
    variable Fresh
    variable Gone
    variable Old
    variable Incoming
    ::set Active 0
    if {!$Dirty && !$Gone} { return $resp }
    # the flash not read stays for the next request
    if {[dict size $Incoming] && !$Gone} {
      dict set Data _flash [dict merge $Incoming [dict getdef $Data _flash {}]]
    }
    ::set name [cfg cookie trails_sid]
    if {$Old ne ""} { Do delete [Key $Old] }
    if {$Gone || ![dict size $Data]} {
      # nothing to keep: no session
      if {$Sid ne ""} { Do delete [Key $Sid] }
      if {$Sid ne "" || $Old ne "" || [::tfast::req cookies $req $name ""] ne ""} {
        ::set resp [::tfast::resp cookie $resp $name "" {*}[CookieOpts] -maxage 0]
      }
      return $resp
    }
    if {$Sid eq ""} {
      ::set Sid [::trails::auth::crypto::random_token 32]
      ::set Fresh 1
    }
    Do save [Key $Sid] $Data [Ttl]
    Gc
    if {$Fresh} {
      ::set opts [CookieOpts]
      if {[cfg max_age ""] ne ""} { lappend opts -maxage [cfg max_age] }
      ::set resp [::tfast::resp cookie $resp $name $Sid {*}$opts]
    }
    return $resp
  }

  proc CookieOpts {} {
    ::set secure [cfg secure_cookie [config getdef auth secure_cookie false]]
    list -path / -httponly 1 -samesite [cfg samesite Lax] -secure [string is true -strict $secure]
  }

  # What the store keeps: the hash of the id
  proc Key {sid} {
    binary scan [::trails::auth::crypto::hmac sha256 trails.session $sid] H* h
    return $h
  }

  # ---- the stores

  proc Kind {} {
    variable Store
    if {$Store eq ""} { Configure }
    lindex $Store 0
  }

  # Run an operation of the store: load KEY TTL -> {found data};
  # save KEY DATA TTL; delete KEY; gc
  proc Do {op args} {
    variable Store
    if {$Store eq ""} { Configure }
    switch -- [lindex $Store 0] {
      memory { Memory $op {*}$args }
      database { Database $op {*}$args }
      redis { Redis $op {*}$args }
      none { if {$op eq "load"} { return {0 {}} } }
      command { {*}[lindex $Store 1] $op {*}$args }
    }
  }

  # Now and then, the sessions that ended
  proc Gc {} {
    variable Saves
    if {[incr Saves] % 200 == 0} {
      if {[catch {Do gc} err]} {
        variable log
        ${log}::warn "session gc: $err"
      }
    }
  }

  proc Configure {} {
    variable Store
    ::set kind [cfg store memory]
    switch -- $kind {
      memory - none { ::set Store [list $kind] }
      database {
        if {![::trails::database::active?]} {
          return -code error -errorcode {TRAILS SESSION} "session.store database needs a datasource"
        }
        ::set table [cfg table trails_session]
        if {![regexp {^[A-Za-z_][A-Za-z0-9_]*$} $table]} {
          return -code error -errorcode {TRAILS SESSION} "bad session.table \"$table\""
        }
        $::tcldb::ds exec "create table if not exists $table (id_ varchar(64) primary key, data_ text not null, expires_at_ bigint not null)"
        ::set Store [list database $table]
      }
      redis {
        ::set r [cfg redis {}]
        ::set name [::trails::redis::connect {*}[dict remove $r prefix]]
        ::set Store [list redis $name [dict getdef $r prefix trails:session:]]
      }
      default {
        # a command of the application: CMD load|save|delete|gc ...
        ::set Store [list command $kind]
      }
    }
  }

  proc Memory {op args} {
    switch -- $op {
      load {
        lassign $args key ttl
        if {![tsv::get trails_session $key v]} { return {0 {}} }
        lassign $v expires data
        ::set now [clock seconds]
        if {$expires < $now} {
          tsv::unset trails_session $key
          return {0 {}}
        }
        # more time, now and then (not at each request)
        if {$expires - $now < $ttl * 0.9} {
          tsv::set trails_session $key [list [expr {$now + $ttl}] $data]
        }
        list 1 $data
      }
      save {
        lassign $args key data ttl
        tsv::set trails_session $key [list [expr {[clock seconds] + $ttl}] $data]
      }
      delete {
        catch {tsv::unset trails_session [lindex $args 0]}
      }
      gc {
        ::set now [clock seconds]
        foreach k [tsv::array names trails_session] {
          if {[tsv::get trails_session $k v] && [lindex $v 0] < $now} {
            catch {tsv::unset trails_session $k}
          }
        }
      }
    }
  }

  proc Database {op args} {
    variable Store
    ::set table [lindex $Store 1]
    ::set ds $::tcldb::ds
    switch -- $op {
      load {
        lassign $args key ttl
        ::set row [$ds select_one "select data_, expires_at_ from $table where id_ = :k" [dict create k $key]]
        if {![llength $row]} { return {0 {}} }
        lassign $row data expires
        ::set now [clock seconds]
        if {$expires < $now} {
          $ds exec "delete from $table where id_ = :k" [dict create k $key]
          return {0 {}}
        }
        if {$expires - $now < $ttl * 0.9} {
          $ds exec "update $table set expires_at_ = :e where id_ = :k" [dict create e [expr {$now + $ttl}] k $key]
        }
        list 1 $data
      }
      save {
        lassign $args key data ttl
        ::set p [dict create k $key d $data e [expr {[clock seconds] + $ttl}]]
        if {[$ds exec "update $table set data_ = :d, expires_at_ = :e where id_ = :k" $p] == 0} {
          $ds exec "insert into $table (id_, data_, expires_at_) values (:k, :d, :e)" $p
        }
      }
      delete {
        $ds exec "delete from $table where id_ = :k" [dict create k [lindex $args 0]]
      }
      gc {
        $ds exec "delete from $table where expires_at_ < :n" [dict create n [clock seconds]]
      }
    }
  }

  proc Redis {op args} {
    variable Store
    lassign $Store - conn prefix
    switch -- $op {
      load {
        lassign $args key ttl
        # GETEX: the data, and the time to live again
        ::set v [::trails::redis::call $conn GETEX $prefix$key EX $ttl]
        if {$v eq ""} { return {0 {}} }
        list 1 $v
      }
      save {
        lassign $args key data ttl
        ::trails::redis::call $conn SET $prefix$key $data EX $ttl
      }
      delete {
        ::trails::redis::call $conn DEL $prefix[lindex $args 0]
      }
      gc {}
    }
  }

  # ---- the middleware

  proc configure {} {
    variable Store ""
    if {[cfg store memory] eq "none"} { return }
    ::tfast::tfast use * [dict create \
      enter {req { ::trails::session::Enter $req }} \
      leave {{req resp} { ::trails::session::Leave $req $resp }}]
  }
}
