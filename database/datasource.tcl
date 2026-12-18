package require tcldb
package require logger

# The database of the application, with tcldb.
#
# datasource:
#   migrations: ./app/migrations   # optional
#   dev:
#     driver: sqlite3              # sqlite3, mysql or postgres
#     database: ./data/dev.db      # file (sqlite3) or database name
#     pool_size: 1
#     show_sql: false
#     auto_migrate: true           # run the migrations when the server starts
#     wal: true                    # sqlite3: journal WAL (several workers)
#     busy_timeout: 5000           # sqlite3: ms to wait for a lock
#     immediate: true              # sqlite3: BEGIN IMMEDIATE (no lock errors
#                                  # when a transaction reads, then writes)
#   prod:
#     driver: mysql
#     database: app
#     host: localhost
#     port: 3306
#     user: app
#     password: ${DB_PASSWORD}
#
# The old format (type: sqlite, database: {db: ..., user: ...}) is accepted.
namespace eval ::trails::database {

  namespace import ::trails::configs::config

  variable log [logger::init ::trails::database]

  # Settings of the environment, normalized: driver database host port
  # user password pool_size show_sql auto_migrate, or "" when there is none
  proc settings {{env ""}} {
    if {$env eq ""} { set env [config getenv] }
    if {![config exists datasource $env]} {
      return ""
    }
    set cfg [config get datasource $env]

    set driver [dict getdef $cfg driver [dict getdef $cfg type sqlite3]]
    switch -- $driver {
      sqlite - sqlite3 { set driver sqlite3 }
      postgresql - postgres { set driver postgres }
    }

    set s [dict create driver $driver database {} host {} port {} user {} password {} \
             pool_size [dict getdef $cfg pool_size 5] \
             show_sql [dict getdef $cfg show_sql false] \
             auto_migrate [dict getdef $cfg auto_migrate false] \
             busy_timeout [dict getdef $cfg busy_timeout 5000] \
             wal [dict getdef $cfg wal true] \
             immediate [dict getdef $cfg immediate true]]

    set db [dict getdef $cfg database {}]
    if {[llength $db] > 1 && [llength $db] % 2 == 0} {
      # old format: database: {db: ..., user: ..., password: ...}
      dict set s database [dict getdef $db db {}]
      foreach k {host port user password} {
        dict set s $k [dict getdef $db $k {}]
      }
    } else {
      dict set s database $db
    }
    foreach k {host port user password} {
      if {[dict exists $cfg $k]} {
        dict set s $k [dict get $cfg $k]
      }
    }
    if {[dict get $s database] eq ""} {
      return -code error -errorcode {TRAILS CONFIG} "datasource $env: database is required"
    }
    return $s
  }

  # The arguments of tdbc::<driver>::connection new
  proc connection_args {s} {
    if {[dict get $s driver] eq "sqlite3"} {
      return [list [dict get $s database]]
    }
    set args [list -db [dict get $s database]]
    foreach {k opt} {host -host port -port user -user password -passwd} {
      if {[dict get $s $k] ne ""} {
        lappend args $opt [dict get $s $k]
      }
    }
    return $args
  }

  # Create the default DataSource of tcldb (::tcldb::ds) for the
  # environment. Returns 0 when it has no datasource
  proc init {{env ""}} {
    variable log
    set s [settings $env]
    if {$s eq ""} {
      ${log}::warn "no datasource for the environment [config getenv]"
      return 0
    }
    if {[dict get $s driver] eq "sqlite3"} {
      set db [dict get $s database]
      if {$db ne ":memory:" && ![string match file:* $db]} {
        file mkdir [file dirname [file normalize $db]]
      }
    }
    ::tcldb::init \
      driver [dict get $s driver] \
      connection_args [connection_args $s] \
      pool_size [dict get $s pool_size] \
      show_sql [dict get $s show_sql] \
      busy_timeout [dict get $s busy_timeout] \
      sqlite_wal [dict get $s wal] \
      sqlite_immediate [dict get $s immediate]
    return 1
  }

  # Is there a datasource ($::tcldb::ds)?
  proc active? {} {
    expr {[info exists ::tcldb::ds] && $::tcldb::ds ne "" && [info commands $::tcldb::ds] ne ""}
  }

  proc migrations_dir {} {
    config getdef datasource migrations ./app/migrations
  }

  # Apply the pending migrations. Returns the versions applied
  proc migrate {} {
    variable log
    set dir [migrations_dir]
    if {![file isdirectory $dir]} {
      ${log}::warn "no migrations directory: $dir"
      return {}
    }
    set applied [::tcldb::migrations::run $dir]
    if {[llength $applied]} {
      ${log}::info "migrations applied: [join $applied {, }]"
    }
    return $applied
  }

  # Undo the last steps migrations (the part after "-- down" of each).
  # Returns the versions undone
  proc rollback {{steps 1}} {
    variable log
    if {![string is integer -strict $steps] || $steps < 1} {
      return -code error -errorcode {TRAILS MIGRATION} "rollback: steps must be a positive integer"
    }
    set undone [::tcldb::migrations::rollback [migrations_dir] $steps]
    if {[llength $undone]} {
      ${log}::info "migrations undone: [join $undone {, }]"
    }
    return $undone
  }

  # {version file applied down} of each migration
  proc migration_status {} {
    if {![file isdirectory [migrations_dir]]} { return {} }
    ::tcldb::migrations::status [migrations_dir]
  }

  proc auto_migrate? {} {
    set s [settings]
    expr {$s ne "" && [string is true -strict [dict get $s auto_migrate]]}
  }

  proc shutdown {} {
    if {$::tcldb::ds ne "" && [info object isa object $::tcldb::ds]} {
      $::tcldb::ds destroy
    }
    set ::tcldb::ds {}
  }
}
