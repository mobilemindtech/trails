# Websockets

A controller with `websocket true` accepts websocket connections on its path.

```tcl
namespace eval ::controllers {
  oo::class create ChatController {
    Controller {
      websocket true            ;# GET /chat does the upgrade
      roles {websocket *}       ;# only logged-in users open the connection
    }

    method on_open {sock info} {
      my broadcast "[my socket_user $sock] joined" text $sock
    }
    method on_message {sock text} {
      my broadcast "[my socket_user $sock]: $text"
    }
    method on_binary {sock bytes} {}
    method on_close {sock} {}

    # a regular action still works: GET /chat/online
    method online {req} {
      my json [dict create n [llength [my sockets]]] {n int}
    }
  }
}
```

```js
const ws = new WebSocket(`ws://${location.host}/chat`)
ws.onmessage = (e) => console.log(e.data)
ws.send('hello')
```

## Events

| Method | |
|---|---|
| `on_open {sock info}` | `info`: `path`, `params`, `query`, `headers`, `remote` and `ctx` (with `user` and `roles`, when there is auth) |
| `on_message {sock text}` | a whole text message |
| `on_binary {sock bytes}` | a binary message |
| `on_close {sock}` | |

The roles of the upgrade are those of the `websocket` action in the `roles`
option. Before the upgrade, the global middlewares and the controller's
`enter` filters also run (from a base that requires the second factor, for
example).

## Sending

| Method | |
|---|---|
| `my send sock data ?text\|binary?` | to one client; 0 if it has already closed |
| `my broadcast data ?type? ?except?` | to all clients of the controller, in every worker; returns how many of this worker got it |
| `my join_room sock room`, `my leave_room sock room` | a client in a room (a chat room, the page of an order); a client that closes leaves its rooms |
| `my broadcast_room room data ?type? ?except?` | to the clients in the room, in every worker |
| `my rooms ?sock?`, `my room_sockets room` | the rooms (of a client), the clients of a room, in this worker |
| `my sockets` | the open clients |
| `my socket_info sock ?key?` | the `info` of the opening |
| `my socket_user sock` | the user (with auth), or `""` |
| `my close_socket sock ?code? ?reason?` | closes |

## Several workers and processes

Each worker (a thread) has its own clients: `sockets`, `rooms` and
`socket_info` see those of the worker. `broadcast` and `broadcast_room` reach
all of them: the message goes to the other workers through the
[pubsub](#pubsub). With several processes (several machines behind a load
balancer), use `pubsub.store: redis` and every process gets it.

```tcl
method on_message {sock text} {
  set d [::sjson::parse $text]
  switch [dict get $d type] {
    join { my join_room $sock room:[dict get $d room] }
    say  { my broadcast_room room:[dict get $d room] $text }
  }
}
```

From outside the controller (a job, a service, another controller):

```tcl
::trails::controllers::ws_broadcast ChatController $json ?-room room:7? ?-type text?
```

## Pubsub

`::trails::pubsub` passes messages among the workers of the process and,
with Redis, among processes. The websockets use it; an application can too
(a cache to make stale in every process, a setting that changed):

```yaml
pubsub:
  store: process         # process (default) or redis
  redis: {host: localhost, port: 6379, password: "", db: 0, prefix: "trails:pubsub:"}
```

```tcl
::trails::pubsub::subscribe settings {apply {{topic message} { ::myapp::reload $message }}}
::trails::pubsub::publish settings {currency BRL}
```

A subscriber runs in the thread (worker) that subscribed, for every message
published after that, the ones of its own worker too. Delivery is
asynchronous and at most once: a process that is not connected to Redis at
that moment does not get the message (Redis does not keep them). With Redis,
one thread of each process listens (`PSUBSCRIBE`) and connects again every
second when the connection fails; `::trails::pubsub::wait_ready` waits for it
(tests, a start that must not lose the first messages).

## Security

Browsers do not apply the same-origin policy to websockets: with a session in
a cookie, use the `origin_check` middleware, which rejects upgrades coming
from other sites.

## Without a controller

A proc also works, in the configuration:

```yaml
web:
  routes:
    - path: /events
      websocket: true
      roles: '*'
      handler: ::events          # proc {event sock data}: open, text, binary, close
```
