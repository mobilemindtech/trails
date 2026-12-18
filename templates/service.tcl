package require TclOO

namespace import ::trails::services::Service

namespace eval ::services {

  oo::class create __NAME__Service {
    Service {
      domain ::domain::__NAME__
    }

    # Check an entity before it is saved
    # method validate {entity} {
    #   if {[$entity prop name] eq ""} {
    #     ::trails::services::invalid {name {name is required}}
    #   }
    # }
  }

  namespace export __NAME__Service
}
