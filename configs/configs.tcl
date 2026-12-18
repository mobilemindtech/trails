package require yaml

# Application configuration: app/conf/application.yaml
#
# Values can use environment variables: ${NAME} or ${NAME:-default}.
# The environment (dev, test or prod) comes from TRAILS_ENV, or ENV.
namespace eval ::trails::configs {

  variable cfg_data {}
  variable cfg_file {}

  namespace export config

  proc config {cmd args} {
    switch -- $cmd {
      init { init {*}$args }
      init_with_file { init_with_file [lindex $args 0] }
      load_string { load_string [lindex $args 0] }
      get { get {*}$args }
      getall { all }
      exists { exists {*}$args }
      getdef { getdef {*}$args }
      set { setcfg {*}$args }
      file { variable cfg_file; return $cfg_file }
      getenv { getenv }
      setenv { setenv [lindex $args 0] }
      is_dev { is_dev }
      is_prod { is_prod }
      is_test { is_test }
      default {
        return -code error "invalid option $cmd. use config <init|init_with_file|load_string|get|getdef|getall|exists|set|file|getenv|setenv|is_dev|is_prod|is_test>"
      }
    }
  }

  proc all {} {
    variable cfg_data
    return $cfg_data
  }

  # @param file the configuration file, ./app/conf/application.yaml by default
  proc init {{file ""}} {
    if {$file eq ""} {
      set file ./app/conf/application.yaml
    }
    init_with_file $file
  }

  proc init_with_file {file} {
    variable cfg_file
    if {![file isfile $file]} {
      return -code error -errorcode {TRAILS CONFIG} "config file does not exist: $file"
    }
    set fd [open $file r]
    try {
      fconfigure $fd -encoding utf-8
      load_string [read $fd]
    } finally {
      close $fd
    }
    set cfg_file [file normalize $file]
  }

  proc load_string {text} {
    variable cfg_data
    set cfg_data [yaml::yaml2dict [expand_env $text]]
  }

  # ${NAME} becomes the value of the environment variable NAME (empty when
  # it is not set), ${NAME:-default} the default when it is not set or empty
  proc expand_env {text} {
    set re {\$\{([A-Za-z_][A-Za-z0-9_]*)(:-([^\}]*))?\}}
    set out ""
    while {[regexp -indices $re $text all name - def]} {
      lassign $all s e
      append out [string range $text 0 [expr {$s - 1}]]
      set n [string range $text {*}$name]
      if {[info exists ::env($n)] && $::env($n) ne ""} {
        append out $::env($n)
      } elseif {[lindex $def 0] >= 0} {
        append out [string range $text {*}$def]
      }
      set text [string range $text [expr {$e + 1}] end]
    }
    append out $text
  }

  proc get {args} {
    variable cfg_data
    if {![dict exists $cfg_data {*}$args]} {
      return -code error -errorcode {TRAILS CONFIG} "config not found: [join $args .]"
    }
    dict get $cfg_data {*}$args
  }

  proc exists {args} {
    variable cfg_data
    dict exists $cfg_data {*}$args
  }

  # config getdef key ?key ...? default
  proc getdef {args} {
    variable cfg_data
    set def [lindex $args end]
    set keys [lrange $args 0 end-1]
    if {[dict exists $cfg_data {*}$keys]} {
      return [dict get $cfg_data {*}$keys]
    }
    return $def
  }

  # config set key ?key ...? value
  proc setcfg {args} {
    variable cfg_data
    dict set cfg_data {*}$args
  }

  proc getenv {} {
    foreach var {TRAILS_ENV ENV} {
      if {[info exists ::env($var)] && $::env($var) in {dev test prod}} {
        return $::env($var)
      }
    }
    return dev
  }

  proc setenv {env} {
    if {$env ni {dev test prod}} {
      return -code error -errorcode {TRAILS CONFIG} "invalid environment $env, use dev, test or prod"
    }
    set ::env(TRAILS_ENV) $env
    set ::env(ENV) $env
  }

  proc is_test {} { expr {[getenv] eq "test"} }
  proc is_prod {} { expr {[getenv] eq "prod"} }
  proc is_dev {} { expr {[getenv] eq "dev"} }
}
