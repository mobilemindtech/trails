# Authentication with users in the database, and security by roles.
#
# auth:
#   enabled: true
#   secret: ${AUTH_SECRET}        # signs the sessions: 32 characters or more
#   model: ::domain::User         # fields: username password roles active totp_secret
#   max_age: 86400                # seconds of a session
#   secure_cookie: false          # true behind HTTPS
#   login: /login                 # routes of login and logout ("" for none)
#   logout: /logout
#   home: /                       # where a login goes without ?next=
#   after_logout: /login          # where a logout goes
#   min_password: 8
#   login_rate: 10 60             # tries per seconds from one address
#   login_view: login.html        # template of the login page (else a default one)
#   messages:                     # of the login page: invalid, inactive, otp, locked, unconfirmed
#     invalid: invalid username or password
#   rules:                        # paths and the roles they need
#     - path: /admin
#       roles: admin
#
# A request with a valid session (cookie, or Authorization: Bearer TOKEN)
# gets the user: req get $req user, user_id, roles. Roles "*" means any
# user that is logged in.
namespace eval ::trails::auth {

  namespace import ::trails::configs::config

  variable log [logger::init ::trails::auth]
  variable cookie trails_session

  namespace export enabled current_user login_user check require require_middleware \
    create_user set_password start_session end_session

  proc enabled {} {
    string is true -strict [config getdef auth enabled false]
  }

  proc cfg {key default} {
    config getdef auth $key $default
  }

  proc secret {} {
    set s [cfg secret ""]
    if {[string length $s] < 32} {
      return -code error -errorcode {TRAILS AUTH} "auth.secret must have 32 characters or more"
    }
    return $s
  }

  proc model {} {
    set m [cfg model ::domain::User]
    if {![::trails::domain::is_model $m]} {
      return -code error -errorcode {TRAILS AUTH} "auth.model $m is not a model (./app.tcl generate auth)"
    }
    return $m
  }

  proc has_field {field} {
    expr {$field in [::trails::domain::fields [model]]}
  }

  # ---- users

  # usernames (often e-mails) are the same in any case
  proc find_user {username} {
    [model] find {lower(username) = lower(:u)} [dict create u [string trim $username]]
  }

  proc get_user {id} {
    if {![string is integer -strict $id]} { return "" }
    [model] get $id
  }

  proc roles_of {user} {
    lsearch -all -inline -not -exact [split [string map {" " ""} [$user prop roles]] ,] {}
  }

  proc active? {user} {
    if {![has_field active]} { return 1 }
    set a [$user prop active]
    expr {$a eq "" || [string is true -strict $a]}
  }

  # Check username, password and, when the user has a TOTP secret, the
  # code. Returns {ok USER} or {error REASON}: REASON is invalid, locked
  # (too many wrong passwords), inactive, unconfirmed (the e-mail, with
  # auth.confirm_email) or otp (a code is needed or wrong). The USER must
  # be destroyed
  proc login_user {username password {otp ""}} {
    if {[::trails::auth::account::locked? $username]} {
      return {error locked}
    }
    set user [find_user $username]
    if {$user eq ""} {
      # the same time as a wrong password
      ::trails::auth::password::verify $password [Dummy]
      ::trails::auth::account::failed $username
      return {error invalid}
    }
    if {![::trails::auth::password::verify $password [$user prop password]]} {
      $user destroy
      ::trails::auth::account::failed $username
      return {error invalid}
    }
    if {![active? $user]} {
      $user destroy
      return {error inactive}
    }
    if {![::trails::auth::account::confirmed? $user]} {
      $user destroy
      return {error unconfirmed}
    }
    if {[has_field totp_secret] && [$user prop totp_secret] ne ""} {
      if {![use_totp $user $otp]} {
        $user destroy
        return {error otp}
      }
    }
    ::trails::auth::account::succeeded $username
    if {[::trails::auth::password::outdated [$user prop password]]} {
      $user prop password [::trails::auth::password::hash $password]
      $user save
    }
    list ok $user
  }

  # Check a TOTP code of the user. With the field totp_step in the model,
  # a code (a step) already used is refused, and the step is saved
  proc use_totp {user otp} {
    set step [::trails::auth::totp::step_of [$user prop totp_secret] $otp]
    if {$step eq ""} { return 0 }
    if {[has_field totp_step]} {
      set last [$user prop totp_step]
      if {[string is integer -strict $last] && $step <= $last} {
        return 0
      }
      $user prop totp_step $step
      $user save
    }
    return 1
  }

  variable dummy ""
  proc Dummy {} {
    variable dummy
    if {$dummy eq ""} {
      set dummy [::trails::auth::password::hash [::trails::auth::crypto::random_token 8]]
    }
    return $dummy
  }

  # ---- sessions: ID.EXPIRES.SIGNATURE, signed with the secret and the
  # state of the user: a part of the password hash, the TOTP secret and,
  # when the model has it, session_version. A new password, turning the
  # second factor on or off, or a new session_version (logout, revoke)
  # ends the sessions

  proc State {user} {
    set state [string range [$user prop password] end-15 end]
    if {[has_field totp_secret]} {
      append state | [$user prop totp_secret]
    }
    if {[has_field session_version]} {
      # empty in a new entity, 0 (the default) once read from the table
      set v [$user prop session_version]
      append state | [expr {[string is integer -strict $v] ? $v : 0}]
    }
    return $state
  }

  proc Sign {id expires state} {
    ::trails::auth::crypto::b64url [::trails::auth::crypto::hmac sha256 [secret] \
      "$id.$expires.$state"]
  }

  proc token {user} {
    set id [$user prop [::trails::domain::key [model]]]
    set expires [expr {[clock seconds] + [cfg max_age 86400]}]
    return "$id.$expires.[Sign $id $expires [State $user]]"
  }

  # End every session of the user (needs the field session_version)
  proc revoke_sessions {user} {
    if {![has_field session_version]} {
      return -code error -errorcode {TRAILS AUTH} "revoke_sessions needs the field session_version in [model]"
    }
    set v [$user prop session_version]
    $user prop session_version [expr {([string is integer -strict $v] ? $v : 0) + 1}]
    $user save
  }

  # The user of a token, or ""
  proc user_of_token {token} {
    lassign [split $token .] id expires sig
    if {![string is integer -strict $id] || ![string is integer -strict $expires] || $sig eq ""} {
      return ""
    }
    if {$expires < [clock seconds]} {
      return ""
    }
    set user [get_user $id]
    if {$user eq ""} {
      return ""
    }
    if {![::trails::auth::crypto::equal [Sign $id $expires [State $user]] $sig] || ![active? $user]} {
      $user destroy
      return ""
    }
    return $user
  }

  proc request_token {req} {
    set h [::tfast::req header $req authorization]
    if {[regexp -nocase {^Bearer\s+(\S+)$} $h -> t]} {
      return $t
    }
    variable cookie
    ::tfast::req cookies $req $cookie ""
  }

  # Filter of every request: the user of the session in the request
  proc authenticate {req} {
    set token [request_token $req]
    if {$token eq ""} {
      return $req
    }
    set user [user_of_token $token]
    if {$user eq ""} {
      return $req
    }
    try {
      set req [::tfast::req set $req user [$user prop username]]
      set req [::tfast::req set $req user_id [$user prop [::trails::domain::key [model]]]]
      set req [::tfast::req set $req roles [roles_of $user]]
    } finally {
      $user destroy
    }
    return $req
  }

  # The user of the request (an entity to destroy), or ""
  proc current_user {req} {
    set id [::tfast::req get $req user_id]
    if {$id eq ""} { return "" }
    get_user $id
  }

  # ---- roles

  # Does the request have one of the roles? "*": any user
  proc check {req roles} {
    if {[::tfast::req get $req user] eq ""} {
      return 0
    }
    if {"*" in $roles} {
      return 1
    }
    foreach role [::tfast::req get $req roles] {
      if {$role in $roles} {
        return 1
      }
    }
    return 0
  }

  # The request, or the answer when it lacks the roles: without a user,
  # 401 (JSON or API) or a redirect to the login page; else 403
  proc require {roles req} {
    if {[check $req $roles]} {
      return $req
    }
    if {[::tfast::req get $req user] ne ""} {
      return [::tfast::render -status 403 -text Forbidden]
    }
    set login [cfg login /login]
    if {$login ne "" && [wants_html $req] && [dict get $req method] in {GET HEAD}} {
      return [::tfast::redirect "$login?next=[::trails::auth::totp::Enc [dict get $req target]]" 303]
    }
    set resp [::tfast::render -status 401 -text Unauthorized]
    ::tfast::resp header $resp WWW-Authenticate Bearer
  }

  proc wants_html {req} {
    set accept [string tolower [::tfast::req header $req accept]]
    if {[string match *json* $accept] && ![string match *html* $accept]} {
      return 0
    }
    if {[::tfast::req header $req authorization] ne "" || [::tfast::req header $req upgrade] ne ""} {
      return 0
    }
    expr {![string match *json* [string tolower [dict get $req ctype]]]}
  }

  # A middleware of tfast: {req} that requires the roles
  proc require_middleware {roles} {
    list req "::trails::auth::require [list $roles] \$req"
  }

  # Roles from "admin,root" or a list
  proc parse_roles {value} {
    lsearch -all -inline -not -exact [split [string map {" " ","} $value] ,] {}
  }

  # ---- configuration of the server

  proc configure {} {
    if {![enabled]} {
      return {}
    }
    secret
    model
    if {[config is_prod] && [string match insecure* [cfg secret ""]]} {
      return -code error -errorcode {TRAILS AUTH} "auth.secret: set AUTH_SECRET in production"
    }
    ::tfast::tfast register filter proc {enter ::trails::auth::authenticate}

    set routes {}
    foreach rule [cfg rules {}] {
      set path [dict getdef $rule path ""]
      set roles [parse_roles [dict getdef $rule roles ""]]
      if {$path eq "" || ![llength $roles]} {
        return -code error -errorcode {TRAILS CONFIG} "auth.rules: path and roles are required: $rule"
      }
      ::tfast::tfast use $path [require_middleware $roles]
    }

    set login [cfg login /login]
    if {$login ne ""} {
      set rate [cfg login_rate {10 60}]
      if {[llength $rate] == 2} {
        ::tfast::tfast use $login -method post \
          [::tfast::middleware::rate_limit limit [lindex $rate 0] per [lindex $rate 1] name trails_login]
      }
      ::tfast::tfast get $login {req { ::trails::auth::login_page $req }}
      ::tfast::tfast post $login {req { ::trails::auth::login_action $req }}
      lappend routes [dict create methods {get post} path $login action login controller {} roles {}]
    }
    set logout [cfg logout /logout]
    if {$logout ne ""} {
      ::tfast::tfast post $logout {req { ::trails::auth::logout_action $req }}
      lappend routes [dict create methods post path $logout action logout controller {} roles {}]
    }
    lappend routes {*}[::trails::auth::account::configure]
    return $routes
  }

  # ---- login and logout

  # A path of this site to go after the login, else the home
  # (only printable ASCII: a tab or a backslash after the first / would
  # make browsers go to another site)
  proc next_path {value} {
    if {[regexp {^/(?![/\\])[\x21-\x7e]*$} $value]} {
      return $value
    }
    cfg home /
  }

  proc input {req} {
    if {[string match *json* [string tolower [dict get $req ctype]]]} {
      if {[catch {::tfast::req json $req} d] || [llength $d] % 2} {
        return {}
      }
      return $d
    }
    ::tfast::req form $req
  }

  proc login_page {req {status 200} {error ""} {username ""} {otp 0}} {
    set ctx [dict create \
               next [next_path [::tfast::req query $req next [::tfast::req form $req next ""]]] \
               error $error username $username otp $otp action [cfg login /login] \
               csrf_token [::trails::csrf::token $req] csrf_field [::trails::csrf::field $req] \
               t [::trails::i18n::tree] locale [::trails::i18n::current]]
    set file [::trails::views::find [cfg login_view login.html]]
    if {$file ne ""} {
      return [::tfast::render -status $status -html [::trails::views::render_file $file $ctx]]
    }
    ::tfast::render -status $status -html [default_login_page $ctx]
  }

  proc default_login_page {ctx} {
    dict with ctx {}
    ::trails::html::document -title [::trails::i18n::t auth.title] -body-attrs {-style "font-family:sans-serif;max-width:22rem;margin:4rem auto"} {
      ::trails::html::form -method post -action $action {
        ::trails::html::h1 - [::trails::i18n::t auth.title]
        if {$error ne ""} {
          ::trails::html::p -role alert -style color:#b00 - $error
        }
        ::trails::html::input -type hidden -name next -value $next
        if {$csrf_token ne ""} {
          ::trails::html::input -type hidden -name _csrf -value $csrf_token
        }
        ::trails::html::p {
          ::trails::html::label {
            ::trails::html::t [::trails::i18n::t auth.username]
            ::trails::html::br
            ::trails::html::input -name username -value $username -required 1 -autofocus 1 -autocomplete username
          }
        }
        ::trails::html::p {
          ::trails::html::label {
            ::trails::html::t [::trails::i18n::t auth.password]
            ::trails::html::br
            ::trails::html::input -type password -name password -required 1 -autocomplete current-password
          }
        }
        if {$otp} {
          ::trails::html::p {
            ::trails::html::label {
              ::trails::html::t [::trails::i18n::t auth.otp]
              ::trails::html::br
              ::trails::html::input -name otp -inputmode numeric -autocomplete one-time-code -pattern {[0-9]{6}}
            }
          }
        }
        ::trails::html::button - [::trails::i18n::t auth.submit]
      }
    }
  }

  proc login_action {req} {
    set in [input $req]
    set username [string trim [dict getdef $in username ""]]
    set password [dict getdef $in password ""]
    set otp [dict getdef $in otp ""]
    set json [expr {![wants_html $req]}]

    lassign [login_user $username $password $otp] status user
    if {$status ne "ok"} {
      set msgs [dict merge [dict create invalid [::trails::i18n::t auth.invalid] inactive [::trails::i18n::t auth.inactive] \
                              otp [::trails::i18n::t auth.code] locked [::trails::i18n::t auth.locked] \
                              unconfirmed [::trails::i18n::t auth.unconfirmed]] [cfg messages {}]]
      set msg [dict get $msgs $user]
      if {$json} {
        return [::tfast::render -status 401 -json [::sjson::encode dict [dict create error $msg otp [expr {$user eq "otp"}]] -tpl {error str otp bool} -indent false]]
      }
      return [login_page $req 401 $msg $username [expr {$user eq "otp"}]]
    }
    try {
      set token [token $user]
      set name [$user prop username]
      set roles [roles_of $user]
    } finally {
      $user destroy
    }
    if {$json} {
      set resp [::tfast::render -json [::sjson::encode dict \
        [dict create token $token user $name roles $roles] -tpl {token str user str roles {list str}} -indent false]]
    } else {
      set resp [::tfast::redirect [next_path [dict getdef $in next ""]] 303]
    }
    # a new id for the session of the server (session fixation)
    if {[::trails::session::active?]} { ::trails::session::regenerate }
    session_cookie $resp $token
  }

  proc session_cookie {resp token} {
    variable cookie
    set opts [list -maxage [cfg max_age 86400] -httponly 1 -samesite Lax -path /]
    if {[string is true -strict [cfg secure_cookie false]]} {
      lappend opts -secure 1
    }
    ::tfast::resp cookie $resp $cookie $token {*}$opts
  }

  # The response with the session of the user (after a sign up, for
  # example): the cookie, as a login does
  proc start_session {resp user} {
    # a new id for the session of the server: the one before the login is
    # no good anymore (session fixation)
    if {[::trails::session::active?]} { ::trails::session::regenerate }
    session_cookie $resp [token $user]
  }

  # The response without the session
  proc end_session {resp} {
    variable cookie
    if {[::trails::session::active?]} { ::trails::session::destroy }
    ::tfast::resp cookie $resp $cookie "" -maxage 0 -path /
  }

  # A new user, saved: returns the entity (destroy it). values: other
  # fields of the model. Errors: TRAILS AUTH EXISTS, TRAILS AUTH PASSWORD
  proc create_user {username password {roles {}} {values {}}} {
    set username [string trim $username]
    if {$username eq ""} {
      return -code error -errorcode {TRAILS AUTH USERNAME} "username is required"
    }
    if {[string length $password] < [cfg min_password 8]} {
      return -code error -errorcode {TRAILS AUTH PASSWORD} "the password must have [cfg min_password 8] characters or more"
    }
    if {[set u [find_user $username]] ne ""} {
      $u destroy
      return -code error -errorcode {TRAILS AUTH EXISTS} "user $username exists"
    }
    set m [model]
    set values [dict merge $values [dict create username $username \
      password [::trails::auth::password::hash $password] roles [join [parse_roles $roles] ,]]]
    if {[has_field active] && ![dict exists $values active]} { dict set values active 1 }
    set u [$m new {*}$values]
    try {
      $u save
    } on error {err opts} {
      $u destroy
      return -options $opts $err
    }
    return $u
  }

  # Change the password (ends the other sessions)
  proc set_password {user password} {
    if {[string length $password] < [cfg min_password 8]} {
      return -code error -errorcode {TRAILS AUTH PASSWORD} "the password must have [cfg min_password 8] characters or more"
    }
    $user prop password [::trails::auth::password::hash $password]
    $user save
  }

  # With the field session_version, the logout ends the session on the
  # server too (every session of the user): a copied token stops working
  proc logout_action {req} {
    if {[has_field session_version]} {
      set user [current_user $req]
      if {$user ne ""} {
        try {
          revoke_sessions $user
        } finally {
          $user destroy
        }
      }
    }
    if {[wants_html $req]} {
      set resp [::tfast::redirect [cfg after_logout [cfg login /login]] 303]
    } else {
      set resp [::tfast::render -status 204]
    }
    end_session $resp
  }

  # ---- users from the command line: ./app.tcl user ...

  proc cli {args} {
    set cmd [lindex $args 0]
    set name [lindex $args 1]
    set opts [lrange $args 2 end]
    set m [model]
    if {$cmd ni {list} && $name eq ""} {
      return -code error "usage: user <add|passwd|roles|enable|disable|totp|delete> NAME ?options? | user list"
    }
    switch -- $cmd {
      list {
        foreach u [$m find_all -orderby username] {
          set flags {}
          if {![active? $u]} { lappend flags disabled }
          if {[has_field totp_secret] && [$u prop totp_secret] ne ""} { lappend flags totp }
          puts [format "%-20s %-20s %s" [$u prop username] [join [roles_of $u] ,] [join $flags ,]]
          $u destroy
        }
      }
      add {
        set roles [dict getdef $opts -roles ""]
        set pw [dict getdef $opts -password ""]
        if {$pw eq ""} { set pw [ask_password] }
        [create_user $name $pw $roles] destroy
        puts "::> user $name created"
      }
      default {
        set u [find_user $name]
        if {$u eq ""} {
          return -code error "user $name not found"
        }
        try {
          switch -- $cmd {
            passwd {
              set pw [dict getdef $opts -password ""]
              if {$pw eq ""} { set pw [ask_password] }
              set_password $u $pw
              puts "::> password of $name changed"
            }
            roles {
              $u prop roles [join [parse_roles [lindex $opts 0]] ,]
              $u save
              puts "::> roles of $name: [$u prop roles]"
            }
            enable - disable {
              $u prop active [expr {$cmd eq "enable"}]
              $u save
              puts "::> $name ${cmd}d"
            }
            totp {
              if {"-off" in $opts} {
                $u prop totp_secret ""
                $u save
                puts "::> authenticator of $name removed"
              } else {
                set secret [::trails::auth::totp::secret]
                $u prop totp_secret $secret
                $u save
                puts "::> secret: $secret"
                puts "::> uri (QR code): [::trails::auth::totp::uri $secret $name [cfg issuer trails]]"
              }
            }
            delete {
              $u delete
              puts "::> user $name deleted"
            }
            default {
              return -code error "unknown command $cmd"
            }
          }
        } finally {
          $u destroy
        }
      }
    }
  }

  proc ask_password {} {
    catch {exec stty -echo <@stdin}
    try {
      puts -nonewline "password: "; flush stdout
      gets stdin pw
      puts ""
      puts -nonewline "again: "; flush stdout
      gets stdin again
      puts ""
    } finally {
      catch {exec stty echo <@stdin}
    }
    if {$pw ne $again} {
      return -code error "the passwords differ"
    }
    if {[string length $pw] < 8} {
      return -code error "the password must have 8 characters or more"
    }
    return $pw
  }
}
