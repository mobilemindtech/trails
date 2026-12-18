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
      switch -glob -- $text {
        join:* { my join_room $sock [string range $text 5 end] }
        part:* { my leave_room $sock [string range $text 5 end] }
        all:* { set ::chat_sent [my broadcast [string range $text 4 end] text $sock] }
        room:* {
          lassign [split [string range $text 5 end] =] room msg
          set ::chat_sent [my broadcast_room $room $msg]
        }
      }
    }
    method on_close {sock} { lappend ::chat_events [list close $sock [llength [my sockets]]] }
    method who {req} { my render -text [llength [my sockets]] }
    method rooms_of {req} { my render -text [list [my rooms] [my rooms [req query $req sock]] [my room_sockets lobby]] }
  }
}
