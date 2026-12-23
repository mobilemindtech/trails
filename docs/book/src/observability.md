# Observability

The plugin `observability` counts what the application does and gives it to
Prometheus, answers the health checks of a load balancer or Kubernetes,
traces the requests and logs the slow ones.

```yaml
plugins:
  observability:
    metrics_path: /metrics      # Prometheus text format
    metrics_token: ${METRICS_TOKEN}   # Bearer token of the scraper; without it,
                                # /metrics answers only to localhost
    health_path: /health        # alive: always 200
    ready_path: /ready          # ready: the database and the checks, else 503
    path: /observability        # the page of the numbers ("" : off)
    roles: admin
    log_requests: false         # a JSON line per request in the log
    slow_ms: 1000               # a warning for slower requests (0: none)
    buckets: [5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000]   # ms
    keep_requests: 100          # the last requests, with their SQL (0: none)
    keep_errors: 100            # different errors, with their stack (0: none)
    keep_sql: 300               # different SQL statements (0: none)
```

The numbers are of the process: the workers (threads) add to the same
counters.

## Metrics

| Metric | Labels |
|---|---|
| `trails_http_requests_total` | method, route, status |
| `trails_http_request_duration_seconds` (histogram) | method, route |
| `trails_http_requests_in_flight` | |
| `trails_sql_queries_total` | result (ok, error) |
| `trails_sql_duration_seconds_total` | |
| `trails_jobs_total` | job, result (done, failed) |
| `trails_job_duration_seconds` (summary) | job |
| `trails_jobs_queue`: the jobs in the table (not in mode inline) | status (pending, running, failed) |
| `trails_jobs_late_seconds`: how late the oldest due job is | |
| `trails_mails_total` | result (sent, failed) |
| `trails_ai_requests_total` | model, result |
| `trails_ai_tokens_total` | model, kind (input, output, cache_read_input, cache_creation_input) |
| `trails_process_start_time_seconds`, `trails_process_resident_memory_bytes` | |
| `trails_info` | version, env, tcl |

The `route` label is the pattern of the route (`/product/:id`), not the path,
so the number of series stays small; a path with no route is `(unmatched)`,
and static files `/public/*`. Errors (500) are counted too.

```yaml
# prometheus.yml
scrape_configs:
  - job_name: shop
    authorization: {credentials: the-metrics-token}
    static_configs: [{targets: ["shop:5151"]}]
```

### Numbers of the application

```tcl
::trails::plugins::observability::count shop_orders_total 1 {status paid}   ;# a counter
::trails::plugins::observability::gauge shop_carts 12                       ;# a value of now
::trails::plugins::observability::observe shop_payment_seconds 0.8          ;# its sum and count

# app/bootstrap.tcl: the HELP of the number
::trails::plugins::observability::describe shop_orders_total "Orders placed"
```

They are in `/metrics` and in the page. The labels are for few values (a
status, a kind), not for ids or e-mails: past 1000 series, new ones are left
out, with a warning in the log.

## Health checks

`/health` answers 200 while the process is up (liveness). `/ready` checks the
database (`select 1`) and the checks of the application, and answers 503 when
one fails (readiness):

```json
{"status":"ok","checks":{"database":{"status":"ok","ms":0.21}}}
```

```tcl
# app/bootstrap.tcl: a check is a command that returns true when all is well
::trails::plugins::observability::check smtp {::shop::smtp_up}
```

## Traces and logs

Each request gets a trace id: the one of the W3C `traceparent` header it
came with, or a new one. It is in the answer (`X-Trace-Id`), in the request
(`req get $req trace_id`) and in the log lines of the plugin. To pass the
trace on to another service:

```tcl
set h [list traceparent [::trails::plugins::observability::traceparent $req]]
```

With `log_requests: true`, each request is a JSON line in the log:

```json
{"time":"2026-12-18T13:30:00Z","method":"GET","path":"/product/3","route":"/product/:id","status":200,"ms":4.21,"sql":2,"sql_ms":0.80,"trace_id":"...","user":"ana","ip":"10.0.0.7"}
```

A request slower than `slow_ms` is a warning, with its number of SQL
queries and the time in them.

## The page

`/observability` (the `roles` of auth; without auth, only localhost) shows
the requests per second, the errors, the latency of each route (average and
p50, p95, p99 of the histogram), the jobs and their queue, the mails, the
memory and the time up, read again every 5 seconds. Also:

- the requests, the errors and the average time of each minute of the last hour;
- **errors** of requests and jobs: the same error in the same place is one
  line, with a count, the last trace id and the stack in *Details*;
- the **last requests**, with where in their time each SQL statement was: a
  list that repeats a query for each row shows at once;
- the **SQL** with the most time in all.

The SQL is kept without its values, and the path of a request without its
query string; the message and the stack of an error are kept as they are, so
the page is for `roles` you trust. It all lives in the memory of the process,
up to the `keep_` limits (about 0.1 ms per request), and goes when it stops:
for more than that, use Prometheus.
