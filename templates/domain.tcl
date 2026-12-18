package require TclOO

namespace import ::trails::domain::ActiveRecord

namespace eval ::domain {

  # validate: the rules of the fields, besides their types: required,
  # {min N}, {max_length N}, email, {format RE}, unique... (see the book)
  oo::class create __NAME__ {
    ActiveRecord {
      table_name __TABLE__
      fields {
__FIELDS__
      }
      validate {
__RULES__
      }
    }
  }

  namespace export __NAME__
}
