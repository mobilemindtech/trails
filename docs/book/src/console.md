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
    second_factor: true     # the user needs TOTP turned on (production: always)
    confirm_minutes: 30     # production: how long a code opens the console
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

The editor colors the Tcl and indents it: Enter keeps the indentation (one
more after `{` or `[`), `}` goes back to the line of its pair, Tab and
Shift+Tab move the selected lines, and *Indent* (Alt+Shift+F) does the whole
text; the lines inside a string stay as they are. Ctrl+Z undoes all of it.
Esc and then Tab leaves the editor with the keyboard.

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
- in production the second factor is not optional: `second_factor: false` is
  ignored, and a model without `totp_secret` turns the console off;
- in production the session is not enough either: the console asks for a code
  of the authenticator, which opens it for `confirm_minutes`. The code of the
  login does not work again (with the field `totp_step`), a logout ends the
  confirmation, and a user has 5 tries every 5 minutes;
- without auth, only in dev and only from localhost;
- the requests need the CSRF token, like every POST.

## In the terminal

The command does not ask for a code: who can run it already has the files and
the passwords of the server.

```sh
./app.tcl console                  # a REPL, in dev
./app.tcl console prod -e '::domain::Order count'
./app.tcl console prod script.tcl
```
