# The console: Tcl in the server, with the application loaded (models,
# services, the database). A page at /console, and ./app.tcl console.
#
# plugins:
#   console:
#     enabled: dev          # dev (default): only in dev; true: in every
#                           # environment; false: off
#     path: /console
#     roles: admin          # of auth; without auth, only from localhost
#                           # in dev
#     second_factor: true   # the user needs the second factor (TOTP). In
#                           # production always, whatever this says
#     confirm_minutes: 30   # production: how long a code opens the console
#     setup: /account/security   # where it is turned on (else 403)
#     max_output: 1048576   # bytes of output kept
#
# The code runs in the worker that answers, in a namespace of its own that
# is new at each run (nothing is kept from one run to the next), and puts
# to stdout goes to the page. With "rollback", it runs in a transaction that
# is rolled back at the end. Each run goes to the log, with the user and the
# code. There is no time limit: a loop that does not end holds the worker.
#
# In production the session is not enough: the console asks for a code of
# the authenticator, and a signed cookie, only of the console, keeps the
# confirmation for confirm_minutes. The end of the session ends it too.
::trails::plugins::define console {
  version 0.1
  description "Tcl in the server, with the application loaded"
  defaults {
    enabled dev path /console roles admin second_factor true setup ""
    max_output 1048576 confirm_minutes 30
  }
  http {
    ::trails::plugins::console::routes
  }
  commands {
    console {args} {
      ::trails::plugins::console::cli {*}$args
    }
  }
}

namespace eval ::trails::plugins::console {

  variable log [logger::init ::trails::console]
  variable Out ""
  variable Max 0

  proc opt {key} { ::trails::plugins::option console $key }

  proc enabled {} {
    set e [opt enabled]
    if {$e eq "dev"} { return [::trails::configs::config is_dev] }
    string is true -strict $e
  }

  # The routes, when the console is on
  proc routes {} {
    variable log
    if {![enabled]} { return {} }
    set path [string trimright [opt path] /]
    set enter {}
    if {[::trails::auth::enabled]} {
      set roles [::trails::auth::parse_roles [opt roles]]
      if {![llength $roles]} {
        return -code error -errorcode {TRAILS PLUGIN} "console: roles must not be empty"
      }
      lappend enter [::trails::auth::require_middleware $roles]
      if {[::trails::configs::config is_prod]} {
        if {![::trails::auth::has_field totp_secret]} {
          ${log}::error "console: off, in production it needs the second factor (the field totp_secret in [::trails::auth::model])"
          return {}
        }
        if {![string is true -strict [opt second_factor]]} {
          ${log}::warn "console: second_factor: false is ignored in production"
        }
      }
      lappend enter {req { ::trails::plugins::console::second_factor $req }}
    } elseif {[::trails::configs::config is_dev]} {
      lappend enter {req { ::trails::plugins::console::local_only $req }}
    } else {
      ${log}::error "console: off, it needs auth outside dev"
      return {}
    }
    ::tfast::tfast get $path {*}$enter {req { ::trails::plugins::console::confirmed page $req }}
    ::tfast::tfast post $path/run {*}$enter {req { ::trails::plugins::console::confirmed run_action $req }}
    ${log}::warn "console at $path: it runs Tcl in the server"
    set roles [expr {[::trails::auth::enabled] ? [::trails::auth::parse_roles [opt roles]] : {}}]
    set routes [list [dict create methods get path $path action console controller {} roles $roles] \
                     [dict create methods post path $path/run action console.run controller {} roles $roles]]
    if {[::trails::auth::enabled]} {
      # by user, not by address: six digits are few
      ::tfast::tfast use $path/verify -method post \
        [::tfast::middleware::rate_limit limit 5 per 300 name trails_console key ::trails::plugins::console::RateKey]
      ::tfast::tfast post $path/verify {*}$enter {req { ::trails::plugins::console::verify_action $req }}
      lappend routes [dict create methods post path $path/verify action console.verify controller {} roles $roles]
    }
    if {[ai?]} {
      ::tfast::tfast post $path/ai {*}$enter {req { ::trails::plugins::console::confirmed ai_action $req }}
      lappend routes [dict create methods post path $path/ai action console.ai controller {} roles $roles]
    }
    return $routes
  }

  # The plugin ai is loaded, with "console" on: the page asks it for code
  proc ai? {} {
    expr {"ai" in [::trails::plugins::names]
          && [string is true -strict [::trails::plugins::option ai console]]}
  }

  # POST {prompt ?code?}: JSON {code} or {error}; the code is not run
  proc ai_action {req} {
    variable log
    if {[string match *json* [dict get $req ctype]]} {
      set in [::tfast::req json $req]
    } else {
      set in [::tfast::req form $req]
    }
    set prompt [string trim [dict getdef $in prompt ""]]
    if {$prompt eq ""} {
      return [::tfast::render -status 400 -json {{"error":"prompt is empty"}}]
    }
    ${log}::notice "console ai by [::tfast::req get $req user]: $prompt"
    if {[catch {::trails::ai::console_code $prompt [dict getdef $in code ""]} code]} {
      ${log}::error "console ai: $code"
      return [::tfast::render -status 502 -json "{\"error\":[json::write string $code]}"]
    }
    ::tfast::render -json "{\"code\":[json::write string $code]}"
  }

  # In production always; elsewhere, as the option says
  proc second_factor? {} {
    expr {[::trails::configs::config is_prod] || [string is true -strict [opt second_factor]]}
  }

  # Enter: the user has the second factor on
  proc second_factor {req} {
    if {![second_factor?]} { return $req }
    set user [::trails::auth::current_user $req]
    if {$user eq ""} { return [::tfast::render -status 403 -text Forbidden] }
    set ok [expr {![catch {$user prop totp_secret} s] && $s ne ""}]
    $user destroy
    if {$ok} { return $req }
    if {[opt setup] ne "" && [dict get $req method] eq "GET"} {
      return [::tfast::redirect [opt setup] 303]
    }
    ::tfast::render -status 403 -text "Forbidden: the console needs the second factor"
  }

  # ---- the confirmation, in production: a code of the authenticator, then
  # the cookie EXPIRES.SIGNATURE. It is signed with the state of the user:
  # a logout, a new password or a new secret ends it

  variable Cookie trails_console

  proc Sign {user expires} {
    set id [$user prop [::trails::domain::key [::trails::auth::model]]]
    ::trails::auth::crypto::b64url [::trails::auth::crypto::hmac sha256 [::trails::auth::secret] \
      "console|$id|$expires|[::trails::auth::State $user]"]
  }

  proc Seconds {} {
    set m [opt confirm_minutes]
    if {![string is integer -strict $m] || $m < 1} { set m 30 }
    expr {$m * 60}
  }

  proc confirmed? {req} {
    variable Cookie
    lassign [split [::tfast::req cookies $req $Cookie ""] .] expires sig
    set now [clock seconds]
    # (no longer than confirm_minutes says now, if it was changed)
    if {![string is wideinteger -strict $expires] || $sig eq "" || $expires <= $now
        || $expires > $now + [Seconds]} {
      return 0
    }
    set user [::trails::auth::current_user $req]
    if {$user eq ""} { return 0 }
    set ok [::trails::auth::crypto::equal [Sign $user $expires] $sig]
    $user destroy
    return $ok
  }

  # Run the action, when confirmed; else the page asks for the code, and its
  # requests get a 403. In the handler, not in an enter of the route: those
  # run before the middlewares csrf (the token of the form) and i18n
  proc confirmed {action req} {
    if {![::trails::configs::config is_prod] || [confirmed? $req]} { return [$action $req] }
    if {[dict get $req method] in {GET HEAD}} { return [verify_page $req] }
    ::tfast::render -status 403 \
      -json [::sjson::encode dict [dict create error [::trails::i18n::t console.verify.expired] verify 1] \
               -tpl {error str verify bool} -indent false]
  }

  proc RateKey {req} { ::tfast::req get $req user [dict get $req remote] }

  proc verify_page {req {status 200} {error ""}} {
    set ctx [dict create path [string trimright [opt path] /] error $error \
               csrf_field [::trails::csrf::field $req] t [::trails::i18n::tree] \
               locale [::trails::i18n::current] env [::trails::configs::getenv] \
               user [::tfast::req get $req user]]
    set resp [::tfast::render -status $status \
      -html [::trails::views::render_file [::trails::views::find /trails-console/verify.html] $ctx]]
    ::tfast::resp header $resp Cache-Control no-store
  }

  # POST {code}: the cookie, and back to the console
  proc verify_action {req} {
    variable log
    variable Cookie
    set path [string trimright [opt path] /]
    set user [::trails::auth::current_user $req]
    if {$user eq ""} { return [::tfast::render -status 403 -text Forbidden] }
    try {
      if {![::trails::auth::use_totp $user [::tfast::req form $req code ""]]} {
        ${log}::warn "console: wrong code of [$user prop username] from [dict get $req remote]"
        return [verify_page $req 422 [::trails::i18n::t console.verify.wrong]]
      }
      ${log}::notice "console: [$user prop username] confirmed the second factor from [dict get $req remote]"
      set expires [expr {[clock seconds] + [Seconds]}]
      set opts [list -maxage [Seconds] -httponly 1 -samesite Strict -path $path]
      if {[string is true -strict [::trails::auth::cfg secure_cookie false]]} { lappend opts -secure 1 }
      return [::tfast::resp cookie [::tfast::redirect $path 303] $Cookie $expires.[Sign $user $expires] {*}$opts]
    } finally {
      $user destroy
    }
  }

  proc local_only {req} {
    if {[dict get $req remote] in {127.0.0.1 ::1 localhost}} { return $req }
    ::tfast::render -status 403 -text "Forbidden: the console without auth answers only to localhost"
  }

  proc page {req} {
    set ctx [dict create path [string trimright [opt path] /] \
               csrf_token [::trails::csrf::token $req] t [::trails::i18n::tree] \
               locale [::trails::i18n::current] env [::trails::configs::getenv] \
               user [::tfast::req get $req user] \
               rollback [expr {[::trails::database::active?] ? 1 : 0}] ai [ai?]]
    set file [::trails::views::find /trails-console/index.html]
    ::tfast::render -html [::trails::views::render_file $file $ctx]
  }

  # POST {code ?rollback?} (JSON or form): JSON {result output error time_ms rolled_back}
  proc run_action {req} {
    variable log
    if {[string match *json* [dict get $req ctype]]} {
      set in [::tfast::req json $req]
    } else {
      set in [::tfast::req form $req]
    }
    set code [dict getdef $in code ""]
    set rollback [string is true -strict [dict getdef $in rollback false]]
    set who [::tfast::req get $req user]
    ${log}::notice "console: [expr {$who eq "" ? [dict get $req remote] : $who}] runs[expr {$rollback ? " (rollback)" : ""}]:\n$code"
    set r [run $code $rollback]
    ::tfast::render -json [::sjson::encode dict $r -indent false \
      -tpl {result str output str error str time_ms int rolled_back bool}]
  }

  # Run code: a dict {result output error time_ms rolled_back}
  proc run {code {rollback 0}} {
    variable Out
    variable Max
    set Out ""
    set Max [opt max_output]
    if {$Max eq ""} { set Max 1048576 }
    set ns ::trails::console::session
    if {[namespace exists $ns]} { namespace delete $ns }
    namespace eval $ns {}
    # puts to stdout (or without channel) goes to the page
    proc ${ns}::puts {args} {
      set nl 1
      if {[lindex $args 0] eq "-nonewline"} { set nl 0; set args [lrange $args 1 end] }
      if {[llength $args] == 2 && [lindex $args 0] ni {stdout}} {
        return [::puts {*}[expr {$nl ? {} : {-nonewline}}] {*}$args]
      }
      ::trails::plugins::console::Write "[lindex $args end][expr {$nl ? "\n" : ""}]"
    }
    set rolled 0
    set start [clock microseconds]
    if {$rollback && [::trails::database::active?]} {
      catch {
        $::tcldb::ds with_transaction {
          set rc [catch {namespace eval $ns $code} result opts]
          throw {TRAILS CONSOLE ROLLBACK} rollback
        }
      } err eopts
      if {![info exists rc]} {
        # the transaction itself failed
        set rc 1
        set result $err
        set opts $eopts
      } else {
        set rolled 1
      }
    } else {
      set rc [catch {namespace eval $ns $code} result opts]
    }
    set ms [expr {([clock microseconds] - $start) / 1000}]
    namespace delete $ns
    set error ""
    if {$rc == 1} {
      set error [dict get $opts -errorinfo]
      set result ""
    }
    dict create result [Cut $result] output $Out error $error time_ms $ms rolled_back $rolled
  }

  proc Write {text} {
    variable Out
    variable Max
    if {[string length $Out] < $Max} {
      append Out $text
      if {[string length $Out] >= $Max} {
        set Out "[string range $Out 0 $Max-1]\n... (output cut at $Max bytes)\n"
      }
    }
  }

  proc Cut {text} {
    variable Max
    if {[string length $text] > $Max} {
      return "[string range $text 0 $Max-1]\n... (cut)"
    }
    return $text
  }

  # ./app.tcl console ?env? ?-e CODE | FILE?: the code, the file, or a
  # REPL, in the global namespace, with the application loaded
  proc cli {args} {
    if {[lindex $args 0] eq "-e"} {
      set r [uplevel #0 [lindex $args 1]]
      if {$r ne ""} { puts $r }
      return
    }
    if {[llength $args] == 1} {
      uplevel #0 [list source [lindex $args 0]]
      return
    }
    if {[llength $args]} {
      return -code error "usage: ./app.tcl console ?env? ?-e CODE | FILE?"
    }
    puts "trails console ([::trails::configs::getenv]): Tcl with the application loaded. exit or Ctrl-D to leave"
    set buffer ""
    while 1 {
      puts -nonewline [expr {$buffer eq "" ? "trails> " : "     > "}]
      flush stdout
      if {[gets stdin line] < 0} { puts ""; break }
      append buffer $line \n
      if {![info complete $buffer]} { continue }
      set code [string trim $buffer]
      set buffer ""
      if {$code in {exit quit}} { break }
      if {$code eq ""} { continue }
      if {[catch {uplevel #0 $code} r opts]} {
        puts stderr [dict get $opts -errorinfo]
      } elseif {$r ne ""} {
        puts $r
      }
    }
  }
}
