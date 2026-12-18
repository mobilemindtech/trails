# Sessions and flash

A session keeps data of a visitor in the server between requests: a cart,
the steps of a form, a message for the next page. The browser only holds a
random id in a cookie.

```yaml
session:
  store: memory          # memory (default), database, redis, none, or a command
  cookie: trails_sid
  ttl: 604800            # seconds without a request before it ends (7 days)
  max_age: ""            # of the cookie: "" ends it with the browser
  secure_cookie: false   # true behind HTTPS (default: auth.secure_cookie)
  samesite: Lax
  table: trails_session  # store database
  redis: {host: localhost, port: 6379, password: "", db: 0, prefix: "trails:session:"}
```

## Using it

In a controller:

```tcl
method add {req} {
  set items [my session get items {}]
  lappend items [req params $req id]
  my session set items $items
  my redirect /cart 303
}
```

| | |
|---|---|
| `my session get key ?default?` | a value, or the default |
| `my session set key value` | |
| `my session unset key` | |
| `my session exists key` | |
| `my session all` | the dict of the data |
| `my session clear` | no data (the session goes on) |
| `my session destroy` | ends the session: the data, in the store, and the cookie |
| `my session regenerate` | a new id for the same data |
| `my session id` | the id ("" without a session) |

Outside a controller, the same commands are `::trails::session::get`,
`::trails::session::set` and so on, while a request is being answered.
Outside a request (a job, a command) there is no session: `get` gives the
default and `set` is an error.

A session is made only when something is written in it: a visitor who only
reads pages gets no cookie. An empty session is deleted.

## Flash

A flash is a message for the next page, the one after a redirect:

```tcl
method save {req} {
  # ...
  my flash notice "Product saved"
  my redirect /admin/products 303
}
```

Templates get `flash`, a dict of the messages:

```html
{% if flash.notice %}
<div class="alert alert-success">{{flash.notice}}</div>
{% endif %}
{% if flash.alert %}
<div class="alert alert-warning">{{flash.alert}}</div>
{% endif %}
```

The keys are free (`notice` and `alert` are a convention). A message is used
up when a page shows it (when a template is rendered); a request that shows
none, such as a redirect or a login, leaves it for the next one.
`my flash notice "..." -now` is a message for this request, for a page
rendered without a redirect.

## Stores

| store | |
|---|---|
| `memory` | in the process, shared by its workers; lost when it stops, and not shared by two processes. The default |
| `database` | the table `session.table` of the datasource, made when it does not exist (`id_`, `data_`, `expires_at_`) |
| `redis` | Redis or Valkey: `SET ... EX ttl`, read with `GETEX` (Redis 6.2 or later), which renews the time to live |
| `none` | no sessions: `set` is an error |
| a command | a store of the application: `cmd load key ttl` returns `{found data}`; `cmd save key data ttl`; `cmd delete key`; `cmd gc` |

Behind a load balancer with several processes, use `database` or `redis`.
The time to live counts from the last request: a session is renewed when it
is used (at most once per tenth of `ttl`, so not every request writes).
Expired sessions are removed now and then (`memory`, `database`) or by Redis
itself.

## Security

- The id is 32 random bytes (OpenSSL), in a cookie `HttpOnly`,
  `SameSite=Lax`, and `Secure` with `secure_cookie`.
- The stores keep only the SHA-256 of the id: who reads the table or Redis
  cannot take a session.
- An id the server did not make is not taken: the visitor gets a new one
  (session fixation).
- The login of [auth](auth.md) gives the session a new id, keeping its data;
  the logout ends it.
- Two requests of the same session at the same time: the last one to end
  writes its data. Keep in the session what a visitor changes one request at
  a time.

The login of auth is not in this session: it is a signed token in its own
cookie ([Passwords and sessions](auth.md#passwords-and-sessions)), so a
restart or a `memory` store does not log anyone out.

## Redis

Trails has a small client of its own (no package to install), used by the
store and free for the application:

```tcl
set r [::trails::redis::connect host localhost port 6379 password "" db 0]
::trails::redis::call $r SET visits 0
::trails::redis::call $r INCR visits
```

A connection per worker thread, opened at the first command and opened again
once when it fails. Errors: `TRAILS REDIS reply` (an error of Redis) and
`TRAILS REDIS io` (the connection).
