# Trails: Tcl on Rails

Trails is an MVC web framework for Tcl 9, in the style of Rails: conventions
instead of configuration, a code generator and an application that starts
with one command.

**Full documentation: [mobilemindtech.github.io/trails](https://mobilemindtech.github.io/trails/)**

- TclOO controllers with routes derived from their names, and a full CRUD with `scaffold`;
- models with queries, relations (one and many, many-to-many), pages, transactions and JSON; migrations in SQL, with rollback;
- services with validation and dependency injection;
- views in templates or in HTML written in Tcl; assets with versions for a long browser cache;
- authentication in the database, roles per route or action, second factor (TOTP), new password by e-mail, e-mail confirmation, lockout;
- sessions and flash messages, a cache (in memory or Redis);
- emails with templates, background jobs, websockets with rooms across workers and processes (Redis);
- internationalization (messages, plurals, numbers and dates per locale);
- plugins: a console, observability (metrics, health) and AI;
- startup and shutdown hooks, clean stop on SIGTERM;
- tests that make requests without a server.

It runs on [tfast](https://github.com/mobilemindtech/tfast) (threaded HTTP
server), [tcldb](https://github.com/mobilemindtech/tcldb)
(SQLite, MySQL, PostgreSQL), [sjson](https://github.com/mobilemindtech/tcl-sjson)
and [SimpleTemplater](https://github.com/mobilemindtech/tcl-simple-templater).

## Quick start

```sh
make install                      # the package, and the command trails in /usr/local/bin
trails create myapp
cd myapp
./app.tcl dev                     # http://localhost:3000
```

The requirements (Tcl 9, tjit, tcllib, tdbc) and the dependencies are in
[Getting started](https://mobilemindtech.github.io/trails/getting-started.html).
`trails create` makes the whole application: configuration, a start page
(in English and Portuguese), a layout, error pages and tests. Then:

```sh
./app.tcl generate scaffold Post title:string body:text published:bool
./app.tcl dev                     # http://localhost:3000/post
```

## A taste

A controller:

```tcl
namespace eval ::controllers {
  oo::class create PostController {
    Controller {
      scaffold true                     ;# index, show, create, save, edit, update, delete
      roles {* admin index {} show {}}  ;# public reading; the rest, admin
      inject {{mail PostMailer}}
    }

    # GET /post/published
    method published {req} {
      my render -model [dict create posts [$postService list {published = 1} {} -orderby {id desc}]]
    }
  }
}
```

A service, with validation:

```tcl
namespace eval ::services {
  oo::class create PostService {
    Service {}
    method validate {post} {
      if {[$post prop title] eq ""} {
        ::trails::services::invalid {title "the title is required"}
      }
    }
  }
}
```

A periodic job and an email in the background:

```tcl
namespace eval ::jobs {
  oo::class create Digest {
    ::trails::jobs::Job { every 86400 inject {PostService} }
    method perform {} { ... }
  }
}

::trails::mail::later PostMailer published $post_id
```

Routes and middlewares in `application.yaml`:

```yaml
web:
  server: {port: 5151, workers: 4}
  middlewares:
    - security_headers
    - {path: /api, use: "rate_limit limit 100 per 60"}
  routes:
    - path: /api
      roles: '*'
      routes:
        - {path: /posts, handler: ::api::posts}
```

And a test:

```tcl
test create_post {} -setup reset_database -body {
  dict get [request POST /post -form {title Hello body Text}] status
} -result 303
```

## Example

[trails-app](https://github.com/mobilemindtech/trails-app) is a small online
shop: accounts, an admin with 2FA, products with images, cart, checkout,
emails and jobs.

## Developing Trails

```
make deps          clones tfast, tcldb, tcl-sjson, tcl-tools and tcl-simple-templater into .deps
make check-deps    checks the packages (tjit, tcllib, tdbc, libcrypto...)
make test          runs the tests (TEST=html.test for some files)
make install       installs into [info library]/trails and the command trails into
                   /usr/local/bin (LIBDIR=..., BINDIR=..., DESTDIR=...)
mdbook serve docs/book   the book, at http://localhost:3000
```

CI runs the tests with Tcl 9.0 and 9.1 and publishes the book on GitHub Pages.

## License

[Apache 2.0](LICENSE)
