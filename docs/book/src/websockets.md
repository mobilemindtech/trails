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
| `my broadcast data ?type? ?except?` | to all clients of the controller |
| `my sockets` | the open clients |
| `my socket_info sock ?key?` | the `info` of the opening |
| `my socket_user sock` | the user (with auth), or `""` |
| `my close_socket sock ?code? ?reason?` | closes |

## Several workers

Each worker has its own sockets: `broadcast` only reaches the clients of that
worker. To talk to all of them, pass the message through the other workers
(with `tsv`, Tcl's shared thread variables) or through a database, or run with
`workers: 1`.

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
