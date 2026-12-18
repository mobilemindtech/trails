# Configuration

The configuration lives in `app/conf/application.yaml`. All sections are
optional.

```yaml
log:
  level: info                    # debug, info, notice, warn, error

web:
  server:
    hostname: 0.0.0.0            # default: localhost
    port: 5151                   # default: 3000
    workers: 4                   # threads that serve requests; default 1
    log: -                       # access log: a file, or - (stdout)
  template:
    views: ./app/views
    errors:                      # error pages
      - {status: 404, template: 404.html}
      - {status: '*', template: error.html}
    render:                      # another template engine (optional)
      file: ::SimpleTemplater::render
      text: ::SimpleTemplater::renderString
  public:
    assets: [./app/assets]       # served at /public/...
    extensions: '*'              # or .css,.js,.png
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

i18n:
  default: en
  locales: [en, pt-BR]

plugins:
  console: {roles: admin}
  observability: {}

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
    driver: mysql                # sqlite3, mysql or postgres
    database: app
    host: localhost
    port: 3306
    user: app
    password: ${DB_PASSWORD}
    pool_size: 10
```

The `web.routes` and `web.middlewares` sections are in
[Routes and middlewares](routes.md), `auth` in [Authentication](auth.md),
`web.template` in [Views](views.md), `mail` in [Emails](mail.md), `jobs`
in [Jobs](jobs.md), `i18n` in [Internationalization](i18n.md) and `plugins`
in [Plugins](plugins.md). The [reference](reference.md) lists every key.

## Environment variables

Any value can use `${NAME}` (empty when the variable does not exist) or
`${NAME:-default}` (the default when it does not exist or is empty):

```yaml
web:
  server:
    port: ${PORT:-5151}
datasource:
  prod:
    password: ${DB_PASSWORD}
```

The substitution is done on the text, before the YAML is read.

`TRAILS_LOG_LEVEL` overrides `log.level`.

## datasource

One section per environment. Without the section of the current
environment, the application starts without a database (with a warning).

| Key | |
|---|---|
| `driver` | `sqlite3`, `mysql` or `postgres` |
| `database` | the file (SQLite), or the database name. `:memory:` is an in-memory database |
| `host`, `port`, `user`, `password` | MySQL and PostgreSQL |
| `pool_size` | connections per worker; default 5 |
| `show_sql` | logs the SQL |
| `auto_migrate` | applies the migrations when the server starts |
| `wal` | SQLite: WAL mode (readers do not block the writer); default `true` |
| `busy_timeout` | SQLite: milliseconds to wait for a lock; default 5000 |
| `immediate` | SQLite: transactions with `BEGIN IMMEDIATE`; default `true` |

The folder of the SQLite file is created if it does not exist.
`datasource.migrations` changes the migrations folder.

### SQLite with several workers

The workers, the jobs thread and the commands (`./app.tcl jobs`, `user`) use
the same file. With the defaults, this works without `database is locked`
errors:

- `wal` allows reading while another connection writes;
- `busy_timeout` makes a write wait its turn instead of failing;
- `immediate` takes the write lock at the start of the transaction. Without
  it, a transaction that reads and then writes fails at once when another
  connection wrote in between, and SQLite does not wait in that case.

The cost of `immediate`: a `with_new_transaction` inside a transaction of the
same thread waits for the outer one and fails. Turn it off if you need that.

## i18n

```yaml
i18n:
  default: pt-BR                 # the locale when nothing else says; default en
  locales: [pt-BR, en]           # the locales the site offers; default: the default
  dir: ./app/i18n                # <locale>.yaml: pt-BR.yaml, en.yaml...
  param: lang                    # ?lang=en changes the locale...
  cookie: lang                   # ...and keeps it in this cookie
  timezone: :America/Sao_Paulo   # of the dates; default: the server's
```

The locale of a request comes from the `param` in the query, then the
`cookie`, then the browser's `Accept-Language`, then `default`. Messages,
plurals and the formatting of numbers and dates are in
[Internationalization](i18n.md).

## session

Where the sessions of the visitors are kept: `memory` (default), `database`
or `redis`; the cookie and the time to live. See [Sessions and
flash](sessions.md).

```yaml
session:
  store: redis
  ttl: 604800
  redis: {host: localhost, port: 6379}
```

## cache and pubsub

```yaml
cache:
  store: memory          # memory, redis or none
  ttl: 300
pubsub:
  store: process         # process or redis: the broadcast of websockets among processes
```

See [Cache](cache.md) and [Websockets](websockets.md#pubsub).

## web.assets and web.pagination

```yaml
web:
  assets: {host: "", max_age: 31536000}   # the versions of /public: views.md#assets
  pagination: {per: 20, max_per: 100}
```

## plugins

A mapping from the plugin name to its options, which are merged over the
plugin's defaults:

```yaml
plugins:
  console: {roles: admin}        # Tcl in the server, at /console
  observability: {}              # /metrics, /health, /ready
  search: {}                     # ./plugins/search
```

A plugin is looked up in `./plugins/<name>`, in the plugins that come with
Trails, or as the package `trails-<name>`. A plain list of names
(`plugins: [console, observability]`) also works, when no options are
needed. See [Plugins](plugins.md).

## In code

```tcl
namespace import ::trails::configs::config

config get web server port            ;# error if it does not exist
config getdef web server port 3000    ;# with a default
config exists auth secret
config set myapp feature on           ;# changes it in memory
config getall                         ;# the whole dict
config getenv                         ;# dev, test or prod
config is_dev
```

Sections of the application itself can be read the same way:

```yaml
mail:
  from: noreply@example.com
```

```tcl
set from [config getdef mail from ""]
```
