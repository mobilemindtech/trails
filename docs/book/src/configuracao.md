# Configuração

A configuração fica em `app/conf/application.yaml`. Todas as seções são
opcionais.

```yaml
log:
  level: info                    # debug, info, notice, warn, error

web:
  server:
    hostname: 0.0.0.0            # padrão: localhost
    port: 5151                   # padrão: 3000
    workers: 4                   # threads que atendem; padrão 1
    log: -                       # access log: um arquivo, ou - (stdout)
  template:
    views: ./app/views
    errors:                      # páginas de erro
      - {status: 404, template: 404.html}
      - {status: '*', template: error.html}
    render:                      # outro motor de templates (opcional)
      file: ::SimpleTemplater::render
      text: ::SimpleTemplater::renderString
  public:
    assets: [./app/assets]       # servidos em /public/...
    extensions: '*'              # ou .css,.js,.png
  middlewares:
    - request_id
    - security_headers
    - origin_check
    - {path: /api, use: "rate_limit limit 100 per 60"}
  routes:
    - {path: /status, handler: ::status}
  websocket:
    path: /events
    handler: ::events            # proc {event sock data}

auth:
  enabled: true
  secret: ${AUTH_SECRET}

mail:
  from: "Loja <loja@example.com>"
  smtp:
    host: ${SMTP_HOST}
    user: ${SMTP_USER}
    password: ${SMTP_PASSWORD}

jobs:
  workers: 1
  timeout: 600

datasource:
  migrations: ./app/migrations
  dev:
    driver: sqlite3
    database: ./data/dev.db
    pool_size: 1
    show_sql: false
    auto_migrate: true
  test:
    driver: sqlite3
    database: ':memory:'
  prod:
    driver: mysql                # sqlite3, mysql ou postgres
    database: app
    host: localhost
    port: 3306
    user: app
    password: ${DB_PASSWORD}
    pool_size: 10
```

As seções `web.routes` e `web.middlewares` estão em
[Rotas e middlewares](rotas.md), `auth` em [Autenticação](auth.md),
`web.template` em [Views](views.md), `mail` em [E-mails](emails.md) e `jobs`
em [Jobs](jobs.md). A [referência](referencia.md) lista todas as chaves.

## Variáveis de ambiente

Qualquer valor pode usar `${NOME}` (vazio quando a variável não existe) ou
`${NOME:-padrão}` (o padrão quando ela não existe ou está vazia):

```yaml
web:
  server:
    port: ${PORT:-5151}
datasource:
  prod:
    password: ${DB_PASSWORD}
```

A troca é feita no texto, antes de ler o YAML.

`TRAILS_LOG_LEVEL` troca o `log.level`.

## datasource

Uma seção por ambiente. Sem a seção do ambiente atual, a aplicação sobe sem
banco (com um aviso).

| Chave | |
|---|---|
| `driver` | `sqlite3`, `mysql` ou `postgres` |
| `database` | o arquivo (SQLite), ou o nome do banco. `:memory:` é um banco em memória |
| `host`, `port`, `user`, `password` | MySQL e PostgreSQL |
| `pool_size` | conexões por worker; padrão 5 |
| `show_sql` | registra o SQL no log |
| `auto_migrate` | aplica as migrations ao subir o servidor |
| `wal` | SQLite: modo WAL (leitores não bloqueiam o escritor); padrão `true` |
| `busy_timeout` | SQLite: milissegundos de espera por uma trava; padrão 5000 |
| `immediate` | SQLite: transações com `BEGIN IMMEDIATE`; padrão `true` |

A pasta do arquivo SQLite é criada se não existir. `datasource.migrations`
troca a pasta das migrations.

### SQLite com vários workers

Os workers, a thread de jobs e os comandos (`./app.tcl jobs`, `user`) usam o
mesmo arquivo. Com os padrões, isso funciona sem erros de `database is locked`:

- `wal` deixa ler enquanto outra conexão escreve;
- `busy_timeout` faz a escrita esperar a vez em vez de falhar;
- `immediate` pega a trava de escrita no começo da transação. Sem ele, uma
  transação que lê e depois escreve falha na hora quando outra conexão
  escreveu no meio, e o SQLite não espera nesse caso.

O custo do `immediate`: um `with_new_transaction` dentro de uma transação da
mesma thread espera pela de fora e falha. Desligue-o se precisar disso.

## Em código

```tcl
namespace import ::trails::configs::config

config get web server port            ;# erro se não existir
config getdef web server port 3000    ;# com padrão
config exists auth secret
config set myapp feature on           ;# muda em memória
config getall                         ;# o dict inteiro
config getenv                         ;# dev, test ou prod
config is_dev
```

Seções próprias da aplicação podem ser lidas do mesmo jeito:

```yaml
mail:
  from: noreply@example.com
```

```tcl
set from [config getdef mail from ""]
```
