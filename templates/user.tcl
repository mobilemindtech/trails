package require TclOO

namespace import ::trails::domain::ActiveRecord

namespace eval ::domain {

  # The users of auth: ./app.tcl user add NAME -roles admin
  oo::class create User {
    ActiveRecord {
      table_name app_user
      fields {
        id          {{id_ int key}          {json id int}}
        username    {{username_ string}     {json username str}}
        password    {{password_ string}}
        roles       {{roles_ string}        {json roles str}}
        active      {{active_ bool}         {json active bool}}
        totp_secret {{totp_secret_ string}}
      }
    }
  }

  namespace export User
}
