# Development and production

## In development

```sh
./app.tcl dev
```

- The server restarts when a `.tcl` file of `app/` (or of Trails itself, in
  `.tcl/trails`) changes. Templates need no restart: they are read on each
  request. `-no-reload` turns the reloader off.
- Pending migrations are applied on startup (`auto_migrate`).
- Mails go to the log; jobs run in a thread of the server.
- Error pages show the stack of the error.

## In production

```sh
./app.tcl migrate prod
./app.tcl prod                 # or: ./app.tcl serve prod, or TRAILS_ENV=prod ./app.tcl serve
```

`./app.tcl serve` without an environment refuses to start, so it does not
run in dev by accident (with the error stack in the pages and development
secrets).

### Checklist

- `auth.secret` from an environment variable, with 32 characters or more:
  `openssl rand -base64 48`.
- `auth.secure_cookie: true` when the site is on HTTPS.
- Database and SMTP passwords in variables (`${DB_PASSWORD}`), never in the
  YAML.
- `web.server.workers` according to the cores and the database: each worker
  opens up to `pool_size` connections.
- Middlewares `security_headers` (with `nosniff`, and a `csp`) and
  `origin_check`; `rate_limit` on the API routes, on sign-up and on the ones
  that change the second factor.
- `permit` in the scaffold controllers, and `allowed-methods` with `post` on
  the actions that change data.
- CSRF on (the default), with `{{csrf_field|safe}}` in every form.
- The `session_version` and `totp_step` fields in the users model.
- The console off (the default), or on with the second factor, which it always
  asks for in production (see [Console](console.md#security)).
- `log.level: info` and `web.server.log` for the access log.

### Monitoring

The [observability](observability.md) plugin gives a production site
`/metrics` (Prometheus), `/health` and `/ready` (for liveness and readiness
probes of a load balancer or Kubernetes), request logs and slow-request
warnings. To time the SQL yourself, tcldb has a hook called after each
statement: `::tcldb::db::on_query cmd`, with `cmd sql microseconds ok`.

### Behind a proxy

tfast speaks HTTP/1.1 without TLS. In production, put nginx, Caddy or a load
balancer in front, terminating TLS:

```nginx
location / {
  proxy_pass http://127.0.0.1:5151;
  proxy_set_header Host $host;
  proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
  proxy_http_version 1.1;
  proxy_set_header Upgrade $http_upgrade;       # websockets
  proxy_set_header Connection "upgrade";
}
```

With `rate_limit` behind a proxy, count by the proxy's header (`key`),
otherwise all clients look like a single one.

### systemd

```ini
[Unit]
Description=loja
After=network.target

[Service]
WorkingDirectory=/srv/loja
ExecStart=/srv/loja/app.tcl prod
EnvironmentFile=/srv/loja/.env
Restart=on-failure
User=loja

[Install]
WantedBy=multi-user.target
```

`systemctl stop` sends `SIGTERM`: the server finishes the requests and jobs in
progress, runs the `stop` hooks and exits (see
[Startup and shutdown](lifecycle.md)).

### Jobs in a separate process

With `jobs.mode: process`, the server does not run jobs; run one or more
processes:

```ini
ExecStart=/srv/loja/app.tcl jobs prod
```

### Database

SQLite works well for small sites, with the WAL and `immediate` defaults
(see [Configuration](configuration.md#sqlite-with-several-workers)). For more
concurrent writes, or more than one machine, use MySQL or PostgreSQL: just
change the `datasource.prod` section. SQL migrations must be compatible with
the chosen database.

## Installing Trails on the system

In the Trails repository:

```sh
make check-deps     # checks tjit, tcllib, tdbc, libcrypto...
make install        # in [info library]/trails and the command in /usr/local/bin/trails;
                    # LIBDIR=..., BINDIR=... and DESTDIR=... change the destination
```

With Trails installed, an application does not need `.tcl/trails`, and the
`trails` command creates new applications (`trails create myapp`, see
[Getting started](getting-started.md)).
