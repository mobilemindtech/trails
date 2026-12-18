namespace import ::trails::controllers::Controller
namespace eval ::controllers {
  oo::class create ChatController {
    Controller {
      websocket true
      roles {websocket *}
    }
    method on_open {sock info} { lappend ::chat_events [list open $sock [my socket_user $sock]] }
    method on_message {sock text} {
      lappend ::chat_events [list message $sock [my socket_user $sock] $text]
      if {$text eq "fail"} { error "handler error" }
    }
    method on_close {sock} { lappend ::chat_events [list close $sock [llength [my sockets]]] }
    method who {req} { my render -text [llength [my sockets]] }
  }
}
