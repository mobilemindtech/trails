namespace eval ::services {
  oo::class create HelloService {
    ::trails::services::Service {}
    method who {} { return plugin }
  }
}
