package require TclOO

namespace eval ::mailers {

  # [::trails::di::get __NAME__Mailer] welcome ana@example.com
  # ::trails::mail::later __NAME__Mailer welcome ana@example.com   ;# by a job
  oo::class create __NAME__Mailer {
    ::trails::mail::Mailer {
      from "App <app@example.com>"
    }

    # templates: app/views/mailers/__VAR__Mailer/welcome.html and .txt
    method welcome {email} {
      my mail -to $email -subject "Welcome" -view welcome -model [dict create email $email]
    }
  }
}
