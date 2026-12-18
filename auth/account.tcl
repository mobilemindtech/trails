# The account flows of auth: a new password by e-mail, the confirmation of
# the e-mail of a new account, and the lockout after wrong passwords.
#
# auth:
#   base_url: https://shop.example.com   # of the links of the mails: required
#                                        # in production (never the Host of a
#                                        # request, which anyone can forge)
#   password_reset: /password            # GET|POST /password/forgot and
#                                        # /password/reset ("" : off)
#   reset_ttl: 3600                      # seconds a link of new password lasts
#   password_forgot_view: password_forgot.html   # templates of the pages (else
#   password_reset_view: password_reset.html     # default ones): ctx message,
#                                                # error, token, action, csrf_field
#   confirm_email: false                 # true: no login before the e-mail is
#                                        # confirmed (field confirmed_at)
#   confirm_path: /confirm               # the link of the mail of confirmation
#   confirm_ttl: 172800
#   lockout: {attempts: 5, minutes: 15}  # wrong passwords on a username (in
#                                        # the cache) before it is locked
#   mail_command: ""                     # a command of the application that
#                                        # sends the mails: CMD kind user url
#
# The mails go to the field email of the model when it has one, else to the
# username. A link of new password works once: the new password changes
# what it is signed with. After a sign up, the application calls
#   ::trails::auth::account::send_confirmation $user
namespace eval ::trails::auth::account {

  namespace import ::trails::configs::config

  variable log [logger::init ::trails::auth::account]

  proc cfg {key default} {
    config getdef auth $key $default
  }

  # ---- tokens: PURPOSE.ID.EXPIRES.SIGNATURE, signed with the secret and
  # the state of the user (a new password or a confirmation ends them)

  proc State {purpose user} {
    set s [::trails::auth::State $user]
    if {$purpose eq "confirm" && [::trails::auth::has_field confirmed_at]} {
      append s | [$user prop confirmed_at]
    }
    return $s
  }

  proc Sign {purpose id expires state} {
    ::trails::auth::crypto::b64url [::trails::auth::crypto::hmac sha256 [::trails::auth::secret] \
      "account|$purpose|$id|$expires|$state"]
  }

  proc token {purpose user {ttl ""}} {
    if {$ttl eq ""} {
      set ttl [cfg [expr {$purpose eq "reset" ? "reset_ttl" : "confirm_ttl"}] \
                 [expr {$purpose eq "reset" ? 3600 : 172800}]]
    }
    set id [$user prop [::trails::domain::key [::trails::auth::model]]]
    set expires [expr {[clock seconds] + $ttl}]
    return "$purpose.$id.$expires.[Sign $purpose $id $expires [State $purpose $user]]"
  }

  # The user of a token for the purpose, or "" (destroy it)
  proc user_of {purpose token} {
    lassign [split $token .] p id expires sig
    if {$p ne $purpose || ![string is integer -strict $id] || ![string is integer -strict $expires]
        || $sig eq "" || $expires < [clock seconds]} {
      return ""
    }
    set user [::trails::auth::get_user $id]
    if {$user eq ""} { return "" }
    if {![::trails::auth::crypto::equal [Sign $purpose $id $expires [State $purpose $user]] $sig]
        || ![::trails::auth::active? $user]} {
      $user destroy
      return ""
    }
    return $user
  }

  # ---- lockout

  proc Lockout {} {
    set l [cfg lockout {}]
    set attempts [dict getdef $l attempts 5]
    set minutes [dict getdef $l minutes 15]
    if {![string is integer -strict $attempts] || $attempts < 1} { return {} }
    list $attempts [expr {max(1, int($minutes * 60))}]
  }

  proc LockKey {username} {
    return auth:fail:[::trails::auth::crypto::b64url [::trails::auth::crypto::hmac sha256 lock [string tolower [string trim $username]]]]
  }

  # Whether the username is locked (too many wrong passwords)
  proc locked? {username} {
    lassign [Lockout] attempts
    if {$attempts eq ""} { return 0 }
    set n [::trails::cache::get [LockKey $username] 0]
    expr {[string is integer -strict $n] && $n >= $attempts}
  }

  proc failed {username} {
    lassign [Lockout] attempts seconds
    if {$attempts eq ""} return
    set n [::trails::cache::incr [LockKey $username] 1 $seconds]
    if {$n == $attempts} {
      variable log
      ${log}::warn "login locked for [expr {$seconds / 60}] minutes after $n wrong passwords"
    }
  }

  proc succeeded {username} {
    if {[llength [Lockout]]} { ::trails::cache::delete [LockKey $username] }
  }

  # ---- confirmation

  proc confirm_required? {} {
    expr {[string is true -strict [cfg confirm_email false]] && [::trails::auth::has_field confirmed_at]}
  }

  proc confirmed? {user} {
    if {![confirm_required?]} { return 1 }
    expr {[$user prop confirmed_at] ne ""}
  }

  # Sends the mail with the link of confirmation
  proc send_confirmation {user} {
    if {![::trails::auth::has_field confirmed_at]} {
      return -code error -errorcode {TRAILS AUTH} "confirmation needs the field confirmed_at in [::trails::auth::model]"
    }
    Mail confirm $user [Url [cfg confirm_path /confirm]?token=[token confirm $user]]
  }

  proc confirm_action {req} {
    set user [user_of confirm [::tfast::req query $req token ""]]
    if {$user eq ""} {
      return [Page 400 [T auth.confirm.title] [T auth.confirm.invalid]]
    }
    try {
      $user prop confirmed_at [clock seconds]
      $user save
    } finally {
      $user destroy
    }
    Notice [T auth.confirm.done]
    ::tfast::redirect [cfg login /login] 303
  }

  # ---- new password

  proc forgot_page {req {status 200} {message ""}} {
    View password_forgot_view password_forgot.html $req $status [dict create message $message \
      action [cfg password_reset /password]/forgot] {
      ::trails::html::h1 - [T auth.forgot.title]
      if {$message ne ""} {
        ::trails::html::p -role status - $message
      } else {
        ::trails::html::p - [T auth.forgot.intro]
        ::trails::html::p {
          ::trails::html::label {
            ::trails::html::t [T auth.username]
            ::trails::html::br
            ::trails::html::input -name username -required 1 -autofocus 1 -autocomplete username
          }
        }
        ::trails::html::button - [T auth.forgot.submit]
      }
    }
  }

  # The same answer whether the user exists or not
  proc forgot_action {req} {
    set username [string trim [dict getdef [::trails::auth::input $req] username ""]]
    if {$username ne ""} {
      set user [::trails::auth::find_user $username]
      if {$user ne ""} {
        try {
          if {[::trails::auth::active? $user]} {
            Mail reset $user [Url [cfg password_reset /password]/reset?token=[token reset $user]]
          }
        } on error {err opts} {
          variable log
          ${log}::error "mail of new password: [dict get $opts -errorinfo]"
        } finally {
          $user destroy
        }
      }
    }
    forgot_page $req 200 [T auth.forgot.sent]
  }

  proc reset_page {req {status 200} {error ""}} {
    set token [::tfast::req query $req token [dict getdef [::trails::auth::input $req] token ""]]
    set user [user_of reset $token]
    if {$user eq ""} {
      return [Page 400 [T auth.reset.title] [T auth.reset.invalid]]
    }
    $user destroy
    View password_reset_view password_reset.html $req $status [dict create token $token error $error \
      action [cfg password_reset /password]/reset] {
      ::trails::html::h1 - [T auth.reset.title]
      if {$error ne ""} {
        ::trails::html::p -role alert -style color:#b00 - $error
      }
      ::trails::html::input -type hidden -name token -value $token
      foreach f {password password2} {
        ::trails::html::p {
          ::trails::html::label {
            ::trails::html::t [T auth.reset.$f]
            ::trails::html::br
            ::trails::html::input -type password -name $f -required 1 -autocomplete new-password
          }
        }
      }
      ::trails::html::button - [T auth.reset.submit]
    }
  }

  proc reset_action {req} {
    set in [::trails::auth::input $req]
    set user [user_of reset [dict getdef $in token ""]]
    if {$user eq ""} {
      return [Page 400 [T auth.reset.title] [T auth.reset.invalid]]
    }
    try {
      set password [dict getdef $in password ""]
      if {$password ne [dict getdef $in password2 ""]} {
        return [reset_page $req 422 [T auth.reset.mismatch]]
      }
      if {[catch {::trails::auth::set_password $user $password} err]} {
        return [reset_page $req 422 [T auth.reset.short min [::trails::auth::cfg min_password 8]]]
      }
      # the link of the mail shows the user owns the address
      if {[::trails::auth::has_field confirmed_at] && [$user prop confirmed_at] eq ""} {
        $user prop confirmed_at [clock seconds]
        $user save
      }
      succeeded [$user prop username]
    } finally {
      $user destroy
    }
    Notice [T auth.reset.done]
    ::tfast::redirect [cfg login /login] 303
  }

  # ---- helpers

  proc T {key args} { ::trails::i18n::t $key {*}$args }

  proc Notice {text} {
    if {[::trails::session::active?]} { ::trails::session::flash notice $text }
  }

  # The absolute URL of a path, from auth.base_url
  proc Url {path} {
    set base [string trimright [cfg base_url ""] /]
    if {$base eq ""} {
      if {[config is_prod]} {
        return -code error -errorcode {TRAILS AUTH} "auth.base_url is required for the links of the mails"
      }
      set base http://localhost:[config getdef web port 3000]
    }
    return $base$path
  }

  proc Address {user} {
    if {[::trails::auth::has_field email] && [$user prop email] ne ""} {
      return [$user prop email]
    }
    $user prop username
  }

  # kind: reset or confirm
  proc Mail {kind user url} {
    set cmd [cfg mail_command ""]
    if {$cmd ne ""} {
      return [{*}$cmd $kind $user $url]
    }
    ::trails::mail::send -to [Address $user] -subject [T auth.$kind.subject] \
      -text [T auth.$kind.body url $url]
  }

  # A page: the template of the application (option, file) or a default
  # one made by the script (with the variables of ctx)
  proc View {option file req status ctx script} {
    dict set ctx csrf_token [::trails::csrf::token $req]
    dict set ctx csrf_field [::trails::csrf::field $req]
    dict set ctx t [::trails::i18n::tree]
    dict set ctx locale [::trails::i18n::current]
    set found [::trails::views::find [cfg $option $file]]
    if {$found ne ""} {
      return [::tfast::render -status $status -html [::trails::views::render_file $found $ctx]]
    }
    dict with ctx {}
    ::tfast::render -status $status -html [::trails::html::document -title [T auth.title] \
      -body-attrs {-style "font-family:sans-serif;max-width:22rem;margin:4rem auto"} {
        ::trails::html::form -method post -action $action {
          if {$csrf_token ne ""} {
            ::trails::html::input -type hidden -name _csrf -value $csrf_token
          }
          eval $script
        }
      }]
  }

  proc Page {status title text} {
    ::tfast::render -status $status -html [::trails::html::document -title $title \
      -body-attrs {-style "font-family:sans-serif;max-width:22rem;margin:4rem auto"} {
        ::trails::html::h1 - $title
        ::trails::html::p - $text
      }]
  }

  # The routes (from ::trails::auth::configure)
  proc configure {} {
    set routes {}
    set base [cfg password_reset /password]
    if {$base ne ""} {
      set rate [cfg login_rate {10 60}]
      if {[llength $rate] == 2} {
        ::tfast::tfast use $base/forgot -method post \
          [::tfast::middleware::rate_limit limit [lindex $rate 0] per [lindex $rate 1] name trails_forgot]
      }
      ::tfast::tfast get $base/forgot {req { ::trails::auth::account::forgot_page $req }}
      ::tfast::tfast post $base/forgot {req { ::trails::auth::account::forgot_action $req }}
      ::tfast::tfast get $base/reset {req { ::trails::auth::account::reset_page $req }}
      ::tfast::tfast post $base/reset {req { ::trails::auth::account::reset_action $req }}
      lappend routes [dict create methods {get post} path $base/forgot action forgot controller {} roles {}] \
                     [dict create methods {get post} path $base/reset action reset controller {} roles {}]
    }
    if {[::trails::auth::has_field confirmed_at] && [set c [cfg confirm_path /confirm]] ne ""} {
      ::tfast::tfast get $c {req { ::trails::auth::account::confirm_action $req }}
      lappend routes [dict create methods get path $c action confirm controller {} roles {}]
    }
    return $routes
  }
}
