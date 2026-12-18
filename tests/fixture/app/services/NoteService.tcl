namespace import ::trails::services::Service
namespace eval ::services {
  oo::class create NoteService {
    Service { inject {AuditService} }
    method audit {} { return $auditService }
    method validate {entity} {
      if {[$entity prop title] eq ""} {
        ::trails::services::invalid {title {title is required}}
      }
    }
  }
}
