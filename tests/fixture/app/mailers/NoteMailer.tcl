namespace eval ::mailers {
  oo::class create NoteMailer {
    ::trails::mail::Mailer { from "Notes <notes@example.com>" inject {NoteService} }
    method created {id} {
      set note [$noteService get $id]
      try {
        my mail -to ana@example.com -subject "Nota: [$note prop title]" -view created \
          -model [dict create title [$note prop title]]
      } finally {
        $note destroy
      }
    }
  }
}
