# A cache of values with a time to live: results of slow queries, of calls
# to other services, pieces of pages.
#
# cache:
#   store: memory          # memory (default: this process, all its workers),
#                          # redis (every process), none (nothing is kept)
#   ttl: 300               # seconds, when set gives none
#   max_entries: 10000     # memory: the oldest go when there are more
#   redis: {host: localhost, port: 6379, password: "", db: 0, prefix: "trails:cache:"}
#
#   ::trails::cache::fetch products:home 60 {
#     $productService featured            ;# runs only when not in the cache
#   }
#   ::trails::cache::set rate:usd 5.42 3600
#   ::trails::cache::get rate:usd 0
#   ::trails::cache::delete products:home
#
# In a controller: my cache fetch|get|set|... The values are strings (a Tcl
# list or dict is a string): an object (a model) cannot be kept, keep its data
# (props or a dict).
namespace eval ::trails::cache {

  namespace import ::trails::configs::config

  variable log [logger::init ::trails::cache]
  # {kind ...}: {memory} {redis conn prefix} {none}
  variable Store ""
  variable Sets 0

  proc cfg {key {default ""}} {
    config getdef cache $key $default
  }

  proc Ttl {ttl} {
    if {$ttl eq ""} { ::set ttl [cfg ttl 300] }
    if {![string is integer -strict $ttl] || $ttl < 0} {
      return -code error -errorcode {TRAILS CACHE} "bad cache ttl \"$ttl\""
    }
    return $ttl
  }

  proc Key {key} {
    if {$key eq "" || [regexp {[\s\x00-\x1f]} $key]} {
      return -code error -errorcode {TRAILS CACHE} "bad cache key \"$key\""
    }
    return $key
  }

  # The value of the key, or the default when it is not there (or expired)
  proc get {key {default ""}} {
    lassign [Load [Key $key]] found value
    expr {$found ? $value : $default}
  }

  proc exists {key} {
    lindex [Load [Key $key]] 0
  }

  # Keeps a value; ttl 0 is no expiry
  proc set {key value {ttl ""}} {
    Save [Key $key] $value [Ttl $ttl]
    return $value
  }

  # The value of the key; when it is not there, the script runs (in the
  # caller) and its result is kept. An error of the script keeps nothing.
  proc fetch {key ttl script} {
    lassign [Load [Key $key]] found value
    if {$found} { return $value }
    ::set value [uplevel 1 $script]
    Save $key $value [Ttl $ttl]
    return $value
  }

  proc delete {args} {
    foreach key $args { Drop [Key $key] }
  }

  # Adds to a number (0 when it is not there) and returns it. With a ttl
  # given, it is set when the key is made (counters by period: a rate limit)
  proc incr {key {by 1} {ttl ""}} {
    Key $key
    if {![string is entier -strict $by]} {
      return -code error -errorcode {TRAILS CACHE} "bad increment \"$by\""
    }
    lassign [StoreOf] kind conn prefix
    switch $kind {
      none { return $by }
      memory {
        # one lock for the read and the write: workers count right
        return [tsv::lock trails_cache {
          lassign [Load $key] found value
          if {!$found || ![string is entier -strict $value]} {
            ::set value 0
            ::set exp [Expires [expr {$ttl eq "" ? 0 : [Ttl $ttl]}]]
          } else {
            ::set exp [lindex [tsv::get trails_cache $key] 0]
          }
          ::set value [expr {$value + $by}]
          tsv::set trails_cache $key [list $exp $value]
          ::set value
        }]
      }
      redis {
        ::set n [::trails::redis::call $conn INCRBY $prefix$key $by]
        if {$ttl ne "" && $n == $by && [Ttl $ttl] > 0} {
          ::trails::redis::call $conn EXPIRE $prefix$key [Ttl $ttl]
        }
        return $n
      }
      command { return [{*}$conn incr $key $by $ttl] }
    }
  }

  # Removes everything of the cache (redis: the keys of the prefix)
  proc clear {} {
    lassign [StoreOf] kind conn prefix
    switch $kind {
      memory {
        foreach key [tsv::array names trails_cache] { catch {tsv::unset trails_cache $key} }
      }
      redis {
        ::set cursor 0
        while 1 {
          lassign [::trails::redis::call $conn SCAN $cursor MATCH ${prefix}* COUNT 500] cursor keys
          if {[llength $keys]} { ::trails::redis::call $conn DEL {*}$keys }
          if {$cursor eq "0"} break
        }
      }
      command { {*}$conn clear }
    }
    return
  }

  # ---- the stores

  proc StoreOf {} {
    variable Store
    if {$Store ne ""} { return $Store }
    ::set kind [cfg store memory]
    switch $kind {
      memory - none { ::set Store [list $kind] }
      redis {
        ::set r [cfg redis {}]
        ::set conn [::trails::redis::connect {*}[dict remove $r prefix]]
        ::set Store [list redis $conn [dict getdef $r prefix trails:cache:]]
      }
      default {
        # a command of the application: CMD load|save|delete|incr|clear ...
        ::set Store [list command $kind]
      }
    }
    return $Store
  }

  proc Expires {ttl} {
    expr {$ttl == 0 ? 0 : [clock seconds] + $ttl}
  }

  # {found value}
  proc Load {key} {
    lassign [StoreOf] kind conn prefix
    switch $kind {
      none { return {0 {}} }
      memory {
        if {![tsv::get trails_cache $key entry]} { return {0 {}} }
        lassign $entry exp value
        if {$exp != 0 && $exp <= [clock seconds]} {
          tsv::unset trails_cache $key
          return {0 {}}
        }
        return [list 1 $value]
      }
      redis {
        # a value "" and no value are told apart by EXISTS only when "" comes
        ::set v [::trails::redis::call $conn GET $prefix$key]
        if {$v eq "" && ![::trails::redis::call $conn EXISTS $prefix$key]} { return {0 {}} }
        return [list 1 $v]
      }
      command { return [{*}$conn load $key] }
    }
  }

  proc Save {key value ttl} {
    lassign [StoreOf] kind conn prefix
    switch $kind {
      none {}
      memory {
        tsv::set trails_cache $key [list [Expires $ttl] $value]
        variable Sets
        if {[::incr Sets] % 500 == 0} { Gc }
      }
      redis {
        if {$ttl > 0} {
          ::trails::redis::call $conn SET $prefix$key $value EX $ttl
        } else {
          ::trails::redis::call $conn SET $prefix$key $value
        }
      }
      command { {*}$conn save $key $value $ttl }
    }
  }

  proc Drop {key} {
    lassign [StoreOf] kind conn prefix
    switch $kind {
      none {}
      memory { catch {tsv::unset trails_cache $key} }
      redis { ::trails::redis::call $conn DEL $prefix$key }
      command { {*}$conn delete $key }
    }
  }

  # memory: removes the expired, and the ones that will expire first when
  # there are more than max_entries
  proc Gc {} {
    ::set now [clock seconds]
    ::set live {}
    foreach key [tsv::array names trails_cache] {
      if {![tsv::get trails_cache $key entry]} continue
      ::set exp [lindex $entry 0]
      if {$exp != 0 && $exp <= $now} {
        catch {tsv::unset trails_cache $key}
      } else {
        lappend live [list $key [expr {$exp == 0 ? 1e18 : $exp}]]
      }
    }
    ::set max [cfg max_entries 10000]
    if {[string is integer -strict $max] && [llength $live] > $max} {
      foreach kv [lrange [lsort -real -index 1 $live] 0 end-$max] {
        catch {tsv::unset trails_cache [lindex $kv 0]}
      }
    }
  }

  proc reset {} {
    variable Store ""
  }
}
