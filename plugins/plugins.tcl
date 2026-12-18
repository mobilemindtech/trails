# Plugins: a directory with plugin.tcl and the folders of an application.
#
#   plugins/console/
#     plugin.tcl                  ;# ::trails::plugins::define console {...}
#     app/domain services controllers jobs mailers handlers views
#     app/i18n/<locale>.yaml
#     app/assets/                 ;# served at /public, as those of the app:
#                                 ;# keep them in a folder of the plugin
#
# application.yaml:
#   plugins:
#     console: {roles: admin}     ;# the options of the plugin
#     search: {}
#
# A plugin is found in ./plugins/<name>, in the plugins of trails, or as
# the package trails-<name> (which calls ::trails::plugins::provide <name>
# DIR). Its files are loaded before those of the application, which can
# change them; its views and messages are found after the application's.
#
# plugin.tcl:
#   ::trails::plugins::define console {
#     version 0.1
#     description "Tcl in the server"
#     requires {}                       ;# other plugins, loaded before
#     defaults {path /console roles admin}
#     http {                            ;# after the routes of the app:
#       ...                             ;# routes and middlewares; returns
#     }                                 ;# the routes, for ./app.tcl routes
#     commands {
#       console {args} { ... }          ;# ./app.tcl console ...
#     }
#   }
# The scripts of http and the commands run in the namespace
# ::trails::plugins::<name>. For boot, start and stop: ::trails::on.
namespace eval ::trails::plugins {

  namespace import ::trails::configs::config

  namespace export define option provide

  # name -> {dir DIR def DICT}
  variable Plugins {}
  # in the order they load
  variable Order {}
  # name -> dir, of the packages
  variable Provided {}
  variable log [logger::init ::trails::plugins]

  # A package trails-<name> says where its plugin is
  proc provide {name dir} {
    variable Provided
    dict set Provided $name [file normalize $dir]
  }

  # Called by plugin.tcl
  proc define {name def} {
    variable Plugins
    variable Loading
    if {![info exists Loading] || $Loading ne $name} {
      return -code error -errorcode {TRAILS PLUGIN} "plugin $name: define it in its plugin.tcl (loading [expr {[info exists Loading] ? $Loading : "none"}])"
    }
    foreach k [dict keys $def] {
      if {$k ni {version description requires defaults http commands}} {
        return -code error -errorcode {TRAILS PLUGIN} "plugin $name: unknown key $k"
      }
    }
    dict set Plugins $name def $def
  }

  # The names in application.yaml: a dict {name options} or a list
  proc configured {} {
    set p [config getdef plugins {}]
    if {[llength $p] % 2 == 0 && ![catch {dict size $p}]} {
      # a list of names with an even length is also a dict: names have no
      # options of one word
      set names {}
      foreach {k v} $p {
        if {[llength $v] % 2 == 0} { lappend names $k } else { return $p }
      }
      return $names
    }
    return $p
  }

  # The options of a plugin: its defaults and plugins.<name> of the yaml
  proc options {name} {
    variable Plugins
    set def [dict getdef [dict getdef $Plugins $name {}] def {}]
    set cfg [config getdef plugins {}]
    set mine {}
    if {[llength $cfg] % 2 == 0 && [dict exists $cfg $name]} {
      set mine [dict get $cfg $name]
    }
    dict merge [dict getdef $def defaults {}] $mine
  }

  proc option {name key {default ""}} {
    dict getdef [options $name] $key $default
  }

  # The directory of a plugin, or an error
  proc find {name} {
    variable Provided
    if {![regexp {^[a-z][a-z0-9_-]*$} $name]} {
      return -code error -errorcode {TRAILS PLUGIN} "invalid plugin name \"$name\""
    }
    foreach dir [list [file normalize ./plugins/$name] [file join $::trails::home plugins $name]] {
      if {[file isfile $dir/plugin.tcl]} { return $dir }
    }
    if {![dict exists $Provided $name]} {
      catch {package require trails-$name}
    }
    if {[dict exists $Provided $name]} { return [dict get $Provided $name] }
    return -code error -errorcode {TRAILS PLUGIN} \
      "plugin $name not found: ./plugins/$name, [file join $::trails::home plugins $name] or the package trails-$name"
  }

  # Read the plugin.tcl of the plugins of the yaml (and of those they
  # require), in order
  proc load {} {
    variable Plugins
    variable Order
    set Plugins {}
    set Order {}
    foreach name [configured] {
      Load $name {}
    }
    return $Order
  }

  proc Load {name chain} {
    variable Plugins
    variable Order
    variable Loading
    if {$name in $Order} { return }
    if {$name in $chain} {
      return -code error -errorcode {TRAILS PLUGIN} "plugins require each other: [join [concat $chain $name] { -> }]"
    }
    set dir [find $name]
    dict set Plugins $name dir $dir
    set Loading $name
    try {
      namespace eval ::trails::plugins::$name {
        namespace import ::trails::configs::config
      }
      uplevel #0 [list source $dir/plugin.tcl]
    } finally {
      set Loading ""
    }
    if {![dict exists $Plugins $name def]} {
      return -code error -errorcode {TRAILS PLUGIN} "$dir/plugin.tcl does not define the plugin $name"
    }
    foreach r [dict getdef [dict get $Plugins $name def] requires {}] {
      Load $r [concat $chain $name]
    }
    lappend Order $name
  }

  proc names {} {
    variable Order
    return $Order
  }

  proc dir {name} {
    variable Plugins
    dict get $Plugins $name dir
  }

  proc info_of {name} {
    variable Plugins
    dict get $Plugins $name def
  }

  # The folders of the plugins: app/<sub> of each one that has it
  proc dirs {sub} {
    set result {}
    foreach name [names] {
      set d [dir $name]/app/$sub
      if {[file isdirectory $d]} { lappend result $d }
    }
    return $result
  }

  # Run the http scripts: their routes
  proc http {} {
    set routes {}
    foreach name [names] {
      set script [dict getdef [info_of $name] http ""]
      if {$script ne ""} {
        lappend routes {*}[namespace eval ::trails::plugins::$name $script]
      }
    }
    return $routes
  }

  # The command of a plugin for ./app.tcl, or {} : {plugin params body}
  proc command {cmd} {
    foreach name [names] {
      set cmds [dict getdef [info_of $name] commands {}]
      foreach {c params body} $cmds {
        if {$c eq $cmd} { return [list $name $params $body] }
      }
    }
    return {}
  }

  # The commands of the plugins, for the usage: {name plugin}
  proc commands {} {
    set result {}
    foreach name [names] {
      foreach {c params body} [dict getdef [info_of $name] commands {}] {
        lappend result $c $name
      }
    }
    return $result
  }

  proc run_command {cmd args} {
    lassign [command $cmd] name params body
    apply [list $params $body ::trails::plugins::$name] {*}$args
  }
}
