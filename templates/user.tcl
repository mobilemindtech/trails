package require TclOO

namespace import ::trails::domain::ActiveRecord

namespace eval ::domain {

  # The users of auth: ./app.tcl user add NAME -roles admin
  # totp_step refuses a TOTP code used twice; session_version lets a logout
  # (or ::trails::auth::revoke_sessions) end the sessions on the server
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
        totp_step   {{totp_step_ int}}
        session_version {{session_version_ int}}
      }
    }
  }

  namespace export User
}
