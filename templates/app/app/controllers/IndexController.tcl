namespace import ::trails::controllers::Controller

namespace eval ::controllers {

  # GET / : app/views/index/index.html
  oo::class create IndexController {
    Controller {}

    method index {req} {
      my render -model [dict create \
        version $::trails::version tcl [info patchlevel] env [::trails::configs::getenv]]
    }
  }
}
