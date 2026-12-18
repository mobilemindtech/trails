package require TclOO
package require logger
package require mime
package require smtp

# E-mail.
#
# mail:
#   transport: smtp          # smtp, log, file, test or none. Default: log in
#                            # dev, test in test, smtp in prod
#   from: "Shop <shop@example.com>"
#   dir: ./data/mails        # transport file: one .eml per message
#   smtp:
#     host: smtp.example.com
#     port: 587
#     user: ${SMTP_USER}
#     password: ${SMTP_PASSWORD}
#     tls: starttls          # starttls (default when there is a user) or none
#
# ::trails::mail::send -to ana@x.com -subject Hi -text "..." ?-html "..."?
#
# Mailers: classes with templates in app/views/mailers/<mailer>/:
#
#   namespace eval ::mailers {
#     oo::class create OrderMailer {
#       ::trails::mail::Mailer { from "Shop <shop@example.com>" }
#       method confirmation {order_id} {
#         my mail -to $email -subject "Order $order_id" -view confirmation -model {...}
#       }
#     }
#   }
#   [::trails::di::get OrderMailer] confirmation 42      ;# now
#   ::trails::mail::later OrderMailer confirmation 42    ;# by a job
namespace eval ::trails::mail {

  namespace import ::trails::configs::config

  variable log [logger::init ::trails::mail]
  variable deliveries {}
  variable Configs {}

  namespace export send later Mailer AppMailer deliveries

  proc transport {} {
    set t [config getdef mail transport ""]
    if {$t ne ""} { return $t }
    switch -- [config getenv] {
      test { return test }
      prod { return smtp }
      default { return log }
    }
  }

  # The messages of the transport test, a list of dicts
  proc deliveries {} {
    variable deliveries
    return $deliveries
  }

  proc clear {} {
    variable deliveries {}
  }

  # Send a message. Options: -to -cc -bcc (lists of addresses), -from,
  # -reply-to, -subject, -text, -html, -headers {name value ...},
  # -attachments {{filename content-type bytes} ...}. Returns the message,
  # a dict with the options without the dash
  proc send {args} {
    set m [dict create to {} cc {} bcc {} from [config getdef mail from ""] reply-to "" \
             subject "" text "" html "" headers {} attachments {}]
    foreach {k v} $args {
      set k [string trimleft $k -]
      if {![dict exists $m $k]} {
        return -code error -errorcode {TRAILS MAIL} "unknown option -$k"
      }
      dict set m $k $v
    }
    if {![llength [concat [dict get $m to] [dict get $m cc] [dict get $m bcc]]]} {
      return -code error -errorcode {TRAILS MAIL} "a message needs -to, -cc or -bcc"
    }
    if {[dict get $m from] eq ""} {
      return -code error -errorcode {TRAILS MAIL} "a message needs -from (or mail.from)"
    }
    foreach k {to cc bcc} {
      if {![string is list [dict get $m $k]]} {
        return -code error -errorcode {TRAILS MAIL} "invalid -$k: a list of addresses"
      }
    }
    foreach a [concat [dict get $m to] [dict get $m cc] [dict get $m bcc] [list [dict get $m from]]] {
      if {[addr_spec $a] eq ""} {
        return -code error -errorcode {TRAILS MAIL} "invalid address: $a"
      }
    }
    if {[dict get $m reply-to] ne "" && [addr_spec [dict get $m reply-to]] eq ""} {
      return -code error -errorcode {TRAILS MAIL} "invalid -reply-to"
    }
    if {[regexp {[\r\n]} [dict get $m subject]]} {
      return -code error -errorcode {TRAILS MAIL} "invalid subject"
    }
    if {![string is list [dict get $m headers]] || [llength [dict get $m headers]] % 2} {
      return -code error -errorcode {TRAILS MAIL} "invalid -headers: names and values"
    }
    foreach {k v} [dict get $m headers] {
      if {![regexp {^[A-Za-z0-9-]+$} $k] || [regexp {[\r\n]} $v]} {
        return -code error -errorcode {TRAILS MAIL} "invalid header $k"
      }
    }
    set t [clock microseconds]
    set info [dict create to [dict get $m to] subject [dict get $m subject]]
    if {[catch {deliver $m} err opts]} {
      ::trails::events::emit mail.failed [dict merge $info [dict create ms [expr {([clock microseconds] - $t) / 1000.0}] error $err]]
      return -options $opts $err
    }
    ::trails::events::emit mail.sent [dict merge $info [dict create ms [expr {([clock microseconds] - $t) / 1000.0}]]]
    return $m
  }

  proc deliver {m} {
    variable log
    variable deliveries
    switch -- [transport] {
      test {
        lappend deliveries $m
      }
      none {}
      log {
        ${log}::info "mail to [join [dict get $m to] {, }]: [dict get $m subject]\n[expr {[dict get $m text] ne "" ? [dict get $m text] : [dict get $m html]}]"
      }
      file {
        set dir [config getdef mail dir ./data/mails]
        file mkdir $dir
        set name [format %s-%04d.eml [clock format [clock seconds] -format %Y%m%d-%H%M%S] [expr {int(rand() * 10000)}]]
        set tok [build $m]
        try {
          set fd [open [file join $dir $name] wb]
          puts -nonewline $fd [headers_text $m][mime::buildmessage $tok]
          close $fd
        } finally {
          mime::finalize $tok -subordinates all
        }
        ${log}::info "mail written to [file join $dir $name]"
      }
      smtp {
        smtp_send $m
      }
      default {
        return -code error -errorcode {TRAILS MAIL} "unknown mail transport [transport]"
      }
    }
  }

  # The MIME tree of a message (finalize it)
  proc build {m} {
    set body {}
    if {[dict get $m text] ne ""} {
      lappend body [mime::initialize -canonical "text/plain; charset=utf-8" \
                      -encoding quoted-printable -string [encoding convertto utf-8 [dict get $m text]]]
    }
    if {[dict get $m html] ne ""} {
      lappend body [mime::initialize -canonical "text/html; charset=utf-8" \
                      -encoding quoted-printable -string [encoding convertto utf-8 [dict get $m html]]]
    }
    if {![llength $body]} {
      lappend body [mime::initialize -canonical "text/plain; charset=utf-8" -string ""]
    }
    if {[llength $body] == 1} {
      set tok [lindex $body 0]
    } else {
      set tok [mime::initialize -canonical multipart/alternative -parts $body]
    }
    set atts [dict get $m attachments]
    if {[llength $atts]} {
      set parts [list $tok]
      foreach a $atts {
        lassign $a name type data
        if {$type eq ""} { set type application/octet-stream }
        set name [string map {\" "" \r "" \n ""} $name]
        lappend parts [mime::initialize -canonical "$type; name=\"$name\"" -encoding base64 \
                         -header [list Content-Disposition "attachment; filename=\"$name\""] -string $data]
      }
      set tok [mime::initialize -canonical multipart/mixed -parts $parts]
    }
    return $tok
  }

  proc encode_header {s} {
    if {[regexp {[^\x20-\x7e]} $s]} {
      return [mime::word_encode utf-8 quoted-printable [encoding convertto utf-8 $s]]
    }
    return $s
  }

  # The address of "a@b.c" or "Name <a@b.c>", or "" when it is not one
  # address: one @, no spaces, commas, semicolons, quotes, braces or
  # line breaks (that would add recipients or headers)
  proc addr_spec {a} {
    if {[regexp {[\r\n]} $a]} { return "" }
    if {[regexp {^([^<>\r\n]*)<([^<>]+)>$} $a -> name spec]} {
      if {[regexp {[,;"{}]} $name]} { return "" }
    } else {
      set spec $a
    }
    if {[regexp {^[^@\s<>,;"{}\[\]\\]+@[^@\s<>,;"{}\[\]\\]+\.[^@\s<>,;"{}\[\]\\]+$} $spec]} {
      return $spec
    }
    return ""
  }

  # Undo the HTML escaping of a template rendered as plain text
  proc unescape {s} {
    string map {&lt; < &gt; > &quot; \" &#39; ' &#8217; \u2019 &amp; &} $s
  }

  # The headers of a message, {name value ...}: the same for smtp and file
  proc headers_of {m} {
    set h [list From [dict get $m from] To [join [dict get $m to] {, }]]
    if {[llength [dict get $m cc]]} { lappend h Cc [join [dict get $m cc] {, }] }
    if {[dict get $m reply-to] ne ""} { lappend h Reply-To [dict get $m reply-to] }
    lappend h Subject [encode_header [dict get $m subject]] \
      Date [clock format [clock seconds] -format {%a, %d %b %Y %H:%M:%S %z}]
    lappend h {*}[dict get $m headers]
    return $h
  }

  # The headers of a message (for the transport file)
  proc headers_text {m} {
    set out ""
    foreach {k v} [headers_of $m] { append out "$k: $v\r\n" }
    return $out
  }

  proc smtp_send {m} {
    set cfg [config getdef mail smtp {}]
    set host [dict getdef $cfg host localhost]
    set port [dict getdef $cfg port 25]
    set user [dict getdef $cfg user ""]
    set tls [dict getdef $cfg tls [expr {$user ne "" ? "starttls" : "none"}]]
    set rcpts [lmap a [concat [dict get $m to] [dict get $m cc] [dict get $m bcc]] { addr_spec $a }]
    set opts [list -servers [list $host] -ports [list $port] \
                -recipients [join $rcpts ,] \
                -originator [addr_spec [dict get $m from]]]
    foreach {k v} [headers_of $m] {
      lappend opts -header [list $k $v]
    }
    if {$user ne ""} {
      lappend opts -username $user -password [dict getdef $cfg password ""]
    }
    if {$tls eq "starttls"} {
      package require tls
      lappend opts -usetls 1 -tlspolicy ::trails::mail::tls_policy
    } else {
      lappend opts -usetls 0
    }
    set tok [build $m]
    try {
      set result [smtp::sendmessage $tok {*}$opts]
    } finally {
      mime::finalize $tok -subordinates all
    }
    if {[llength $result]} {
      return -code error -errorcode {TRAILS MAIL SMTP} "smtp: $result"
    }
  }

  # STARTTLS refused: do not send in clear text
  proc tls_policy {code diagnostic} {
    return secure
  }

  # ---- mailers

  proc Mailer {{cfg {}}} {
    variable Configs
    set cls [uplevel 1 self]
    ::trails::di::declare_kind $cls ::trails::mail::AppMailer
    dict set Configs $cls $cfg
  }

  proc config_of {cls} {
    variable Configs
    ::trails::di::merged_config $Configs $cls
  }

  # Send by a job: the arguments must be values (ids), not objects. The
  # mail is written in the locale of now (of the request)
  proc later {mailer method args} {
    ::trails::jobs::enqueue ::trails::mail::DeliveryJob @locale:[::trails::i18n::current] $mailer $method {*}$args
  }

  catch {
    oo::class create AppMailer {}
  }

  oo::define AppMailer {

    # Send a message: the options of send, and -view NAME -model DICT, the
    # templates NAME.html and NAME.txt of app/views/mailers/<mailer>/
    method mail {args} {
      set cfg [::trails::mail::config_of [info object class [self]]]
      set view ""
      set model {}
      set opts {}
      foreach {k v} $args {
        switch -- $k {
          -view { set view $v }
          -model { set model $v }
          default { lappend opts $k $v }
        }
      }
      if {![dict exists $opts -from] && [dict exists $cfg from]} {
        dict set opts -from [dict get $cfg from]
      }
      if {$view ne ""} {
        # the messages of the locale, as in the pages
        set model [dict merge [dict create t [::trails::i18n::tree] locale [::trails::i18n::current]] $model]
        set folder mailers/[my folder]
        set html [::trails::views::find /$folder/$view.html]
        set text [::trails::views::find /$folder/$view.txt]
        if {$html eq "" && $text eq ""} {
          return -code error -errorcode {TRAILS MAIL} "no template $view.html or $view.txt in views/$folder"
        }
        if {$html ne "" && ![dict exists $opts -html]} {
          dict set opts -html [::trails::views::render_file $html $model]
        }
        if {$text ne "" && ![dict exists $opts -text]} {
          # the templates escape for HTML: plain text wants the characters
          dict set opts -text [::trails::mail::unescape [::trails::views::render_file $text $model]]
        }
      }
      ::trails::mail::send {*}$opts
    }

    # The folder of the templates: OrderMailer -> orderMailer
    method folder {} {
      set n [namespace tail [info object class [self]]]
      return [string tolower [string index $n 0]][string range $n 1 end]
    }
  }
}

# The job of ::trails::mail::later
namespace eval ::trails::mail {
  oo::class create DeliveryJob {
    ::trails::jobs::Job { queue mail retries 5 }
    method perform {mailer method args} {
      set locale [::trails::i18n::current]
      # the locale of later (jobs of before it have none)
      if {[regexp {^@locale:(.*)$} $mailer -> locale]} {
        set args [lassign [list $method {*}$args] mailer method]
      }
      ::trails::i18n::with $locale {
        [::trails::di::get $mailer] $method {*}$args
      }
    }
  }
}
