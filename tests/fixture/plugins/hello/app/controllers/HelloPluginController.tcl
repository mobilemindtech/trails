namespace eval ::controllers {
  oo::class create HelloPluginController {
    ::trails::controllers::Controller {}
    method hi {req} { my render -model {} }
  }
}
