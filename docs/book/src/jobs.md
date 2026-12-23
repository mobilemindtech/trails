# Jobs

Jobs are background tasks, stored in the `trails_jobs` table of the database:
sending an email, building a report, cleaning up old data. A job that fails
is tried again, and a job can run periodically.

## Defining

```tcl
# app/jobs/SendReceipt.tcl
namespace eval ::jobs {
  oo::class create SendReceipt {
    ::trails::jobs::Job {
      queue mail            ;# default: default
      retries 5             ;# attempts in total; default: 3
      inject {OrderService}
    }
    method perform {order_id} {
      set order [$orderService detail $order_id]
      ...
    }
  }
}
```

`./app.tcl generate job SendReceipt` creates the file.

## Enqueuing

```tcl
::trails::jobs::enqueue SendReceipt 42                 ;# as soon as possible
::trails::jobs::enqueue SendReceipt 42 -in 300         ;# 5 minutes from now
::trails::jobs::enqueue SendReceipt 42 -at $epoch      ;# at a given time
::trails::jobs::enqueue SendReceipt 42 -queue urgent   ;# in another queue
```

The options come at the end, after the arguments: an argument that happens to
be `-in` is not mistaken for the option. The arguments are values stored in
the database: pass ids, not objects. The job reads what it needs when it
runs.

## Periodic jobs

```tcl
oo::class create CleanCarts {
  ::trails::jobs::Job {
    every 3600              ;# seconds
    inject {CartService}
  }
  method perform {} {
    $cartService cleanup 30
  }
}
```

On startup there is always one schedule of each periodic job (and only one,
even when the server and `./app.tcl jobs` start together); after each run, the
next one is scheduled `every` seconds later. A periodic job that runs out of
attempts does not stop: it waits for the next period, with the error stored.

## Failures

An error in `perform` schedules a new attempt after 15 s, 60 s, 135 s...
(attempts² × 15 s). After `retries` attempts in total, the job becomes
`failed`, with the last error stored.

A job that has been `running` for more than `jobs.timeout` seconds (default
600) is considered dead (the process crashed in the middle) and goes back to
the queue; the workers check for this every minute. A job that takes longer
than that runs again: keep jobs short, or raise the `timeout`. Each worker
only changes the rows it took.

## Events

Each run of a job emits an event on the [event bus](lifecycle.md#events):
`job.done` with `{job ms}` when `perform` returns, and `job.failed` with
`{job ms error stack}` when it raises an error (also on the attempts that will be
retried). The [observability](observability.md) plugin counts them.

```tcl
::trails::events::on job.failed {apply {{data} {
  ${::trails::app::log}::warn "job [dict get $data job]: [dict get $data error]"
}}}
```

## Who runs them

```yaml
jobs:
  mode: thread       # default
  workers: 1         # threads of the thread mode
  poll: 1            # seconds between looks at the table when there are no jobs
  keep_done: false   # keeps the rows of finished jobs
  timeout: 600       # seconds until a running job is considered dead
```

| Mode | |
|---|---|
| `thread` | threads inside the server process (default outside the tests) |
| `process` | none in the server: run `./app.tcl jobs` in a separate process |
| `inline` | `enqueue` runs the job right away (default in the tests) |
| `off` | the jobs are stored and nothing runs them |

The job threads load the application like the HTTP workers (with the `boot`
hook) and stop together with the server, finishing the job in progress.

With `process`, run as many processes as you want, for all queues or for
some:

```sh
./app.tcl jobs                    # all queues
./app.tcl jobs work mail urgent   # only these
./app.tcl jobs prod               # in another environment
```

Each job is taken by a single worker (a conditional update in the database),
so processes and threads can share the same table.

## Managing

```sh
./app.tcl jobs list               # pending, running and failed
./app.tcl jobs failed             # the failed ones, with the error
./app.tcl jobs retry 12           # a failed job goes back to the queue
./app.tcl jobs retry all
./app.tcl jobs clear              # deletes the failed and the finished ones
```

## In the tests

In `inline` mode, `enqueue` runs the job right away: the effect is already
there when the test checks. To test the queue, change the mode and run the
jobs by hand:

```tcl
test receipt_queued {} -setup {
  config set jobs mode thread
} -body {
  ::trails::jobs::enqueue SendReceipt 42
  set before [llength [mails]]
  ::trails::testing::run_jobs           ;# runs the ones that are due
  expr {[llength [mails]] - $before}
} -cleanup {
  config set jobs mode inline
} -result 1
```
