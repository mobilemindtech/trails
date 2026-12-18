package require TclOO

namespace eval ::jobs {

  # ::trails::jobs::enqueue __NAME__ ?arg ...? ?-in SECONDS?
  oo::class create __NAME__ {
    ::trails::jobs::Job {
      queue default
      retries 3
      # every 3600            ;# runs every hour, by itself
      # inject {SomeService}  ;# variable someService
    }

    method perform {args} {
    }
  }
}
