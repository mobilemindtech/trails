package require TclOO

namespace import ::trails::domain::ActiveRecord

namespace eval ::domain {

  oo::class create __NAME__ {
    ActiveRecord {
      table_name __TABLE__
      fields {
__FIELDS__
      }
    }
  }

  namespace export __NAME__
}
