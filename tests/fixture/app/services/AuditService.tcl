namespace eval ::services {
  # DI: a service with a service, and a cycle (AuditService <-> NoteService is
  # not needed: AuditService -> NoteService -> AuditService via inject)
  oo::class create AuditService {
    ::trails::services::Service { inject {NoteService} }
    method notes {} { return $noteService }
  }
}
