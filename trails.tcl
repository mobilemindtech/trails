package require Tcl 9
package require logger
package require tfast
package require tcldb
package require sjson
package require tools
package require SimpleTemplater

namespace eval ::trails {
  variable home [file dirname [file normalize [info script]]]
  variable version 0.2
}
set ::env(TRAILS_HOME) $::trails::home

foreach f {
  configs/configs.tcl
  database/datasource.tcl
  domain/active_record.tcl
  services/service.tcl
  views/views.tcl
  controllers/controller.tcl
  filters/filters.tcl
  testing/testing.tcl
  dev/reloader.tcl
  template_generator.tcl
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
    foreach dir {domain services controllers} {
      foreach f [lsort [glob -nocomplain -directory ./app/$dir -types f *.tcl]] {
        uplevel #0 [list source $f]
      }
    }
  }

  # Start the application, without serving:
  #   configuration, database, files of the application, routes.
  # args: -config FILE  -migrate 0|1|auto  -quiet 0|1
  proc boot {args} {
    variable log
    variable routes
    set opts [dict merge {-config "" -migrate auto -quiet 0} $args]

    config init [dict get $opts -config]

    set level [config getdef log level info]
    if {[info exists ::env(TRAILS_LOG_LEVEL)] && $::env(TRAILS_LOG_LEVEL) ne ""} {
      set level $::env(TRAILS_LOG_LEVEL)
    }
    logger::setlevel $level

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

    foreach dir [config getdef web public assets {}] {
      if {[file isdirectory $dir]} {
        ::tfast::tfast register public dir $dir
      }
    }
    set exts [config getdef web public extensions *]
    if {$exts ne "*" && $exts ne ""} {
      ::tfast::tfast register public extension $exts
    }

    ::trails::filters::register_error_pages

    set routes [::trails::controllers::register_all]
    lappend routes {*}[register_config_routes]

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

  # Routes of web.routes: {path P methods get,post handler H}, where the
  # handler is Controller.action (an action of ::controllers::<Controller>Controller)
  # or the name of a proc that takes the request
  proc register_config_routes {} {
    set result {}
    foreach r [config getdef web routes {}] {
      set path [dict getdef $r path ""]
      set handler [dict getdef $r handler ""]
      if {$path eq "" || $handler eq ""} {
        return -code error -errorcode {TRAILS CONFIG} "web.routes: path and handler are required: $r"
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
        ::tfast::tfast [string trim $m] $path $code
      }
      lappend result [dict create methods $methods path $path action $handler controller $cls]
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
      puts [format "::>   %-14s %-28s %s" $methods [dict get $r path] $target]
    }
  }

  # Serve until stopped
  proc serve {} {
    if {![worker?]} {
      ::trails::dev::watch_parent
    }
    ::tfast::tfast serve \
      -host [config getdef web server hostname localhost] \
      -port [config getdef web server port 3000] \
      -workers [config getdef web server workers 1] \
      -app [file normalize $::argv0] \
      -log [config getdef web server log ""]
  }
}

proc ::trails::show_usage {} {
  puts {
Usage: ./app.tcl <command> [-config FILE]

  dev ?-no-reload?        run the server in dev mode, restarting it when a file changes
  prod                    run the server in prod mode
  serve ?dev|test|prod?   run the server
  migrate ?dev|test|prod? apply the migrations of app/migrations
  routes ?dev|test|prod?  print the routes
  test ?-file GLOB? ?tcltest options?   run the tests (environment test)
  generate <scaffold|domain|migration|service|controller|views> <Name> ?field:type ...? ?-force?
                          generate code. Types: string text int double bool date datetime
  help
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
      if {$env ne ""} { ::trails::configs::setenv $env }
      ::trails::app::boot -config $config_file
      ::trails::app::serve
    }
    migrate {
      if {$env ne ""} { ::trails::configs::setenv $env }
      config init $config_file
      if {![::trails::database::init]} {
        puts "::> no datasource for [config getenv]"
        exit 1
      }
      set applied [::trails::database::migrate]
      puts "::> [config getenv]: [expr {[llength $applied] ? "applied [join $applied {, }]" : "nothing to apply"}]"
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
    generate {
      if {[catch {config init $config_file}]} {
        # without a configuration, the defaults
      }
      ::trails::template::generator::generate {*}$rest
    }
    default {
      ::trails::show_usage
      if {$cmd ni {help ""}} {
        exit 1
      }
    }
  }
}

package provide trails $::trails::version
