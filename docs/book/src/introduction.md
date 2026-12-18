# Trails

Trails is an MVC web framework for Tcl 9, in the style of Rails: conventions
instead of configuration, a code generator and an application that runs with
a single command.

```tcl
namespace eval ::controllers {
  oo::class create HelloController {
    Controller {}

    # GET /hello/greet?name=Ana
    method greet {req} {
      my render -text "Hello, [my param $req name world]"
    }
  }
}
```

A Trails application has:

- **controllers**: TclOO classes whose public methods are actions, with
  routes derived from their names; with `scaffold true`, a full CRUD in HTML
  and JSON;
- **models**: classes bound to tables, with queries, relations, transactions
  and JSON;
- **services**: the business logic of a model, with validation;
- **views**: HTML templates, or HTML written in Tcl;
- **migrations** in SQL, applied at startup in development;
- **authentication** with users in the database, roles per route or per
  action and a second factor (Google Authenticator);
- **dependency injection**: services and mailers handed to whoever asks;
- **emails** with HTML and text templates, over SMTP;
- **background jobs**, with retries and periodic scheduling;
- **internationalization**: messages per locale, plurals, numbers and dates;
- **plugins**, such as a console, observability and AI;
- startup and shutdown **hooks**;
- **websockets** in controllers;
- **tests** that make requests without a server.

## What it is made of

Trails brings together libraries that can also be used on their own:

| Library | Role |
|---|---|
| [tfast](https://github.com/mobilemindtech/tfast) | threaded HTTP/1.1 server, routes, middlewares and websockets, compiled with [tjit](https://github.com/mobilemindtech/tjit) |
| [tcldb](https://github.com/mobilemindtech/tcldb) | tdbc connection pool, models, SQL and migrations |
| [sjson](https://github.com/mobilemindtech/tcl-sjson) | JSON with type templates |
| [tools](https://github.com/mobilemindtech/tcl-tools) | `Props`, the base of models and controllers |
| [SimpleTemplater](https://github.com/mobilemindtech/tcl-simple-templater) | HTML templates |

The supported databases are SQLite, MySQL and PostgreSQL (tdbc drivers).

## This book

[Getting started](getting-started.md) creates an application from scratch.
The following chapters cover each part; the [Reference](reference.md) puts
commands, options and methods on one page.

The code is at [github.com/mobilemindtech/trails](https://github.com/mobilemindtech/trails).
The [example](example.md) is a small online shop, in
[trails-app](https://github.com/mobilemindtech/trails-app).
