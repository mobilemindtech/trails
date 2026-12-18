namespace eval ::jobs {
  oo::class create Tally {
    ::trails::jobs::Job { retries 2 inject {NoteService} }
    method perform {n} {
      if {$n eq "boom"} { error "tally failed" }
      lappend ::tally $n [expr {$noteService ne ""}]
    }
  }
  # a periodic job that fails
  oo::class create Flaky {
    ::trails::jobs::Job { every 120 retries 1 }
    method perform {} { error "flaky" }
  }
  # a subclass keeps the options of its base, and its own
  oo::class create TallyLater {
    superclass Tally
    ::trails::jobs::Job { queue later }
  }
  oo::class create Tick {
    ::trails::jobs::Job { every 60 }
    method perform {} { incr ::ticks }
  }
}
