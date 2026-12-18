namespace import ::trails::controllers::Controller
namespace eval ::controllers {
  oo::class create NoteController {
    Controller {
      scaffold true
      allowed-methods {starred get}
      filters {starred {Tag leave *}}
      inject {AuditService {mail NoteMailer}}
    }
    method wiring {} {
      my json [dict create same [expr {[my service] eq [$auditService notes]}] \
                 cycle [expr {[[my service] audit] eq $auditService}] \
                 mailer [expr {$mail eq [my mailer NoteMailer]}]] {same bool cycle bool mailer bool}
    }
    method starred {req} {
      my render -json-entities [[my service] list {stars >= :n} {n 3}]
    }
    method has_service {req} {
      my render -text [expr {[info exists noteService] && $noteService eq [my service]}]
    }
    method Tag {req resp} {
      resp header $resp X-Tag starred
    }
  }
}
