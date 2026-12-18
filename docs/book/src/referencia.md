# Referência

## Comandos

```
./app.tcl dev ?-no-reload?
./app.tcl prod
./app.tcl serve <dev|test|prod>         # ou TRAILS_ENV
./app.tcl migrate ?dev|test|prod?
./app.tcl routes ?dev|test|prod?
./app.tcl test ?-file GLOB? ?opções do tcltest?
./app.tcl generate <scaffold|domain|migration|service|controller|views|job|mailer> <Nome> ?campo:tipo ...? ?-force? ?-driver D?
./app.tcl generate auth
./app.tcl user ?env? add NOME ?-roles a,b? ?-password P?
./app.tcl user ?env? <list | passwd NOME | roles NOME a,b | enable NOME | disable NOME | totp NOME ?-off? | delete NOME>
./app.tcl jobs ?env? ?work ?fila ...??
./app.tcl jobs ?env? <list | failed | retry ?ID|all? | clear>
./app.tcl help
```

Todos aceitam `-config ARQUIVO`. O ambiente vem de `TRAILS_ENV` (ou `ENV`).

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
  middlewares: [NOME ?args?, {path: P, use: "NOME ?args?"}]
  routes: [{path, methods, handler, enter, leave, roles, websocket, csrf, routes}]
  websocket: {path: P, handler: PROC}
  csrf: true                             # ou {enabled, exempt: [GLOB], secret}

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
  transport: log|test|smtp|file|none      # padrão por ambiente
  from: ...
  dir: ./data/mails
  smtp: {host, port: 587, user, password, tls: starttls|none}

jobs:
  mode: thread|process|inline|off          # inline nos testes
  workers: 1
  poll: 1
  keep_done: false
  timeout: 600

datasource:
  migrations: ./app/migrations
  <ambiente>:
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

`${VAR}` e `${VAR:-padrão}` em qualquer valor.

## Controller

Opções: `scaffold`, `domain`, `service`, `route-path`, `route-prefix`,
`allowed-methods` (padrão `get`), `filters`, `roles`, `inject`, `permit`,
`csrf`, `abstract`, `websocket`.

Métodos especiais: `enter {req}`, `leave {req resp}`, `recover {req err}`,
`view_context {req}`, `on_open {sock info}`, `on_message {sock text}`,
`on_binary {sock bytes}`, `on_close {sock}`.

| Método | |
|---|---|
| `render ?opções?` | `-view`, `-model`, `-tpl-text`, `-json-entity`, `-json-entities`, `-json-data` (`-tpl`, `-list`), e as do tfast (`-text`, `-html`, `-json`, `-status`, `-headers`...) |
| `view nome ?ctx?` | o HTML de um template |
| `json valor ?tpl? ?status?` | JSON com sjson |
| `redirect url ?status?` | |
| `not_found ?mensagem?` | |
| `param req nome ?padrão?` | |
| `input req` | formulário ou JSON, sem `_method` |
| `wants_json req` | |
| `service ?Nome?`, `mailer Nome`, `domain` | |
| `action`, `request`, `base` | |
| `send`, `broadcast`, `sockets`, `socket_info`, `socket_user`, `close_socket` | websockets |

## Service

Opções: `domain`, `inject`.

Métodos: `list`, `get`, `find`, `count`, `exists`, `build`, `create`,
`update`, `delete`, `save`, `validate`, `with_transaction`,
`with_new_transaction`, `domain`.

`::trails::services::invalid {campo mensagem ...}`: erro `TRAILS VALIDATION`.

## Model

`ActiveRecord {table_name T fields {...} belongs_to {...} has_one {...}}`.

Classe: `get`, `find`, `find_all`, `count`, `exists`, `insert_many`,
`with_transaction`, `with_new_transaction`. Instância: `save`, `update`,
`delete`, `prop`, `props`, `to_json_string`, `to_dict`, `related`.

`::trails::domain`: `fields`, `key`, `to_dict`, `to_dicts`, `pick`,
`to_json`, `list_to_json`.

## Mailer

`::trails::mail::Mailer {from F inject {...}}`; `my mail ?opções de send?
-view V -model M`.

`::trails::mail`: `send -to -cc -bcc -from -reply-to -subject -text -html
-headers -attachments`, `later Mailer método ?args?`, `addr_spec texto`,
`deliveries`, `clear`.

## Job

`::trails::jobs::Job {queue Q retries N every S inject {...}}`; `method
perform {...}`.

`::trails::jobs`: `enqueue Nome ?args? ?-in S? ?-at EPOCH? ?-queue Q?`,
`work_once`, `perform`.

## Injeção

`::trails::di::get Nome`, `::trails::di::inject obj {Nome {var Nome}}`.

## Ciclo de vida

`trails::on boot|start|stop script`.

## Auth

`::trails::auth`: `check req roles`, `current_user req`, `require_middleware
roles`, `create_user u p ?roles? ?valores?`, `set_password user p`,
`start_session resp user`, `end_session resp`, `token user`, `login_user u p
?otp?`, `use_totp user código`, `revoke_sessions user`, `next_path valor`.

`::trails::auth::totp`: `secret`, `code secret`, `verify secret code`,
`step_of secret code`, `uri secret conta emissor`. `::trails::auth::password`: `hash`, `verify`.

`::trails::csrf`: `token req`, `field req`, `enabled`, `token_for ?sessão?`.

## Testing

`::trails::testing`: `boot`, `request METHOD PATH ?-form -json -body
-content-type -accept -headers -csrf?`, `header resp nome`, `reset_database
?tabela ...?`, `mails`, `clear_mails`, `run_jobs`, `run_all dir ?opções?`.

## Erros

| Código | |
|---|---|
| `TRAILS VALIDATION {campo msg ...}` | validação (422 nos scaffolds) |
| `TRAILS CONFIG` | configuração inválida |
| `TRAILS AUTH EXISTS`, `PASSWORD`, `USERNAME` | `create_user` |
| `TRAILS MAIL` | e-mail inválido ou sem template |
| `TRAILS JOB` | job sem `perform`, inexistente ou sem banco |
| `TRAILS CONTROLLER`, `TRAILS RENDER`, `TRAILS SERVICE`, `TRAILS SCAFFOLD` | uso errado das APIs |
