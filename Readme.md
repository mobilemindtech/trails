# Trails: TCL on Rails

Um framework MVC para Tcl 9, sobre:

- [tfast](https://github.com/mobilemindtech/tfast): o servidor HTTP (rotas, middlewares, workers);
- [tcldb](https://github.com/mobilemindtech/tcldb): banco de dados (pool, models, migrations);
- [sjson](https://github.com/mobilemindtech/tcl-sjson): JSON;
- [tools](https://github.com/mobilemindtech/tcl-tools): `Props`;
- [SimpleTemplater](https://github.com/mobilemindtec/tcl-simple-templater): templates HTML.

## Aplicação

```
app.tcl                      ponto de entrada (./app.tcl <comando>)
app/conf/application.yaml    configuração
app/domain/*.tcl             models (::domain)
app/services/*.tcl           services (::services)
app/controllers/*.tcl        controllers (::controllers)
app/views/                   templates
app/migrations/NNN_*.sql     migrations
app/assets/                  arquivos públicos (/public/...)
tests/                       testes
```

`app.tcl`:

```tcl
#!/usr/bin/env tclsh
cd [file dirname [file normalize [info script]]]
source deps.tcl
set ::auto_path [linsert $::auto_path 0 [file normalize ./.tcl]]
package require trails 0.2
namespace import ::trails::*
run_app
```

## Comandos

```
./app.tcl dev                      servidor em dev; reinicia quando um .tcl/.yaml/.sql muda
./app.tcl dev -no-reload           servidor em dev, sem reiniciar
./app.tcl prod                     servidor em prod
./app.tcl serve ?dev|test|prod?    servidor
./app.tcl migrate ?dev|test|prod?  aplica as migrations pendentes
./app.tcl routes                   lista as rotas
./app.tcl test ?-file GLOB? ?opções do tcltest?
./app.tcl generate scaffold Person name:string age:int active:bool
./app.tcl generate auth            model User e a migration da tabela app_user
./app.tcl user add ana -roles admin,editor ?-password P?
./app.tcl user list | passwd NOME | roles NOME a,b | enable NOME | disable NOME
./app.tcl user totp NOME ?-off?    segredo do Google Authenticator (e a URI do QR code)
./app.tcl help
```

`-config FILE` troca o arquivo de configuração. O ambiente vem de `TRAILS_ENV`
(ou `ENV`): `dev` por padrão.

## Configuração

```yaml
log:
  level: info

web:
  server:
    port: 5151
    hostname: 0.0.0.0
    workers: 1
    log: -                       # access log: arquivo, ou - para stdout
  template:
    views: ./app/views
    errors:                      # páginas de erro (para quem aceita HTML)
      - status: 404
        template: 404.html
      - status: '*'
        template: error.html
  public:
    assets: [./app/assets]
    extensions: '*'
  middlewares:                   # de ::tfast::middleware
    - request_id
    - security_headers
    - origin_check
    - {path: /api, use: "rate_limit limit 100 per 60"}
  routes:                        # além das dos controllers
    - path: /hello
      methods: get
      handler: Index.hello       # Controller.action, ou uma proc que recebe req
    - path: /api                 # rotas aninhadas herdam enter, leave e roles
      enter: [::api_key]         # procs {req}
      leave: [::audit]           # procs {req resp}
      routes:
        - {path: /status, handler: ::status}
        - path: /admin
          roles: admin,root      # "*": qualquer usuário logado
          routes:
            - {path: /stats, methods: [get, post], handler: Admin.stats}
            - {path: /live, websocket: true, handler: ::live}   # proc {event sock data}
  websocket:
    path: /ws
    handler: ::ws_handler        # proc {event sock data}

datasource:
  migrations: ./app/migrations
  dev:
    driver: sqlite3              # sqlite3, mysql, postgres
    database: ./data/dev.db
    pool_size: 1
    auto_migrate: true           # aplica as migrations ao iniciar
  prod:
    driver: mysql
    database: app
    host: localhost
    user: app
    password: ${DB_PASSWORD}     # variáveis de ambiente: ${NOME} ou ${NOME:-padrão}

auth:                            # usuários no banco: ./app.tcl generate auth
  enabled: true
  secret: ${AUTH_SECRET}         # assina as sessões: 32 caracteres ou mais
  model: ::domain::User
  max_age: 86400
  secure_cookie: false           # true atrás de HTTPS
  login: /login                  # "" para não registrar
  logout: /logout
  home: /
  login_rate: 10 60              # tentativas por segundos, por endereço
  issuer: minha-app              # nome no app autenticador
  rules:                         # prefixos e os papéis que exigem
    - {path: /reports, roles: "admin,manager"}
```

Em código: `config get web server port`, `config getdef chave ... padrão`,
`config getenv`, `config is_dev` (`namespace import ::trails::configs::config`).

## Models

São models do tcldb (`DBRecord`): veja o README do tcldb para consultas,
relações, transações e JSON.

```tcl
namespace import ::trails::domain::ActiveRecord

namespace eval ::domain {
  oo::class create Person {
    ActiveRecord {
      table_name person
      fields {
        id     {{id_ int key}     {json id int}}
        name   {{name_ string}    {json name str}}
        active {{active_ bool}    {json active bool}}
      }
    }
  }
}

set p [::domain::Person new name Ana]
$p save
::domain::Person find_all {name LIKE :n} {n A%} -orderby {name}
```

Helpers: `::trails::domain::fields`, `key`, `to_dict`, `to_dicts`, `pick`,
`to_json`, `list_to_json`.

## Services

```tcl
namespace import ::trails::services::Service

namespace eval ::services {
  oo::class create PersonService {
    Service {
      domain ::domain::Person     ;# padrão: ::domain::<Nome> de <Nome>Service
    }
    method validate {entity} {
      if {[$entity prop name] eq ""} {
        ::trails::services::invalid {name {name is required}}
      }
    }
  }
}
```

Métodos: `list ?where? ?params? ?options?`, `get id`, `find`, `count`, `exists`,
`build values`, `create values`, `update id values`, `delete id`, `save entity`,
`validate entity`, `with_transaction`, `with_new_transaction`.

## Controllers

```tcl
namespace import ::trails::controllers::Controller

namespace eval ::controllers {
  oo::class create PersonController {
    Controller {
      scaffold true                      ;# ações padrão (abaixo)
      domain ::domain::Person            ;# padrão: o do service, senão ::domain::<Nome>
      route-path /people                 ;# padrão: /person (IndexController: /)
      route-prefix /admin
      allowed-methods {hello get,post}   ;# padrão: qualquer método
      filters {* {auth enter *} save {audit leave post}}
    }

    method hello {req} {
      my render -text "hello, [my param $req name]"
    }
  }
}
```

Todo método público que recebe o request é uma ação, em `/<path>/<ação>` e
`/<path>/<ação>/:id`. Os métodos `enter {req}`, `leave {req resp}` e
`recover {req err}` são filtros de todas as ações (quando não há `filters`).
O service `<Nome>Service` fica na variável `<nome>Service` e em `[my service]`.
Cada worker tem uma instância de cada controller.

Scaffold (uma ação com o mesmo nome substitui a padrão):

| Método e caminho | Ação | |
|---|---|---|
| `GET /person` | index | lista (HTML ou JSON) |
| `GET /person/create` | create | formulário |
| `POST /person` | save | cria; 303 para `/person/:id`, ou 201 em JSON |
| `GET /person/:id` | show | |
| `GET /person/:id/edit` | edit | formulário |
| `PUT, PATCH /person/:id` | update | |
| `DELETE /person/:id` | delete | |

Formulários HTML usam `POST` com o campo `_method` (`PUT`, `PATCH`, `DELETE`).
JSON é escolhido pelo `Accept` ou pelo corpo em JSON. Erros de validação dão 422.

Respostas:

```tcl
my render -text hello                       ;# e -html, -json, -status, -headers... (render do tfast)
my render -model {name Ana}                 ;# views/<controller>/<ação>.html
my render -view list -model $ctx            ;# views/<controller>/list.html; /list a partir de views/
my render -tpl-text {Oi {{name}}} -model {name Ana}
my render -json-entity $person              ;# e -json-entities $list
my json {id 1 name Ana} {id int name str}   ;# com template do sjson
my redirect /person 303
my not_found
return {json {{"x": 1}}}                    ;# listas também valem: {200 body text/plain}
```

Os templates recebem também `controller`, `action`, `base` e `env`. Para ler o
request: `req param $req nome`, `req query`, `req form`, `req json`, `req header`,
`my input $req` (formulário ou JSON), `my wants_json $req`.

Papéis por controller: `roles admin,staff` vale para todas as ações;
um dict dá os papéis por ação, com `*` para as demais e `{}` para pública:

```tcl
Controller {
  roles {* admin index {} me *}    ;# index pública, me para qualquer usuário logado
}
```

Sem usuário, quem pede HTML vai para `/login?next=...` e quem pede JSON
(ou manda `Authorization`) recebe 401; sem o papel, 403. `./app.tcl routes`
mostra os papéis de cada rota.

### Websocket

```tcl
oo::class create ChatController {
  Controller {
    websocket true            ;# GET /chat faz o upgrade
    roles {websocket *}       ;# papéis checados antes do upgrade
  }
  method on_open {sock info} {          ;# info: path params query headers remote ctx
    my broadcast "[my socket_user $sock] entrou" text $sock
  }
  method on_message {sock text} { my broadcast $text }
  method on_binary {sock bytes} {}
  method on_close {sock} {}
  method online {req} { my json [dict create n [llength [my sockets]]] {n int} }  ;# /chat/online
}
```

`my send sock data ?text|binary?`, `my broadcast data ?type? ?except?`,
`my sockets`, `my socket_info sock ?key?`, `my socket_user sock`,
`my close_socket sock ?code? ?reason?`. Os sockets são do worker: com mais de
um worker, `broadcast` alcança só os clientes daquele worker.

## Autenticação

`./app.tcl generate auth` cria `app/domain/user.tcl` (campos `username`,
`password`, `roles`, `active`, `totp_secret`) e a migration. Com `auth.enabled`,
todo request com sessão válida (cookie `trails_session`, HttpOnly e SameSite=Lax,
ou `Authorization: Bearer TOKEN`) traz `req get $req user`, `user_id` e `roles`.

- `GET /login` mostra o formulário (`app/views/login.html` se existir, com
  `next`, `error`, `username`, `otp`, `action`); `POST /login` aceita
  formulário (redireciona para `next`) ou JSON (`{"token", "user", "roles"}`).
  `POST /logout` apaga o cookie.
- Senhas: PBKDF2-HMAC-SHA256 com 600 mil iterações e salt aleatório (libcrypto do
  OpenSSL via FFI do tjit); hashes com menos iterações são refeitos no login.
- Sessão: `id.expira.HMAC-SHA256(secret)`, que inclui parte do hash da senha:
  trocar a senha encerra as sessões. Usuário desativado também perde a sessão.
- Segundo fator: `./app.tcl user totp ana` gera o segredo e a URI `otpauth://`
  (Google Authenticator, Authy, 1Password...). Com ele, o login pede o código
  de 6 dígitos (TOTP, RFC 6238).
- Em código: `::trails::auth::check $req {admin}`, `::trails::auth::current_user $req`,
  `::trails::auth::require_middleware {admin}` (middleware do tfast),
  `::trails::auth::password::hash`, `::trails::auth::totp::verify`.

## HTML em Tcl

Controllers (e `app/views/*.tcl`) têm as tags de `::trails::html`:
`tag ?-atributo valor ...? ?- texto? ?script?`. Texto e atributos são escapados.

```tcl
method index {req} {
  set people [my service list]
  my render -html [document -title Pessoas -css /app.css {
    h1 - Pessoas
    ul -class list {
      foreach p $people { li - [$p prop name] }
    }
    input -type checkbox -name ok -checked 1    ;# booleanos: checked, ou nada com 0
  }]
}
```

`t texto` (texto escapado), `raw html`, `comment`, `capture script`,
`document ?-title -lang -css -js -head -body-attrs? script`; `source` e `time`
são `tag source`/`tag time`. Um layout é uma proc:
`proc layout {title body} { document -title $title { main { uplevel 1 $body } } }`.

## Views

SimpleTemplater: `{{var}}` (escapado), `{{var|safe}}`, `{% for x in lista %}`,
`{% if x %}`, `{% extends ../templates/main.html %}`, `{% block nome %}`,
`{% include form.html %}`. As tags `for`/`if` ficam em linhas próprias.

## Testes

```tcl
package require tcltest
namespace import ::tcltest::*
source [file join [file dirname [file normalize [info script]]] .. helper.tcl]

test person_index {} -body {
  dict get [::trails::testing::request GET /person -accept application/json] status
} -result 200
```

`tests/helper.tcl` (criado pelo gerador) inicia a aplicação no ambiente `test`
(com as migrations). `::trails::testing::request METHOD PATH ?-form d? ?-json t?
?-accept t? ?-headers d?` passa pelos filtros e rotas do tfast sem servidor;
`::trails::testing::reset_database ?tabela ...?` limpa as tabelas dos models.

Testes do framework:

```
tclsh tests/all.tcl
```

## Desenvolvimento do trails

```
make deps          clona tfast, tcldb, tcl-sjson, tcl-tools e tcl-simple-templater em .deps
make check-deps    confere os pacotes (tjit, tcllib, tdbc, libcrypto...)
make test          roda os testes (TEST=html.test para alguns arquivos)
make install       instala em [info library]/trails (LIBDIR=..., DESTDIR=...)
```

O tjit (usado pelo tfast) tem código nativo e não é clonado pelo `make deps`.
O CI (`.github/workflows/tests.yml`) roda os testes com Tcl 9.0 e 9.1.
