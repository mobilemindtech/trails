# Reference

## Commands

```
trails create NAME ?-dir PARENT? ?-title TITLE? ?-force?
trails version
trails help
```

`trails create` makes a new application in `PARENT/NAME` (default `./NAME`),
from `templates/app` of Trails: `app.tcl`, `app/` with the configuration, a
controller and an index page, `tests/` and `.gitignore`. `-title` is the
title of the site (default: the name, `my-app` -> `My App`); `-force` writes
in a folder that is not empty. Inside the application, `./app.tcl` does the
rest:

```
./app.tcl dev ?-no-reload?
./app.tcl prod
./app.tcl serve <dev|test|prod>         # or TRAILS_ENV
./app.tcl migrate ?dev|test|prod?
./app.tcl migrate ?env? rollback ?N?    # undo the last N (the part after "-- down")
./app.tcl migrate ?env? status
./app.tcl routes ?dev|test|prod?
./app.tcl test ?-file GLOB? ?tcltest options?
./app.tcl generate <scaffold|domain|migration|service|controller|views|job|mailer> <Name> ?field:type ...? ?-force? ?-driver D?
./app.tcl generate auth
./app.tcl user ?env? add NAME ?-roles a,b? ?-password P?
./app.tcl user ?env? <list | passwd NAME | roles NAME a,b | enable NAME | disable NAME | totp NAME ?-off? | delete NAME>
./app.tcl jobs ?env? ?work ?queue ...??
./app.tcl jobs ?env? <list | failed | retry ?ID|all? | clear>
./app.tcl console ?env? ?-e CODE | FILE?                       # plugin console
./app.tcl ai ?env? ?-model M? ?-effort E? ?-system S? QUESTION  # plugin ai
./app.tcl help
```

All of them accept `-config FILE`. The environment comes from `TRAILS_ENV`
(or `ENV`). A plugin can add commands (`./app.tcl <command> ?env? ...`).

## application.yaml

```yaml
log:
  level: info

web:
  server:
    hostname: localhost
    port: 3000
    workers: 1
    log: -                                 # access log
  template:
    views: ./app/views
    errors: [{status: 404, template: 404.html}, {status: '*', template: error.html}]
    render: {file: CMD, text: CMD}
  public:
    assets: [./app/assets]
    extensions: '*'
  middlewares: [NAME ?args?, {path: P, use: "NAME ?args?"}]
  routes: [{path, methods, handler, enter, leave, roles, websocket, csrf, routes}]
  websocket: {path: P, handler: PROC}
  csrf: true                             # or {enabled, exempt: [GLOB], secret}

auth:
  enabled: false
  secret: ...
  model: ::domain::User
  max_age: 86400
  secure_cookie: false
  login: /login
  logout: /logout
  home: /
  after_logout: /login
  min_password: 8
  login_rate: 10 60
  login_view: login.html
  messages: {invalid: ..., inactive: ..., otp: ...}
  rules: [{path: P, roles: R}]

mail:
  transport: log|test|smtp|file|none      # default per environment
  from: ...
  dir: ./data/mails
  smtp: {host, port: 587, user, password, tls: starttls|none}

jobs:
  mode: thread|process|inline|off          # inline in the tests
  workers: 1
  poll: 1
  keep_done: false
  timeout: 600

cache:
  store: memory                            # memory, redis, none, or a command
  ttl: 300
  max_entries: 10000
  redis: {host: localhost, port: 6379, password: "", db: 0, prefix: "trails:cache:"}

pubsub:
  store: process                           # process or redis
  redis: {host: localhost, port: 6379, password: "", db: 0, prefix: "trails:pubsub:"}

session:
  store: memory                            # memory, database, redis, none, or a command
  cookie: trails_sid
  ttl: 604800                              # idle seconds
  max_age: ""                              # of the cookie ("" : the browser session)
  secure_cookie: false                     # default: auth.secure_cookie
  samesite: Lax
  table: trails_session
  redis: {host: localhost, port: 6379, password: "", db: 0, prefix: "trails:session:"}

i18n:
  default: en
  locales: [en]                            # default: [default]
  dir: ./app/i18n
  param: lang
  cookie: lang
  timezone: ...                            # default: the server's

plugins:
  <name>: {option: value, ...}             # or a list of names

datasource:
  migrations: ./app/migrations
  <environment>:
    driver: sqlite3|mysql|postgres
    database: ...
    host: ...
    port: ...
    user: ...
    password: ...
    pool_size: 5
    show_sql: false
    auto_migrate: false
    wal: true                              # sqlite3
    busy_timeout: 5000                     # sqlite3
    immediate: true                        # sqlite3
```

`${VAR}` and `${VAR:-default}` in any value.

## Controller

Options: `scaffold`, `domain`, `service`, `route-path`, `route-prefix`,
`allowed-methods` (default `get`), `filters`, `roles`, `inject`, `permit`,
`csrf`, `abstract`, `websocket`.

Special methods: `enter {req}`, `leave {req resp}`, `recover {req err}`,
`view_context {req}`, `on_open {sock info}`, `on_message {sock text}`,
`on_binary {sock bytes}`, `on_close {sock}`.

| Method | |
|---|---|
| `render ?options?` | `-view`, `-model`, `-tpl-text`, `-json-entity`, `-json-entities`, `-json-data` (`-tpl`, `-list`), and those of tfast (`-text`, `-html`, `-json`, `-status`, `-headers`...) |
| `view name ?ctx?` | the HTML of a template |
| `json value ?tpl? ?status?` | JSON with sjson |
| `redirect url ?status?` | |
| `not_found ?message?` | |
| `param req name ?default?` | |
| `input req` | form or JSON, without `_method` |
| `wants_json req` | |
| `service ?Name?`, `mailer Name`, `domain` | |
| `action`, `request`, `base` | |
| `send`, `broadcast`, `broadcast_room`, `join_room`, `leave_room`, `rooms`, `room_sockets`, `sockets`, `socket_info`, `socket_user`, `close_socket` | websockets |
| `paginate req source ?where? ?params? ?options?` | a page of the request: `items total page per pages links prev_url next_url` |
| `cache cmd ?arg ...?` | the [cache](cache.md) |
| `asset name` | the URL of a file of `/public` with its version |

## Service

Options: `domain`, `inject`.

Methods: `list`, `get`, `find`, `count`, `exists`, `build`, `create`,
`update`, `delete`, `save`, `check`, `validate`, `with_transaction`,
`with_new_transaction`, `domain`.

`::trails::services::invalid {field message ...}`: a `TRAILS VALIDATION`
error.

## Model

`ActiveRecord {table_name T fields {...} validate {...} belongs_to {...} has_one {...} has_many {...} many_to_many {...}}`.

Class: `get`, `find`, `find_all`, `count`, `exists`, `paginate page per ?where? ?params? ?options?`,
`insert_many`, `with_transaction`, `with_new_transaction`. Instance: `save`,
`update`, `delete`, `prop`, `props`, `to_json_string`, `to_dict`,
`related name ?-orderby? ?-reload?`, `clear_related ?name?`, `link_many`,
`unlink_many`, `set_many`.

`::tcldb::migrations`: `run dir`, `rollback dir ?steps?`, `status dir`.

`::trails::domain`: `fields`, `key`, `to_dict`, `to_dicts`, `bind`, `pick`,
`normalize`, `to_json`, `list_to_json`.

`::trails::validation`: `check values rules ?-model C -id ID?`, `assert
values rules`, `rules_of Class`, `check_entity entity`, `register name
cmd message`. Rules: `required accepted int number bool date datetime email
url min max length min_length max_length format in not_in confirm unique
check label`; `-message` on any of them.

## Mailer

`::trails::mail::Mailer {from F inject {...}}`; `my mail ?send options?
-view V -model M`.

`::trails::mail`: `send -to -cc -bcc -from -reply-to -subject -text -html
-headers -attachments`, `later Mailer method ?args?`, `addr_spec text`,
`deliveries`, `clear`.

## Job

`::trails::jobs::Job {queue Q retries N every S inject {...}}`; `method
perform {...}`.

`::trails::jobs`: `enqueue Name ?args? ?-in S? ?-at EPOCH? ?-queue Q?`,
`work_once`, `perform`.

## Injection

`::trails::di::get Name`, `::trails::di::inject obj {Name {var Name}}`.

## Lifecycle

`trails::on boot|start|stop script`.

## Events

`::trails::events`: `on event cmd`, `off event cmd`, `emit event data`. `cmd`
is called with the data (a dict); the subscriptions are per interpreter, and
an error of a subscriber goes to the log.

| Event | Data |
|---|---|
| `job.done` | `job ms` |
| `job.failed` | `job ms error stack` |
| `mail.sent` | `to subject ms` |
| `mail.failed` | `to subject ms error` |
| `ai.request` | `model ms stop_reason` and the usage fields (`input_tokens`, `output_tokens`...) |
| `ai.failed` | `model type` |

## Cache

`::trails::cache`: `get key ?default?`, `set key value ?ttl?`, `fetch key ttl
script`, `exists key`, `delete key ...`, `incr key ?by? ?ttl?`, `clear`.

## Pubsub

`::trails::pubsub`: `subscribe topic cmd` (`cmd topic message`),
`unsubscribe topic ?cmd?`, `publish topic message`, `topics`, `wait_ready
?ms?`. `::trails::controllers::ws_broadcast Controller data ?-room R? ?-type
T?`.

## Assets and pagination

`::trails::assets`: `path name`, `version name`, `integrity name`. Filters
`asset`, `integrity`.

`::trails::pagination`: `of req ?per?` (`{page per}`), `page req source
?args?`, `links req result`. Filter `pager`.

## Session

`::trails::session` (in a controller: `my session CMD ...`):

| Command | |
|---|---|
| `get key ?default?`, `set key value`, `unset key`, `exists key`, `all` | the data of the session of the request |
| `clear` | no data |
| `destroy` | ends the session and its cookie |
| `regenerate` | a new id, the same data |
| `id` | the id, "" without a session |
| `flash key value` | a message for the next page (`my flash key value ?-now?`) |
| `flash_now key value` | a message for this request |
| `flashes` | the messages of this request (templates: `flash`) |
| `active?` | in a request, with sessions on |

`::trails::redis`: `connect ?host H? ?port P? ?password W? ?db N? ?timeout MS?`
returns a name; `call name CMD ?arg ...?`; `close_all`.

## Internationalization

`::trails::i18n`:

| Command | |
|---|---|
| `t key ?-locale L? ?-count N? ?name value ...?` | the message of the key; `{name}` is replaced by the value; with `-count`, the plural form (`key.one`, `key.other`, `key.zero`); a key that is not found is returned as it is |
| `has key ?locale?` | whether there is a message for the key |
| `with locale script` | runs the script with that locale (a job, a mail, a test) |
| `current` | the locale of the request being answered, else the default |
| `locales` | the locales the site offers |
| `number n ?decimals? ?locale?` | `1234.5` -> `1,234.50` / `1.234,50` (`format.decimal`, `format.thousands`) |
| `date seconds ?date\|datetime? ?locale?` | a date in `format.date` / `format.datetime`, in `i18n.timezone` |
| `add locale messages` | adds messages (a flat dict `{key message}`) |
| `register_plural lang cmd` | the plural rule of a language: `cmd n` returns `one`, `other`... |
| `negotiate req` | the locale a request asks for: `?lang=`, the cookie, `Accept-Language`, else the default |

Templates: `{{t.key}}`, and the filters `t:"prefix."`, `number:"2"`, `date`,
`datetime`. In a controller: `my t key ...`.

## Plugins

`::trails::plugins`:

| Command | |
|---|---|
| `define name {version V description D requires {...} defaults {...} http {...} commands {...}}` | in the `plugin.tcl` of a plugin |
| `option name key ?default?` | an option of a plugin |
| `options name` | its options: the `defaults` merged with `plugins.<name>` of the YAML |
| `names` | the plugins loaded, in order |
| `dir name` | the folder of a loaded plugin |
| `find name` | the folder of a plugin: `./plugins/<name>`, the plugins of Trails or the package `trails-<name>`; an error when not found |

`::trails::plugins::observability::count name ?n? ?labels?`, `gauge name value
?labels?`, `observe name value ?labels?`, `describe name text`: numbers of the
application in `/metrics`.

`::trails::plugins::observability::check name cmd`: a check of the
application for `/ready`; `cmd` returns true when it is fine.

## AI

`::trails::ai` (plugin `ai`):

| Command | |
|---|---|
| `ask prompt ?options?` | asks Claude; returns the text of the answer |
| `tool name -description D -schema JSON -command CMD` | a tool Claude may call: `CMD` is called with the input (a dict), its result goes to Claude |
| `tools` | the names of the tools |

Options of `ask`: `-system S`, `-model M`, `-max_tokens N`, `-effort
low|medium|high|xhigh|max`, `-schema JSON` (returns the dict of the JSON
answer), `-tools {name ...}`, `-max_turns N`, `-on_text CMD` (streaming of
the text), `-messages M` (the `messages` of a previous `-full` result: the
conversation goes on), `-cache bool`, `-full 1` (returns a dict `text data
stop_reason usage model messages`). The defaults come from `plugins.ai`.

## Creating an application

`::trails::create::app name ?-dir PARENT? ?-title TITLE? ?-force 1? ?-quiet
1?`: what `trails create` does; returns the folder of the application.

## Auth

`::trails::auth`: `check req roles`, `current_user req`, `require_middleware
roles`, `create_user u p ?roles? ?values?`, `set_password user p`,
`start_session resp user`, `end_session resp`, `token user`, `login_user u p
?otp?`, `use_totp user code`, `revoke_sessions user`, `next_path value`.

`::trails::auth::account`: `send_confirmation user`, `token reset|confirm
user ?ttl?`, `user_of reset|confirm token`, `locked? username`. Routes:
`/password/forgot`, `/password/reset`, `/confirm`.

`::trails::auth::totp`: `secret`, `code secret`, `verify secret code`,
`step_of secret code`, `uri secret account issuer`. `::trails::auth::password`: `hash`, `verify`.

`::trails::csrf`: `token req`, `field req`, `enabled`, `token_for ?session?`.

## Testing

`::trails::testing`: `boot`, `request METHOD PATH ?-form -json -body
-content-type -accept -headers -csrf?`, `header resp name`, `reset_database
?table ...?`, `mails`, `clear_mails`, `run_jobs`, `run_all dir ?options?`.

## Errors

| Code | |
|---|---|
| `TRAILS VALIDATION {field msg ...}` | validation (422 in the scaffolds) |
| `TRAILS CONFIG` | invalid configuration |
| `TRAILS AUTH EXISTS`, `PASSWORD`, `USERNAME` | `create_user` |
| `TRAILS MAIL` | invalid mail or missing template |
| `TRAILS JOB` | job without `perform`, nonexistent or without a database |
| `TRAILS PLUGIN` | plugin not found, invalid or badly defined |
| `TRAILS CACHE` | a key with spaces, a ttl that is not a number |
| `TRAILS PUBSUB` | a topic with spaces or `* ? [ ]`; an unknown `pubsub.store` |
| `TRAILS MIGRATION` | `rollback`: a migration without `-- down`, or its file is gone (nothing is undone) |
| `TRAILS SESSION` | a session written outside a request, or with `session.store: none`; `store: database` without a datasource |
| `TRAILS REDIS reply`, `TRAILS REDIS io` | an error of Redis; the connection to it |
| `TRAILS CREATE` | `trails create`: invalid name, or the folder is not empty |
| `TRAILS AI ARGS`, `TRAILS AI <type>` | `ai`: bad arguments; the error type of the API (`rate_limit_error`, `network`...) |
| `TRAILS CONTROLLER`, `TRAILS RENDER`, `TRAILS SERVICE`, `TRAILS SCAFFOLD` | wrong use of the APIs |
