namespace eval ::jobs {
  oo::class create Tally {
    ::trails::jobs::Job { retries 2 inject {NoteService} }
    method perform {n} {
      if {$n eq "boom"} { error "tally failed" }
      lappend ::tally $n [expr {$noteService ne ""}]
    }
  }
  oo::class create Tick {
    ::trails::jobs::Job { every 60 }
    method perform {} { incr ::ticks }
  }
}
