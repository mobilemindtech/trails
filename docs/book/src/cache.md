# Cache

`::trails::cache` keeps values for a while: results of slow queries, of
calls to other services, pieces of pages.

```yaml
cache:
  store: memory          # memory (default), redis, none, or a command
  ttl: 300               # seconds, when set does not give one
  max_entries: 10000     # memory: the ones that expire first go above this
  redis: {host: localhost, port: 6379, password: "", db: 0, prefix: "trails:cache:"}
```

```tcl
# the script runs only when the key is not in the cache; its result is kept
set rates [::trails::cache::fetch rates 3600 { $rateService download }]

::trails::cache::set rate:usd 5.42 600
::trails::cache::get rate:usd 0           ;# the default when it is not there
::trails::cache::delete rate:usd
::trails::cache::incr hits:/home          ;# a counter
::trails::cache::incr sms:$user 1 3600    ;# the ttl is set when it is made
::trails::cache::clear
```

In a controller, `my cache fetch|get|set|...`; the script of `fetch` runs in
the action, with its variables.

| | |
|---|---|
| `get key ?default?` | the value, or the default |
| `set key value ?ttl?` | `ttl 0`: no expiry |
| `fetch key ttl script` | the value, or the result of the script (kept); an error keeps nothing |
| `exists key` | |
| `delete key ?key ...?` | |
| `incr key ?by? ?ttl?` | adds and returns; atomic among the workers |
| `clear` | everything (Redis: the keys of the prefix) |

Values are strings: keep the data of an entity (a dict), not the object.
Keys have no spaces.

## Stores

| store | |
|---|---|
| `memory` | in the process, shared by its workers |
| `redis` | shared by every process; Redis expires the keys |
| `none` | nothing is kept: `fetch` always runs the script |
| a command | `cmd load key` returns `{found value}`; `cmd save key value ttl`; `cmd delete key`; `cmd incr key by ttl`; `cmd clear` |

## Making a cache stale

Deleting every key of a list (`products:page:1`, `:2`...) is hard. A version
in the key is simpler: a change increments it, and the keys of before are not
read again (they expire):

```tcl
method catalog {page} {
  set v [::trails::cache::get catalog:version 0]
  ::trails::cache::fetch catalog:$v:$page 60 { my Page $page }
}
method changed {} { ::trails::cache::incr catalog:version }
```

The shop of the example does this with its catalog.
