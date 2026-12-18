package require Tcl 9
package require logger
package require tfast
package require tcldb
package require sjson
package require tools
package require SimpleTemplater
package require sha256

namespace eval ::trails {
  variable home [file dirname [file normalize [info script]]]
  variable version 0.2
}
set ::env(TRAILS_HOME) $::trails::home

foreach f {
  configs/configs.tcl
  database/datasource.tcl
  domain/active_record.tcl
  validation/validation.tcl
  di/di.tcl
  services/service.tcl
  lifecycle/lifecycle.tcl
  views/views.tcl
  html/html.tcl
  auth/crypto.tcl
  auth/auth.tcl
  auth/account.tcl
  csrf/csrf.tcl
  session/redis.tcl
  session/session.tcl
  cache/cache.tcl
  pubsub/pubsub.tcl
  assets/assets.tcl
  pagination/pagination.tcl
  i18n/i18n.tcl
  plugins/plugins.tcl
  jobs/jobs.tcl
  mail/mail.tcl
  controllers/controller.tcl
  filters/filters.tcl
  testing/testing.tcl
  dev/reloader.tcl
  template_generator.tcl
  create/create.tcl
} {
  source [file join $::trails::home $f]
}

# what applications use, in the global namespace
namespace eval :: {
  namespace import ::tfast::req ::tfast::resp ::tfast::render ::tfast::redirect
}

namespace eval ::trails {
  namespace export run_app
  namespace import ::trails::configs::config
}

namespace eval ::trails::app {

  namespace import ::trails::configs::config

  variable log [logger::init ::trails::app]
  variable routes {}
  variable loaded 0

  # Is this interpreter a worker thread of tfast (that reads the script
  # of the application again)?
  proc worker? {} {
    expr {[info exists ::tfast::http::server::WORKER] && $::tfast::http::server::WORKER ne ""}
  }

  # The files of the application, in the global namespace
  proc load_app {} {
    variable loaded
    if {$loaded} { return }
    set loaded 1
    # those of the plugins first: the application can change them
    foreach dir {domain services mailers jobs filters handlers views controllers} {
      set files {}
      foreach d [::trails::plugins::dirs $dir] { lappend files {*}[find_tcl $d] }
      load_files [concat $files [find_tcl ./app/$dir]]
    }
    # the hooks of the application (trails::on boot|start|stop)
    if {[file isfile ./app/bootstrap.tcl]} {
      uplevel #0 [list source ./app/bootstrap.tcl]
    }
  }

  # Source the files in order. A file that fails because a class or
  # command is not defined yet (a superclass in a file that comes later)
  # is sourced again after the others, while that makes progress
  proc load_files {files} {
    set pending $files
    while {[llength $pending]} {
      set failed {}
      set errors {}
      foreach f $pending {
        if {[catch {uplevel #0 [list source $f]} err opts]} {
          if {![regexp {does not refer to an object|invalid command name|is not a class} $err]} {
            return -options $opts $err
          }
          lappend failed $f
          lappend errors $opts $err
        }
      }
      if {[llength $failed] == [llength $pending]} {
        lassign $errors opts err
        return -options $opts $err
      }
      set pending $failed
    }
  }

  # The .tcl files below a directory, sorted (those of a directory before
  # those of its subdirectories)
  proc find_tcl {dir} {
    set result [lsort [glob -nocomplain -directory $dir -types f *.tcl]]
    foreach d [lsort [glob -nocomplain -directory $dir -types d *]] {
      lappend result {*}[find_tcl $d]
    }
    return $result
  }

  # log.level of the config, or TRAILS_LOG_LEVEL
  proc configure_log {} {
    set level [config getdef log level info]
    if {[info exists ::env(TRAILS_LOG_LEVEL)] && $::env(TRAILS_LOG_LEVEL) ne ""} {
      set level $::env(TRAILS_LOG_LEVEL)
    }
    logger::setlevel $level
  }

  # Start the application, without serving:
  #   configuration, database, files of the application, routes.
  # args: -config FILE  -migrate 0|1|auto  -quiet 0|1  -http 0|1
  proc boot {args} {
    variable log
    variable routes
    set opts [dict merge {-config "" -migrate auto -quiet 0 -http 1} $args]

    config init [dict get $opts -config]

    configure_log

    ::trails::plugins::load
    foreach d [::trails::plugins::dirs i18n] { ::trails::i18n::add_dir $d }

    if {[::trails::database::init]} {
      set migrate [dict get $opts -migrate]
      if {$migrate eq "auto"} {
        set migrate [expr {![worker?] && [::trails::database::auto_migrate?]}]
      }
      if {$migrate} {
        ::trails::database::migrate
      }
    }

    load_app
    ::trails::lifecycle::run boot
    if {![dict get $opts -http]} {
      return
    }
    set routes [configure_http]

    if {![dict get $opts -quiet] && ![worker?]} {
      print_routes $routes
    }
  }

  # Filters, middlewares, public files, error pages and routes
  proc configure_http {} {
    ::tfast::tfast register filter proc {enter ::trails::filters::method_override}

    foreach mw [config getdef web middlewares {}] {
      register_middleware $mw
    }
    ::trails::csrf::configure
    ::trails::i18n::configure
    ::trails::session::configure
    ::trails::assets::configure
    ::trails::pagination::configure

    foreach dir [concat [config getdef web public assets {}] [::trails::plugins::dirs assets]] {
      if {[file isdirectory $dir]} {
        ::tfast::tfast register public dir $dir
      }
    }
    set exts [config getdef web public extensions *]
    if {$exts ne "*" && $exts ne ""} {
      ::tfast::tfast register public extension $exts
    }

    ::trails::filters::register_error_pages

    set routes [::trails::auth::configure]
    lappend routes {*}[::trails::controllers::register_all]
    lappend routes {*}[register_config_routes]
    lappend routes {*}[::trails::plugins::http]

    set ws [config getdef web websocket {}]
    if {[dict getdef $ws path ""] ne "" && [dict getdef $ws handler ""] ne ""} {
      ::tfast::tfast websocket [dict get $ws path] [dict get $ws handler]
      lappend routes [dict create methods websocket path [dict get $ws path] action [dict get $ws handler] controller {}]
    }
    return $routes
  }

  # A middleware of tfast (see ::tfast::middleware): "name ?arg ...?" for
  # every path, or {path P use "name ?arg ...?"}
  proc register_middleware {mw} {
    set path *
    if {[llength $mw] % 2 == 0 && [dict exists $mw use]} {
      set path [dict getdef $mw path *]
      set mw [dict get $mw use]
    }
    set name [lindex $mw 0]
    set cmd ::tfast::middleware::$name
    if {[info commands $cmd] eq ""} {
      return -code error -errorcode {TRAILS CONFIG} "unknown middleware $name"
    }
    ::tfast::tfast use $path [$cmd {*}[lrange $mw 1 end]]
  }

  # Routes of web.routes. Each item:
  #   path      the path, below the path of the item that holds it
  #   methods   get,post... (default get)
  #   handler   Controller.action (of ::controllers::<Controller>Controller),
  #             or a proc that takes the request
  #   enter     procs {req} run before the handler: return the request or a response
  #   leave     procs {req resp} run after it: return the response
  #   roles     admin,root: the user of the request (see auth) must have
  #             one of these roles ("*": any user), else 401 (or the login
  #             page) or 403
  #   websocket true: the handler is a proc {event sock data}
  #   csrf      false: writes without the token of the forms (webhooks)
  #   routes    items below this path, which get its enter, leave and roles
  proc register_config_routes {{items ""} {prefix ""} {enter {}} {leave {}} {roles {}} {top 1} {csrf 1}} {
    if {$top} {
      set items [config getdef web routes {}]
    }
    set result {}
    foreach r $items {
      set path $prefix[dict getdef $r path ""]
      set handler [dict getdef $r handler ""]
      set r_enter [concat $enter [dict getdef $r enter {}]]
      set r_leave [concat [dict getdef $r leave {}] $leave]
      set r_roles [::trails::auth::parse_roles [dict getdef $r roles ""]]
      if {![llength $r_roles]} { set r_roles $roles }
      set r_csrf [expr {$csrf && [string is true -strict [dict getdef $r csrf true]]}]

      if {[dict exists $r routes]} {
        lappend result {*}[register_config_routes [dict get $r routes] $path $r_enter $r_leave $r_roles 0 $r_csrf]
      }
      if {$handler eq ""} {
        if {![dict exists $r routes]} {
          return -code error -errorcode {TRAILS CONFIG} "web.routes: $path has no handler and no routes"
        }
        continue
      }
      if {$path eq ""} {
        return -code error -errorcode {TRAILS CONFIG} "web.routes: a route without path: $r"
      }

      # enter (which authenticates), then the roles
      set before $r_enter
      if {[llength $r_roles]} {
        lappend before [::trails::auth::require_middleware $r_roles]
      }

      if {[string is true -strict [dict getdef $r websocket false]]} {
        ::tfast::tfast websocket $path {*}$before $handler
        lappend result [dict create methods websocket path $path action $handler controller {} roles $r_roles]
        continue
      }

      set methods [split [dict getdef $r methods get] ,]
      if {[regexp {^(\w+)\.(\w+)$} $handler -> ctrl action]} {
        set cls ::controllers::[string toupper [string index $ctrl 0]][string range $ctrl 1 end]Controller
        if {![info object isa class $cls]} {
          return -code error -errorcode {TRAILS CONFIG} "web.routes: controller $cls not found"
        }
        set obj [::trails::controllers::instance $cls]
        set code [list req "::trails::controllers::dispatch [list $obj $action] \$req"]
      } else {
        set code $handler
        set cls {}
      }
      foreach m $methods {
        ::tfast::tfast [string trim $m] $path {*}$before $code {*}$r_leave
      }
      if {!$r_csrf} { ::trails::csrf::exempt $path }
      lappend result [dict create methods $methods path $path action $handler controller $cls roles $r_roles]
    }
    return $result
  }

  proc print_routes {routes} {
    puts "::> routes"
    foreach r $routes {
      set methods [string toupper [join [dict get $r methods] ,]]
      if {$methods eq "ANY"} { set methods * }
      set target [dict get $r action]
      if {[dict get $r controller] ne ""} {
        set target "[namespace tail [dict get $r controller]].$target"
      }
      set roles [dict getdef $r roles {}]
      puts [format "::>   %-14s %-28s %s%s" $methods [dict get $r path] $target \
              [expr {[llength $roles] ? "  roles: [join $roles ,]" : ""}]]
    }
  }

  # Serve until stopped: SIGTERM, SIGINT or tfast stop. The main process
  # runs the hooks start (before) and starts the threads of the jobs
  proc serve {} {
    set app [file normalize $::argv0]
    set main [expr {![worker?]}]
    if {$main} {
      ::trails::dev::watch_parent
      # before any thread: they inherit the blocked signals
      ::trails::lifecycle::watch_signals {::tfast::tfast stop}
    }
    # stop runs even when start, or the jobs threads, failed (boot ran)
    try {
      if {$main} {
        ::trails::lifecycle::run start
        ::trails::jobs::start_threads $app
      }
      ::tfast::tfast serve \
        -host [config getdef web server hostname localhost] \
        -port [config getdef web server port 3000] \
        -workers [config getdef web server workers 1] \
        -app $app \
        -log [config getdef web server log ""]
    } finally {
      if {$main} {
        ::trails::jobs::stop_threads
      }
      ::trails::lifecycle::run stop
    }
  }
}

proc ::trails::show_usage {} {
  puts {
Usage: ./app.tcl <command> [-config FILE]

  dev ?-no-reload?        run the server in dev mode, restarting it when a file changes
  prod                    run the server in prod mode
  serve <dev|test|prod>   run the server (or TRAILS_ENV)
  migrate ?dev|test|prod? apply the migrations of app/migrations
  migrate ?env? rollback ?N?  undo the last N migrations (their part after "-- down")
  migrate ?env? status    the migrations, applied or not
  routes ?dev|test|prod?  print the routes
  test ?-file GLOB? ?tcltest options?   run the tests (environment test)
  generate <scaffold|domain|migration|service|controller|views|job|mailer> <Name> ?field:type ...? ?-force?
                          generate code. Types: string text int double bool date datetime
  generate auth           the model User and its migration, for auth
  user ?env? add NAME ?-roles a,b? ?-password P?   users of auth (also: list, passwd,
                          roles NAME a,b, enable, disable, totp ?-off?, delete)
  jobs ?env? ?work ?queue ...??   run the jobs (also: list, failed, retry ?ID|all?, clear)
  <command> ?env? ...     a command of a plugin (console...)
  help
}
  # the commands of the plugins of the application
  if {![catch {::trails::configs::config init ""; ::trails::plugins::load}]} {
    foreach {c plugin} [::trails::plugins::commands] {
      puts [format "  %-23s (plugin %s)" $c $plugin]
    }
  }
}

proc ::trails::run_app {} {
  set argv $::argv
  set config_file ""
  if {[set i [lsearch -exact $argv -config]] >= 0} {
    set config_file [lindex $argv $i+1]
    set argv [lreplace $argv $i $i+1]
  }
  set cmd [lindex $argv 0]
  set rest [lrange $argv 1 end]
  set env [lindex $rest 0]

  switch -- $cmd {
    dev {
      if {"-no-reload" in $rest || [::trails::app::worker?]} {
        ::trails::configs::setenv dev
        ::trails::app::boot -config $config_file
        ::trails::app::serve
      } else {
        set command [list [info nameofexecutable] [file normalize $::argv0] serve dev]
        if {$config_file ne ""} { lappend command -config $config_file }
        ::trails::dev::supervise $command
      }
    }
    prod {
      ::trails::configs::setenv prod
      ::trails::app::boot -config $config_file
      ::trails::app::serve
    }
    serve {
      if {$env ne ""} {
        ::trails::configs::setenv $env
      } elseif {![info exists ::env(TRAILS_ENV)] && ![info exists ::env(ENV)]} {
        # not dev by chance on a server: dev shows errors and takes dev secrets
        puts stderr "::> serve needs the environment: ./app.tcl serve dev|prod, or TRAILS_ENV"
        exit 2
      }
      ::trails::app::boot -config $config_file
      ::trails::app::serve
    }
    migrate {
      set sub [lrange $rest 0 end]
      if {[lindex $sub 0] in {dev test prod}} {
        ::trails::configs::setenv [lindex $sub 0]
        set sub [lrange $sub 1 end]
      }
      config init $config_file
      ::trails::app::configure_log
      if {![::trails::database::init]} {
        puts "::> no datasource for [config getenv]"
        exit 1
      }
      switch -- [lindex $sub 0] {
        "" - up {
          set applied [::trails::database::migrate]
          puts "::> [config getenv]: [expr {[llength $applied] ? "applied [join $applied {, }]" : "nothing to apply"}]"
        }
        rollback {
          set steps [expr {[llength $sub] > 1 ? [lindex $sub 1] : 1}]
          if {[catch {::trails::database::rollback $steps} undone]} {
            puts stderr "::> $undone"
            exit 1
          }
          puts "::> [config getenv]: [expr {[llength $undone] ? "undone [join $undone {, }]" : "nothing to undo"}]"
        }
        status {
          foreach m [::trails::database::migration_status] {
            puts [format "  %-6s %-9s %s%s" [dict get $m version] \
                    [expr {[dict get $m applied] ? "applied" : "pending"}] [dict get $m file] \
                    [expr {[dict get $m down] ? "" : "  (no down)"}]]
          }
        }
        default {
          puts stderr "::> migrate ?env? ?up|rollback ?N?|status?"
          exit 2
        }
      }
    }
    routes {
      if {$env ne ""} { ::trails::configs::setenv $env }
      ::trails::app::boot -config $config_file -migrate 0
    }
    test {
      ::trails::configs::setenv test
      if {![file exists ./tests/all.tcl]} {
        puts "::> no tests/all.tcl"
        exit 1
      }
      set rc [catch {exec [info nameofexecutable] ./tests/all.tcl {*}$rest >@stdout 2>@stderr}]
      exit $rc
    }
    user - jobs {
      if {$env ne "" && $env in {dev test prod}} { ::trails::configs::setenv $env; set rest [lrange $rest 1 end] }
      ::trails::app::boot -config $config_file -migrate 0 -quiet 1 -http 0
      set failed [catch {
        if {$cmd eq "user"} {
          ::trails::auth::cli {*}$rest
        } else {
          ::trails::jobs::cli {*}$rest
        }
      } err]
      # boot ran: stop too, whatever happened
      ::trails::lifecycle::run stop
      if {$failed} {
        puts "::> $err"
        exit 1
      }
    }
    jobs-thread {
      # a worker thread of the jobs, started by the server
      ::trails::app::boot -config $config_file -migrate 0 -quiet 1 -http 0
      try {
        ::trails::jobs::run_loop
      } finally {
        ::trails::lifecycle::run stop
      }
    }
    generate {
      if {[catch {config init $config_file}]} {
        # without a configuration, the defaults
      }
      ::trails::template::generator::generate {*}$rest
    }
    default {
      # a command of a plugin: ./app.tcl <command> ?dev|test|prod? ?args?
      set found {}
      if {$cmd ni {help ""} && ![catch {
        if {$env in {dev test prod}} { ::trails::configs::setenv $env; set rest [lrange $rest 1 end] }
        config init $config_file
        ::trails::plugins::load
      }]} {
        set found [::trails::plugins::command $cmd]
      }
      if {![llength $found]} {
        ::trails::show_usage
        if {$cmd ni {help ""}} {
          exit 1
        }
        return
      }
      ::trails::app::boot -config $config_file -migrate 0 -quiet 1 -http 0
      set failed [catch {::trails::plugins::run_command $cmd {*}$rest} err]
      ::trails::lifecycle::run stop
      if {$failed} {
        puts "::> $err"
        exit 1
      }
    }
  }
}

package provide trails $::trails::version
