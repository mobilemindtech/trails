# Startup and shutdown

`app/bootstrap.tcl` is loaded after the other files of `app/`. In it, the
application registers code for three moments:

```tcl
# app/bootstrap.tcl

# each interpreter: the main one and each worker (HTTP and jobs)
trails::on boot {
  file mkdir ./data/uploads/products
  ::myapp::load_settings
}

# once, in the main process, before serving
trails::on start {
  ::myapp::seed
  ${::trails::app::log}::info "ready"
}

# each interpreter, when the server stops
trails::on stop {
  ::myapp::flush_metrics
}
```

| Event | When | Where |
|---|---|---|
| `boot` | after the configuration, the database and the files of `app/`, before the routes | in each interpreter: the main one, each HTTP worker, each job thread, the tests and the commands (`routes`, `user`, `jobs`) |
| `start` | before the server starts serving | only in the main process of the server; does not run in the tests or in the commands |
| `stop` | when the server stops | in each interpreter that ran `boot` in the server |

- The scripts run in the global namespace, in the order they were registered.
- There can be several of each event.
- An error in `boot` or `start` keeps the application from starting; an
  error in `stop` goes to the log, and the other `stop` scripts run anyway.
- `stop` always runs when `boot` ran: also when `start` fails, and in the
  commands (`user`, `jobs`).

## What each one is for

- **boot**: what each interpreter needs to have: folders, local caches,
  template filters, connections to external services.
- **start**: what must happen only once: initial data (the first admin,
  demo products), notices, configuration checks.
- **stop**: closing connections, writing what was kept in memory.

The example shop creates the admin from `ADMIN_EMAIL` and `ADMIN_PASSWORD`
in `start`:

```tcl
trails::on start {
  if {[info exists ::env(ADMIN_EMAIL)]
      && ![::domain::User exists {lower(username) = lower(:u)} [dict create u $::env(ADMIN_EMAIL)]]} {
    [::trails::auth::create_user $::env(ADMIN_EMAIL) $::env(ADMIN_PASSWORD) admin] destroy
  }
}
```

## Signals

The server stops on `SIGTERM` (`docker stop`, systemd) or `SIGINT`
(Ctrl+C):

1. it stops accepting connections and finishes the requests in progress;
2. the job threads finish the job in progress and exit;
3. `stop` runs in each interpreter;
4. the process exits with code 0.

In dev, the reloader restarts the server the same way when a file changes:
the `stop` and `boot` hooks run on each restart.

## Events

Besides the hooks of the application's life, Trails has an event bus,
`::trails::events`, for what happened while it runs: a job done, a mail
sent, a request to the AI. Whoever wants to know (metrics, logs, the
application) subscribes:

```tcl
# app/bootstrap.tcl
trails::on boot {
  ::trails::events::on mail.failed {apply {{data} {
    ${::trails::app::log}::error "mail to [dict get $data to]: [dict get $data error]"
  }}}
}
```

| Command | |
|---|---|
| `::trails::events::on event cmd` | subscribes `cmd`: it is called with the data of the event (a dict) appended; the same command twice is one subscription |
| `::trails::events::off event cmd` | removes the subscription |
| `::trails::events::emit event data` | calls the subscribers of the event, in the order they subscribed |

- The subscriptions belong to the interpreter: each worker (HTTP or jobs) has
  its own, so subscribe in a `boot` hook.
- An error in a subscriber goes to the log (as a warning) and does not reach
  whoever emitted the event; the other subscribers run anyway.
- The application can emit its own events with `emit`.

The events of Trails:

| Event | Data | When |
|---|---|---|
| `job.done` | `job ms` | a job's `perform` returned |
| `job.failed` | `job ms error stack` | a job's `perform` raised an error |
| `mail.sent` | `to subject ms` | a mail was delivered by the transport |
| `mail.failed` | `to subject ms error` | the transport failed |
| `ai.request` | `model ms stop_reason` and the usage fields (`input_tokens`, `output_tokens`...) | a request of the [ai](ai.md) plugin answered |
| `ai.failed` | `model type` | a request of the ai plugin failed (also the ones that are retried) |

`ms` is the duration in milliseconds; `job` is the class of the job. The
[observability](observability.md) plugin uses these events for its metrics.
