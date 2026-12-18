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
