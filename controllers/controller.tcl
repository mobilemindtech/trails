package require TclOO
package require logger
package require tools

# Controllers.
#
# namespace eval ::controllers {
#   oo::class create PersonController {
#     Controller {
#       scaffold true                       ;# default actions (see below)
#       domain ::domain::Person             ;# default: the service's, else ::domain::<Name>
#       route-path /people                  ;# default: /person
#       route-prefix /admin                 ;# default: none
#       allowed-methods {hello get,post}    ;# action methods (default: get; any for all)
#       filters {* {auth enter *} save {audit leave post}}
#       roles {* user delete admin index {}}   ;# or "admin,root" for every action
#       inject {CartService {mail OrderMailer}}  ;# variables cartService and mail
#       permit {name email age active}      ;# fields the scaffold takes from a form
#       csrf false                          ;# no CSRF token (an API, webhooks)
#     }
#     method hello {req} { my render -text "hello, [req param $req name]" }
#   }
# }
#
# Every public method (lower case first letter) that takes a request is an
# action, at /<path>/<action> and /<path>/<action>/:id. The methods enter
# (req), leave (req resp) and recover (req err) are filters of every action.
#
# Scaffold routes (an action of the same name replaces the default one):
#   GET    /person            index    list
#   GET    /person/create     create   form of a new one
#   POST   /person            save     save a new one
#   GET    /person/:id        show
#   GET    /person/:id/edit   edit     form
#   PUT    /person/:id        update   (also PATCH; a form: POST with _method=PUT)
#   DELETE /person/:id        delete   (a form: POST with _method=DELETE)
#
# The controller IndexController answers at /.
namespace eval ::trails::controllers {

  variable CtrlConfigs {}
  variable log [logger::init ::trails::controllers]

  # the default actions of a scaffold: methods and path below the controller
  variable ScaffoldRoutes {
    index  {get    {}}
    create {get    /create}
    save   {post   {}}
    show   {get    /:id}
    edit   {get    /:id/edit}
    update {put,patch /:id}
    delete {delete /:id}
  }

  # methods of controllers that are not actions
  variable Reserved {enter leave recover destroy view_context on_open on_message on_binary on_close}

  namespace export Controller AppController

  # Declare a controller, in the body of its class
  proc Controller {args} {
    variable CtrlConfigs
    if {[llength $args] == 1} {
      set args [lindex $args 0]
    }
    if {[llength $args] % 2} {
      return -code error -errorcode {TRAILS CONTROLLER} "Controller: options must be names and values"
    }
    # a subclass of another controller keeps it (superclass before Controller)
    set cls [uplevel 1 self]
    ::trails::di::declare_kind $cls ::trails::controllers::AppController
    set cfg {}
    foreach {k v} $args {
      dict set cfg [string trimleft $k -] $v
    }
    dict set CtrlConfigs [uplevel 1 self] $cfg
  }

  proc descends {cls} {
    ::trails::di::descends $cls ::trails::controllers::AppController
  }

  # the configs of the superclasses, then the class's; inject adds up, and
  # abstract is the class's alone
  proc config_of {cls} {
    variable CtrlConfigs
    ::trails::di::merged_config $CtrlConfigs $cls {abstract}
  }

  # Every controller class: the subclasses of AppController, at any depth,
  # without those declared abstract
  proc controller_classes {} {
    set result {}
    set queue [info class subclasses ::trails::controllers::AppController]
    while {[llength $queue]} {
      set queue [lassign $queue cls]
      if {$cls in $result} { continue }
      lappend queue {*}[info class subclasses $cls]
      # abstract is of the class itself, not inherited
      variable CtrlConfigs
      if {![string is true -strict [dict getdef [dict getdef $CtrlConfigs $cls {}] abstract false]]} {
        lappend result $cls
      }
    }
    lsort $result
  }

  # The instance of a controller class, created once per interpreter
  proc instance {cls} {
    set name ::trails::controllers::instances::[namespace tail $cls]
    if {![info object isa object $name]} {
      namespace eval ::trails::controllers::instances {}
      $cls create $name
      [info object namespace $name]::my Trails_init
    }
    return $name
  }

  # Called by the route of an action
  proc dispatch {obj action req} {
    [info object namespace $obj]::my Trails_dispatch $action $req
  }

  # A message of the pubsub for a websocket controller of this worker
  proc ws_deliver {obj topic message} {
    if {![info object isa object $obj]} {
      ::trails::pubsub::unsubscribe $topic [list ::trails::controllers::ws_deliver $obj]
      return
    }
    [info object namespace $obj]::my Trails_ws_deliver $message
  }

  # Sends to the clients of a websocket controller in every worker (from a
  # job, a service, another controller):
  #   ::trails::controllers::ws_broadcast ChatController $text ?-room lobby? ?-type text?
  proc ws_broadcast {controller data args} {
    set opts [dict merge {-room "" -type text} $args]
    if {![string match ::* $controller]} { set controller ::controllers::$controller }
    ::trails::pubsub::publish ws:$controller \
      [dict create origin "" room [dict get $opts -room] data $data type [dict get $opts -type]]
  }

  # The routes of a controller instance: a list of dicts {methods path action}
  proc routes {obj} {
    [info object namespace $obj]::my Trails_routes
  }

  # Register the routes of every controller in tfast. Returns them
  proc register_all {} {
    set all {}
    foreach cls [controller_classes] {
      set obj [instance $cls]
      foreach r [routes $obj] {
        if {[dict get $r methods] eq "websocket"} {
          # the handshake is a GET: the roles are checked before it
          set enter {}
          if {[llength [dict get $r roles]]} {
            lappend enter [::trails::auth::require_middleware [dict get $r roles]]
          }
          # and the enter filters of the controller (a base that asks for
          # the second factor, for example), as for its actions
          lappend enter [list req "::trails::controllers::ws_enter [list $obj] \$req"]
          ::tfast::tfast websocket [dict get $r path] {*}$enter \
            [list {event sock data} "::trails::controllers::ws_event [list $obj] \$event \$sock \$data"]
          lappend all [dict merge $r [dict create controller $cls]]
          continue
        }
        set handler [list req "::trails::controllers::dispatch [list $obj [dict get $r action]] \$req"]
        foreach m [dict get $r methods] {
          ::tfast::tfast $m [dict get $r path] $handler
        }
        if {![string is true -strict [dict getdef [config_of $cls] csrf true]]} {
          ::trails::csrf::exempt [dict get $r path]
        }
        lappend all [dict merge $r [dict create controller $cls]]
      }
    }
    return $all
  }

  # Before the upgrade: the enter filters of the controller
  proc ws_enter {obj req} {
    [info object namespace $obj]::my Trails_ws_enter $req
  }

  # Called by the websocket of a controller
  proc ws_event {obj event sock data} {
    [info object namespace $obj]::my Trails_ws $event $sock $data
  }

  # The response of the value an action returned
  proc to_response {result} {
    if {[::tfast::http::is_response $result]} {
      return $result
    }
    if {![catch {::tfast::http::parse_response $result} resp]} {
      return $resp
    }
    ::tfast::render -text $result
  }

  catch {
    oo::class create AppController {
      superclass ::tools::props::Props
    }
  }

  oo::define AppController {
    # Cfg: the options of Controller. Name: Person. Folder: person (views).
    # Base: the path of the routes. Service: the service or "".
    # Action, Request: of the request being answered
    variable Cfg Name Folder Base Service Action Request TrailsReady TrailsActions

    constructor {args} {
      next -permits-new
    }

    method Trails_init {} {
      if {[info exists TrailsReady]} { return }
      set TrailsReady 1

      # a controller whose constructor does not call next
      if {![info exists [info object namespace [self]]::MyProps]} {
        my set_allowed_props -permits-new
      }

      set cls [info object class [self]]
      set Cfg [::trails::controllers::config_of $cls]
      set tail [namespace tail $cls]
      set Name [expr {[string match *Controller $tail] ? [string range $tail 0 end-10] : $tail}]
      set Folder [string tolower [string index $Name 0]][string range $Name 1 end]

      if {[dict exists $Cfg route-path]} {
        set Base [dict get $Cfg route-path]
      } elseif {$Folder eq "index"} {
        set Base ""
      } else {
        set Base /$Folder
      }
      set Base [dict getdef $Cfg route-prefix ""]$Base
      set Base [string trimright $Base /]
      if {$Base ne "" && ![string match /* $Base]} {
        set Base /$Base
      }

      # the tags of the HTML DSL, in the methods of the controller
      if {[string is true -strict [dict getdef $Cfg html-dsl true]]} {
        namespace eval [info object namespace [self]] {
          namespace import ::trails::html::*
        }
      }

      # the service <Name>Service, in the variable <name>Service
      set Service ""
      set scls ::services::${Name}Service
      if {[dict exists $Cfg service]} {
        set scls [dict get $Cfg service]
      }
      if {$scls ne "" && [info object isa class $scls]} {
        set Service [::trails::di::get $scls]
        set var [string tolower [string index $Name 0]][string range $Name 1 end]Service
        ::trails::di::declare [::trails::di::App_classes $cls] $var
        set [my varname $var] $Service
      }
      # the option inject: other services, mailers...
      ::trails::di::inject [self] [dict getdef $Cfg inject {}]
    }

    # ---- routes

    method Trails_roles_dict {spec} {
      if {[llength $spec] < 2 || [llength $spec] % 2} { return 0 }
      set actions [dict keys [my Trails_actions]]
      dict for {k v} $spec {
        if {$k ne "*" && $k ne "websocket" && $k ni $actions && ![dict exists $::trails::controllers::ScaffoldRoutes $k]} {
          return 0
        }
      }
      return 1
    }

    # The public methods that are actions, with the number of arguments
    # (the methods of a class do not change after it is loaded: computed once)
    method Trails_actions {} {
      if {[info exists TrailsActions]} {
        return $TrailsActions
      }
      set TrailsActions [my Trails_compute_actions]
    }

    method Trails_compute_actions {} {
      set cls [info object class [self]]
      set base [info class methods ::trails::controllers::AppController -all]
      set actions {}
      foreach m [info class methods $cls -all] {
        if {$m in $base || $m in $::trails::controllers::Reserved} { continue }
        set def [lindex [info class call $cls $m] 0]
        set definer [lindex $def 2]
        if {[lindex $def 3] ne "method" || [catch {info class definition $definer $m} d]} {
          continue
        }
        dict set actions $m [llength [lindex $d 0]]
      }
      return $actions
    }

    method Trails_routes {} {
      set actions [my Trails_actions]
      set scaffold [string is true -strict [dict getdef $Cfg scaffold false]]
      set allowed [dict getdef $Cfg allowed-methods {}]
      set routes {}
      set root [expr {$Base eq "" ? "/" : $Base}]

      set ws [string is true -strict [dict getdef $Cfg websocket false]]
      if {$ws} {
        lappend routes [dict create action websocket methods websocket path $root \
                          roles [my Trails_roles websocket]]
      }

      dict for {action spec} $::trails::controllers::ScaffoldRoutes {
        if {!$scaffold && ![dict exists $actions $action]} { continue }
        # the websocket answers at the path of the controller
        if {$ws && $action eq "index"} { continue }
        lassign $spec methods sub
        if {[dict exists $allowed $action]} {
          set methods [dict get $allowed $action]
        }
        lappend routes [dict create action $action \
                          methods [split $methods ,] \
                          path [expr {$sub eq "" ? $root : "$Base$sub"}] \
                          roles [my Trails_roles $action]]
      }

      dict for {action nargs} $actions {
        if {[dict exists $::trails::controllers::ScaffoldRoutes $action]} { continue }
        # GET (and HEAD) unless the option allowed-methods says otherwise:
        # an action that changes something must ask for POST, which
        # origin_check guards (a GET can come from any site, with the cookie)
        set methods [split [dict getdef $allowed $action get] ,]
        set roles [my Trails_roles $action]
        lappend routes [dict create action $action methods $methods path $Base/$action roles $roles]
        lappend routes [dict create action $action methods $methods path $Base/$action/:id roles $roles]
      }
      return $routes
    }

    # ---- dispatch

    method Trails_ws_enter {req} {
      set Action websocket
      set Request $req
      lassign [my Trails_filters websocket get] enter
      foreach f $enter {
        set result [my $f $req]
        if {[::tfast::http::is_response $result]} {
          return $result
        }
        if {![::tfast::http::is_request $result]} {
          return -code error -errorcode {TRAILS FILTER} "enter filter $f must return the request or a response"
        }
        set req $result
      }
      return $req
    }

    method Trails_dispatch {action req} {
      set Action $action
      set Request $req
      set roles [my Trails_roles $action]
      if {[llength $roles]} {
        set req [::trails::auth::require $roles $req]
        if {[::tfast::http::is_response $req]} {
          return $req
        }
      }
      set method [string tolower [dict get $req method]]
      lassign [my Trails_filters $action $method] enter leave recover

      foreach f $enter {
        set result [my $f $req]
        if {[::tfast::http::is_response $result]} {
          return $result
        }
        if {![::tfast::http::is_request $result]} {
          return -code error -errorcode {TRAILS FILTER} "enter filter $f must return the request or a response"
        }
        set req $result
        set Request $req
      }

      try {
        set actions [my Trails_actions]
        if {[dict exists $actions $action]} {
          if {[dict get $actions $action] == 0} {
            set result [my $action]
          } else {
            set result [my $action $req]
          }
        } else {
          set result [my Scaffold_$action $req]
        }
        set response [::trails::controllers::to_response $result]
      } on error {err opts} {
        if {![llength $recover]} {
          return -options $opts $err
        }
        set response ""
        foreach f $recover {
          set response [my $f $req $err]
        }
        if {![::tfast::http::is_response $response]} {
          return -options $opts $err
        }
      }

      foreach f $leave {
        set response [my $f $req $response]
        if {![::tfast::http::is_response $response]} {
          return -code error -errorcode {TRAILS FILTER} "leave filter $f must return a response"
        }
      }
      return $response
    }

    # The roles an action needs: the option roles is "admin,root" for every
    # action, or a dict {action roles ...} where * is every other action
    # and "" is none (public)
    #
    # A spec is a dict only when its keys are * or actions (or websocket):
    # {admin staff} and {admin, staff} are lists of roles, not a dict that
    # would leave every other action public
    method Trails_roles {action} {
      set spec [dict getdef $Cfg roles ""]
      if {![my Trails_roles_dict $spec]} {
        return [::trails::auth::parse_roles $spec]
      }
      if {[dict exists $spec $action]} {
        return [::trails::auth::parse_roles [dict get $spec $action]]
      }
      ::trails::auth::parse_roles [dict getdef $spec * ""]
    }

    # The filters of an action: {enter leave recover}, lists of methods.
    # Config filters: {action-or-* {method type methods} ...}, where the
    # value can also be a list of {method type methods}
    method Trails_filters {action method} {
      set enter {}
      set leave {}
      set recover {}
      dict for {key specs} [dict getdef $Cfg filters {}] {
        if {$key ne "*" && $key ne $action} { continue }
        if {[llength [lindex $specs 0]] == 1} {
          set specs [list $specs]
        }
        foreach spec $specs {
          lassign $spec name type methods
          if {$methods eq ""} { set methods * }
          set methods [string tolower $methods]
          if {$methods ne "*" && $method ni [split $methods ,]} { continue }
          switch -- $type {
            enter { lappend enter $name }
            leave { lappend leave $name }
            recover { lappend recover $name }
            default {
              return -code error -errorcode {TRAILS FILTER} "invalid filter type $type: use enter, leave or recover"
            }
          }
        }
      }
      set ms [info object methods [self] -all -private]
      foreach type {enter leave recover} {
        if {![llength [set $type]] && $type in $ms} {
          lappend $type $type
        }
      }
      list $enter $leave $recover
    }

    # ---- websocket: Controller {websocket true}
    #
    # The handshake is GET /<path>; its roles are those of the action
    # "websocket" (option roles). The events go to the methods:
    #   on_open {sock info}     info: path params query headers remote ctx
    #                           (ctx has user and roles, with auth)
    #   on_message {sock text}
    #   on_binary {sock bytes}
    #   on_close {sock}
    # The sockets belong to the worker (a thread): sockets, socket_info and
    # rooms see those of this worker; broadcast and broadcast_room reach
    # every worker, and every process with pubsub.store redis.

    method Trails_ws {event sock data} {
      my variable Sockets Rooms
      if {![info exists Sockets]} { set Sockets {} }
      if {![info exists Rooms]} { set Rooms {} }
      set method [dict get {open on_open text on_message binary on_binary close on_close} $event]
      switch -- $event {
        open {
          dict set Sockets $sock $data
          ::trails::pubsub::subscribe [my Trails_ws_topic] [list ::trails::controllers::ws_deliver [self]]
        }
      }
      try {
        if {$method in [info object methods [self] -all -private]} {
          if {$event eq "close"} {
            my $method $sock
          } else {
            my $method $sock $data
          }
        }
      } on error {err opts} {
        ${::trails::controllers::log}::error "websocket $event of [info object class [self]]: [dict get $opts -errorinfo]"
      } finally {
        if {$event eq "close"} {
          dict unset Sockets $sock
          foreach room [dict keys $Rooms] { my leave_room $sock $room }
        }
      }
      return
    }

    method Trails_ws_topic {} {
      return ws:[info object class [self]]
    }

    # A message of broadcast from a worker (this one's were sent already)
    method Trails_ws_deliver {message} {
      if {[dict get $message origin] eq [::trails::pubsub::me]} return
      my Trails_ws_send [dict get $message room] [dict get $message data] [dict get $message type] ""
    }

    # To the clients of this worker (of a room, or all): how many got it
    method Trails_ws_send {room data type except} {
      my variable Rooms
      if {$room eq ""} {
        set socks [my sockets]
      } elseif {[info exists Rooms] && [dict exists $Rooms $room]} {
        set socks [dict get $Rooms $room]
      } else {
        set socks {}
      }
      set n 0
      foreach sock $socks {
        if {$sock eq $except} { continue }
        if {[::tfast::ws_send $sock $data $type]} { incr n }
      }
      return $n
    }

    # Send to a client: false when it is closed
    method send {sock data {type text}} {
      ::tfast::ws_send $sock $data $type
    }

    # Send to every client of the controller, in every worker, but except
    # (a socket of this worker). Returns how many of this worker got it
    method broadcast {data {type text} {except ""}} {
      my broadcast_room "" $data $type $except
    }

    # Send to the clients in a room, in every worker
    method broadcast_room {room data {type text} {except ""}} {
      set n [my Trails_ws_send $room $data $type $except]
      ::trails::pubsub::publish [my Trails_ws_topic] \
        [dict create origin [::trails::pubsub::me] room $room data $data type $type]
      return $n
    }

    # A client in a room (a chat room, the page of an order...): it leaves
    # them all when it closes
    method join_room {sock room} {
      my variable Rooms
      if {![info exists Rooms]} { set Rooms {} }
      if {$sock ni [dict getdef $Rooms $room {}]} { dict lappend Rooms $room $sock }
      return
    }

    method leave_room {sock room} {
      my variable Rooms
      if {![info exists Rooms] || ![dict exists $Rooms $room]} return
      set left [lsearch -all -inline -exact -not [dict get $Rooms $room] $sock]
      if {[llength $left]} { dict set Rooms $room $left } else { dict unset Rooms $room }
      return
    }

    # The rooms of a client, or the rooms with clients (in this worker)
    method rooms {{sock ""}} {
      my variable Rooms
      if {![info exists Rooms]} { return {} }
      if {$sock eq ""} { return [dict keys $Rooms] }
      set out {}
      dict for {room socks} $Rooms { if {$sock in $socks} { lappend out $room } }
      return $out
    }

    # The clients of a room in this worker
    method room_sockets {room} {
      my variable Rooms
      if {![info exists Rooms]} { return {} }
      dict getdef $Rooms $room {}
    }

    method sockets {} {
      my variable Sockets
      if {![info exists Sockets]} { return {} }
      dict keys $Sockets
    }

    # The info of open of a client: path params query headers remote ctx
    method socket_info {sock {key ""}} {
      my variable Sockets
      if {![info exists Sockets] || ![dict exists $Sockets $sock]} { return "" }
      if {$key eq ""} { return [dict get $Sockets $sock] }
      dict getdef [dict get $Sockets $sock] $key ""
    }

    # The user of a client (with auth), or ""
    method socket_user {sock} {
      dict getdef [my socket_info $sock ctx] user ""
    }

    method close_socket {sock {code 1000} {reason ""}} {
      ::tfast::ws_close $sock $code $reason
    }

    # ---- helpers for actions

    # Make the response.
    #   -view NAME       a template: in the folder of the controller
    #                    (views/person/NAME.html), or /NAME from the root
    #   -model DICT      the data of the template (also -ctx)
    #   -tpl-text TEXT   a template in a string
    #   -json-entity E, -json-entities LIST   models as JSON
    #   -json-data VALUE ?-tpl TEMPLATE? ?-list 1?  a dict (or a list) as JSON, with sjson
    # Without a body option, the template of the action. Other options are
    # those of tfast's render: -text -html -json -status -headers...
    method render {args} {
      if {[llength $args] % 2} {
        return -code error -errorcode {TRAILS RENDER} "render: an option without a value"
      }
      set opts {}
      set ctx {}
      set view ""
      set tpltext ""
      set has_tpltext 0
      set has_body 0
      set jsondata ""
      set has_jsondata 0
      set tpl ""
      set islist 0
      foreach {k v} $args {
        switch -- $k {
          -view { set view $v }
          -model - -ctx { set ctx $v }
          -tpl-text { set tpltext $v; set has_tpltext 1 }
          -json-entity { lappend opts -json [::trails::domain::to_json $v]; set has_body 1 }
          -json-entities { lappend opts -json [::trails::domain::list_to_json $v]; set has_body 1 }
          -json-data { set jsondata $v; set has_jsondata 1 }
          -tpl { set tpl $v }
          -list { set islist [string is true -strict $v] }
          -text - -html - -json - -binary - -file - -stream - -body {
            lappend opts $k $v
            set has_body 1
          }
          default { lappend opts $k $v }
        }
      }
      if {$has_jsondata} {
        set cmd [expr {$islist ? "list" : "dict"}]
        set enc [list ::sjson::encode $cmd $jsondata -indent false]
        if {$tpl ne ""} { lappend enc -tpl $tpl }
        lappend opts -json [{*}$enc]
      } elseif {$has_tpltext} {
        lappend opts -html [::trails::views::render_text $tpltext [my Trails_ctx $ctx]]
      } elseif {$view ne "" || !$has_body} {
        if {$view eq ""} { set view $Action }
        lappend opts -html [my view $view $ctx]
      }
      ::tfast::render {*}$opts
    }

    # The HTML of a template of the controller
    method view {name {ctx {}}} {
      set folder [expr {$Folder eq "index" && ![file isdirectory [::trails::views::root]/index] ? "" : $Folder}]
      ::trails::views::render $name [my Trails_ctx $ctx] $folder
    }

    # what every template gets, besides the model: controller, action,
    # base, env, and the dict of the method view_context, when the
    # controller has one (the user and the cart of a layout, for example)
    method Trails_ctx {ctx} {
      set base [dict create \
                  controller $Folder \
                  action $Action \
                  base [expr {$Base eq "" ? "/" : $Base}] \
                  prefix [string trimright $Base /] \
                  csrf_token [::trails::csrf::token $Request] \
                  t [::trails::i18n::tree] \
                  locale [::trails::i18n::current] \
                  locales [::trails::i18n::locales] \
                  csrf_field [::trails::csrf::field $Request] \
                  flash [::trails::session::flashes] \
                  env [::trails::configs::getenv]]
      if {"view_context" in [info object methods [self] -all]} {
        set base [dict merge $base [my view_context $Request]]
      }
      dict merge $base $ctx
    }

    # The session: my session get|set|unset|exists|all|clear|destroy|regenerate|id ...
    method session {cmd args} {
      tailcall ::trails::session::$cmd {*}$args
    }

    # The cache: my cache fetch key ttl {script}, my cache get key ... (the
    # script of fetch runs in the action)
    method cache {cmd args} {
      tailcall ::trails::cache::$cmd {*}$args
    }

    # The page of the request of a model or a service: items (dicts),
    # total, page, pages and the links ({{result|pager|safe}}).
    #   my paginate $req ::domain::Product {active = 1} {} -orderby {name} ?-per 20?
    method paginate {req source args} {
      ::trails::pagination::page $req $source {*}$args
    }

    # The URL of an asset with its version: my asset css/main.css
    method asset {name} {
      ::trails::assets::path $name
    }

    # A message for the next request: my flash notice "Saved"; -now: this one
    method flash {key value args} {
      if {"-now" in $args} {
        ::trails::session::flash_now $key $value
      } else {
        ::trails::session::flash $key $value
      }
    }

    method redirect {url {status 302}} {
      ::tfast::redirect $url $status
    }

    # A JSON response from a dict or list, with sjson
    method json {value {tpl ""} {status 200}} {
      my render -json-data $value -tpl $tpl -status $status
    }

    method not_found {{message "Not Found"}} {
      if {[my wants_json $Request]} {
        return [my json [dict create error $message] {error str} 404]
      }
      ::tfast::render -status 404 -text $message
    }

    # Does the client want JSON? An Accept with JSON (and not HTML), or a
    # JSON body
    method wants_json {req} {
      set accept [string tolower [::tfast::req header $req accept]]
      if {[string match *json* $accept] && ![string match *html* $accept]} {
        return 1
      }
      string match *json* [string tolower [dict get $req ctype]]
    }

    # The values sent: a JSON body, or the form, without _method
    method input {req} {
      if {[string match *json* [string tolower [dict get $req ctype]]]} {
        set values [::tfast::req json $req]
      } else {
        set values [::tfast::req form $req]
      }
      dict unset values _method
      return $values
    }

    # The values of the form (or JSON) for a model, in the types of its
    # fields (see ::trails::domain::bind): the fields of -permit, else of
    # the option permit, else every field but the key. -model: the model
    # (default: the domain of the controller). -into ENTITY: set them in
    # the entity too. A checkbox not sent is 0 when the body is a form
    method bind {req args} {
      set o [dict merge {-model "" -permit {} -into ""} $args]
      set cls [dict get $o -model]
      if {$cls eq ""} {
        if {[dict get $o -into] ne ""} {
          set cls [info object class [dict get $o -into]]
        } else {
          set cls [my Trails_domain]
        }
      }
      set permit [dict get $o -permit]
      if {![llength $permit]} { set permit [dict getdef $Cfg permit {}] }
      set form [regexp -nocase {^(application/x-www-form-urlencoded|multipart/form-data)} [dict get $req ctype]]
      set values [::trails::domain::bind $cls [my input $req] -permit $permit -checkboxes $form]
      if {[dict get $o -into] ne ""} {
        [dict get $o -into] props {*}$values
      }
      return $values
    }

    # The model of the controller: the option domain, the domain of its
    # service, or ::domain::<Name>
    method Trails_domain {} {
      if {[dict exists $Cfg domain]} {
        set d [dict get $Cfg domain]
        return [expr {[string match ::* $d] ? $d : "::domain::$d"}]
      }
      if {$Service ne "" && ![catch {$Service domain} d]} { return $d }
      set d ::domain::$Name
      if {[::trails::domain::is_model $d]} { return $d }
      return -code error -errorcode {TRAILS BIND} "[info object class [self]] has no model: use bind -model"
    }

    # A message of the locale of the request (see ::trails::i18n::t)
    method t {key args} {
      ::trails::i18n::t $key {*}$args
    }

    # The parameter of the route, the form or the query
    method param {req name {default ""}} {
      ::tfast::req param $req $name $default
    }

    # The service of the controller, or the instance of a service by name
    method service {{name ""}} {
      if {$name eq ""} {
        return $Service
      }
      ::trails::di::get $name
    }

    # The instance of a mailer by name
    method mailer {name} {
      ::trails::di::get $name
    }

    # The model of the controller: the option domain, the service's, else
    # ::domain::<Name>. "" when there is none
    method domain {} {
      if {[dict exists $Cfg domain]} {
        set d [dict get $Cfg domain]
        return [expr {[string match ::* $d] ? $d : "::domain::$d"}]
      }
      if {$Service ne "" && [::trails::services::domain_of [info object class $Service]] ne ""} {
        return [$Service domain]
      }
      set d ::domain::$Name
      if {[::trails::domain::is_model $d]} {
        return $d
      }
      return ""
    }

    method action {} { return $Action }
    method request {} { return $Request }
    method base {} { return [expr {$Base eq "" ? "/" : $Base}] }

    # ---- scaffold: default actions

    # The service of the scaffold: the controller's, else a plain one for
    # the domain
    method Scaffold_service {} {
      if {$Service ne ""} {
        return $Service
      }
      set d [my domain]
      if {$d eq ""} {
        return -code error -errorcode {TRAILS SCAFFOLD} \
          "[info object class [self]]: the scaffold needs a domain (option domain, or ::domain::$Name)"
      }
      set name ::trails::controllers::instances::${Name}ScaffoldService
      if {![info object isa object $name]} {
        oo::class create ${name}Class {
          superclass ::trails::services::AppService
        }
        ${name}Class create $name
        oo::objdefine $name method domain {} [list return $d]
      }
      return $name
    }

    # data of the templates of the scaffold
    method Scaffold_ctx {args} {
      set d [[my Scaffold_service] domain]
      set key [::trails::domain::key $d]
      set fields [lsearch -all -inline -not -exact [::trails::domain::fields $d] $key]
      dict merge [dict create title $Name key $key fields $fields errors {} messages {}] $args
    }

    method Scaffold_id {req} {
      ::tfast::req params $req id
    }

    method Scaffold_index {req} {
      set svc [my Scaffold_service]
      set key [::trails::domain::key [$svc domain]]
      set result [::trails::pagination::page $req $svc -orderby $key -objects 1]
      set items [dict get $result items]
      try {
        if {[my wants_json $req]} {
          return [my render -json-entities $items -headers [list X-Total-Count [dict get $result total]]]
        }
        dict set result items [::trails::domain::to_dicts $items]
        my render -view index -model [my Scaffold_ctx items [dict get $result items] page $result]
      } finally {
        foreach e $items { $e destroy }
      }
    }

    method Scaffold_show {req} {
      set item [[my Scaffold_service] get [my Scaffold_id $req]]
      if {$item eq ""} {
        return [my not_found]
      }
      try {
        if {[my wants_json $req]} {
          return [my render -json-entity $item]
        }
        my render -view show -model [my Scaffold_ctx item [::trails::domain::to_dict $item]]
      } finally {
        $item destroy
      }
    }

    method Scaffold_create {req} {
      my render -view create -model [my Scaffold_ctx item {}]
    }

    method Scaffold_edit {req} {
      set item [[my Scaffold_service] get [my Scaffold_id $req]]
      if {$item eq ""} {
        return [my not_found]
      }
      try {
        my render -view edit -model [my Scaffold_ctx item [::trails::domain::to_dict $item]]
      } finally {
        $item destroy
      }
    }

    # The values a form or JSON may set: the option permit (fields), else
    # every field of the model but the key. A model with fields a client
    # must not set (roles, user_id, price...) needs permit
    method Scaffold_values {req} {
      my bind $req -model [[my Scaffold_service] domain]
    }

    # An error of the database: the message in the log (and in dev), not
    # to the client
    method Scaffold_db_error {err} {
      ${::trails::controllers::log}::error "[info object class [self]]: $err"
      if {[::trails::configs::config is_dev]} {
        return [dict create _ $err]
      }
      dict create _ "could not save"
    }

    method Scaffold_save {req} {
      set values [my Scaffold_values $req]
      try {
        set item [[my Scaffold_service] create $values]
      } trap {TRAILS VALIDATION} {err opts} {
        return [my Scaffold_invalid $req create $values [lindex [dict get $opts -errorcode] 2]]
      } trap {TCLDB} {err} {
        return [my Scaffold_invalid $req create $values [my Scaffold_db_error $err]]
      }
      try {
        set id [$item prop [::trails::domain::key [info object class $item]]]
        if {[my wants_json $req]} {
          set resp [my render -status 201 -json-entity $item]
          return [::tfast::resp header $resp Location [string trimright [my base] /]/$id]
        }
        my redirect [string trimright [my base] /]/$id 303
      } finally {
        $item destroy
      }
    }

    method Scaffold_update {req} {
      set id [my Scaffold_id $req]
      set values [my Scaffold_values $req]
      try {
        set item [[my Scaffold_service] update $id $values]
      } trap {TRAILS VALIDATION} {err opts} {
        dict set values [::trails::domain::key [[my Scaffold_service] domain]] $id
        return [my Scaffold_invalid $req edit $values [lindex [dict get $opts -errorcode] 2]]
      } trap {TCLDB} {err} {
        dict set values [::trails::domain::key [[my Scaffold_service] domain]] $id
        return [my Scaffold_invalid $req edit $values [my Scaffold_db_error $err]]
      }
      if {$item eq ""} {
        return [my not_found]
      }
      try {
        if {[my wants_json $req]} {
          return [my render -json-entity $item]
        }
        my redirect [string trimright [my base] /]/$id 303
      } finally {
        $item destroy
      }
    }

    method Scaffold_delete {req} {
      if {![[my Scaffold_service] delete [my Scaffold_id $req]]} {
        return [my not_found]
      }
      if {[my wants_json $req]} {
        return [::tfast::render -status 204]
      }
      my redirect [my base] 303
    }

    # 422: the errors, as JSON or in the form again
    method Scaffold_invalid {req view values errors} {
      if {[my wants_json $req]} {
        return [my json [dict create errors $errors] {errors {dict {}}} 422]
      }
      my render -status 422 -view $view -model [my Scaffold_ctx item $values errors $errors messages [dict values $errors]]
    }
  }
}
