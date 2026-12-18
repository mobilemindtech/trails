# Console

The plugin `console` runs Tcl in the server, with the application loaded:
models, services, the database. It is the place to look at the data, fix a
record or try a service, like the Grails console or `rails console`.

```yaml
plugins:
  console:
    enabled: dev            # dev (default): only in dev; true: always; false: off
    path: /console
    roles: admin            # with auth; without auth, only from localhost in dev
    second_factor: true     # the user needs TOTP turned on
    setup: /account/security    # where to turn it on (else 403)
    max_output: 1048576     # bytes of output kept
```

## The page

`/console` has an editor (Ctrl+Enter runs), the output of `puts`, the result
of the last command and the error with its stack. *Rollback* runs the code in
a transaction that is rolled back at the end: a way to try a change. The last
50 snippets are kept in the browser.

```tcl
set p [::domain::Product get 3]
puts [$p prop name]
$p destroy
::domain::Product count
```

Each run is in a new namespace (nothing is kept from one run to the next), in
the worker that answers, and goes to the log with the user and the code.
There is no time limit: a loop that never ends holds the worker.

With the [ai](ai.md) plugin on (and its `console` option), the page also has
an *Ask the AI* field: Claude writes the code for what you ask, with the
models of the application, and puts it in the editor. It never runs it: you
read it and press Run.

## Security

The console runs any code with the rights of the server, so:

- outside dev it is off unless `enabled: true`;
- with auth, only the `roles` get it, and with `second_factor` only users
  with TOTP on;
- without auth, only in dev and only from localhost;
- the requests need the CSRF token, like every POST.

## In the terminal

```sh
./app.tcl console                  # a REPL, in dev
./app.tcl console prod -e '::domain::Order count'
./app.tcl console prod script.tcl
```
