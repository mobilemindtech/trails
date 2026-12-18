::trails::plugins::define hello {
  version 1.0
  description "a plugin of the tests"
  defaults {greeting Hello punct !}
  http {
    ::tfast::tfast get /hello/plugin {req {
      render -text "[::trails::plugins::option hello greeting][::trails::plugins::option hello punct] [[::trails::di::get HelloService] who]"
    }}
    list [dict create methods get path /hello/plugin action hello controller {} roles {}]
  }
  commands {
    hello {args} { return "hello $args from [namespace current]" }
  }
}
