namespace import ::trails::controllers::Controller
namespace eval ::controllers {
  # every action needs admin, but public (none) and me (any user)
  oo::class create SecureController {
    Controller {
      roles {* admin public {} me *}
    }
    method panel {req} { my render -text "panel of [req get $req user]" }
    method public {req} { my render -text public }
    method me {req} { my render -text [req get $req user] }
  }
  oo::class create StaffController {
    Controller {
      roles admin,staff
    }
    method index {req} { my render -text staff }
  }
}
