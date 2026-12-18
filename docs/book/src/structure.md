# Structure and commands

## Folders

```
app.tcl                      entry point: ./app.tcl <command>
app/conf/application.yaml    configuration
app/domain/                  models (namespace ::domain)
app/services/                services (::services)
app/mailers/                 mailers (::mailers)
app/jobs/                    jobs (::jobs)
app/filters/                 filter and middleware procs
app/handlers/                procs that answer routes of application.yaml
app/views/                   HTML templates; *.tcl with procs of HTML in Tcl
app/controllers/             controllers (::controllers)
app/migrations/NNN_*.sql     migrations
app/views/mailers/           email templates
app/i18n/<locale>.yaml       messages of each locale (en.yaml, pt-BR.yaml...)
app/bootstrap.tcl            startup and shutdown hooks
app/assets/                  public files, at /public/...
plugins/<name>/              plugins of the application
tests/                       tests (tests/all.tcl runs them all)
data/                        the SQLite database of development
```

The `.tcl` files of `app/` are loaded in the global namespace, in this
order: `domain`, `services`, `mailers`, `jobs`, `filters`, `handlers`,
`views`, `controllers` and, last, `app/bootstrap.tcl`. In each folder the
order is alphabetical, and the files of a folder come before those of its
subfolders. This way a controller already finds the models, services and
procs it needs.

When a file fails because it uses a class that does not exist yet (a
superclass defined in a file that comes later, such as `AccountController`
inheriting from `ShopController`), it is loaded again after the others in the
folder. The error only shows up if the class does not exist anywhere.

`app/views/*.html` are not loaded: they are read on each request.

The files of the [plugins](plugins.md) in use (from `plugins/`, from Trails
or from a `trails-<name>` package) are loaded before those of the
application, which can change them; their views and messages are looked up
after the application's. The messages of `app/i18n/` are described in
[Internationalization](i18n.md).

## Names

| Thing | Name | File |
|---|---|---|
| Model | `::domain::Post` | `app/domain/post.tcl` |
| Service | `::services::PostService` | `app/services/PostService.tcl` |
| Mailer | `::mailers::PostMailer` | `app/mailers/PostMailer.tcl` |
| Mailer templates | | `app/views/mailers/postMailer/*.html`, `*.txt` |
| Job | `::jobs::PublishPost` | `app/jobs/PublishPost.tcl` |
| Controller | `::controllers::PostController` | `app/controllers/PostController.tcl` |
| Routes | `/post/...` | |
| Views | | `app/views/post/*.html` |
| Table | `post` (columns `title_`...) | `app/migrations/001_create_post.sql` |

The bindings follow the names: `PostController` uses `PostService`, which
uses `::domain::Post`. Each one can be replaced by an option, and other
services and mailers arrive by [injection](dependency-injection.md).

## Commands

A new application is created with `trails create NAME` (see
[Getting started](getting-started.md#a-new-application)). Inside it,
`./app.tcl` does the rest:

```
./app.tcl dev ?-no-reload?        server in dev; restarts when a file changes
./app.tcl prod                    server in prod
./app.tcl serve <dev|test|prod>   server in the environment (or TRAILS_ENV)
./app.tcl migrate ?dev|test|prod? applies the pending migrations
./app.tcl routes ?dev|test|prod?  lists the routes
./app.tcl test ?-file GLOB? ?tcltest options?
./app.tcl generate <what> <Name> ?field:type ...? ?-force?
./app.tcl generate auth
./app.tcl user ?environment? <add|list|passwd|roles|enable|disable|totp|delete> ...
./app.tcl jobs ?environment? ?work ?queue ...?|list|failed|retry ?ID|all?|clear?
./app.tcl <command> ?environment? ...   a command of a plugin
./app.tcl help
```

All of them accept `-config FILE` instead of `app/conf/application.yaml`.

### Plugin commands

The plugins enabled in `application.yaml` can add commands, which
`./app.tcl help` lists along with the plugin that provides each one:

```sh
./app.tcl console                       # a REPL with the application loaded
./app.tcl console -e {set ::trails::version}  # runs the code (or a file)
./app.tcl ai "how many products are out of stock?"
./app.tcl ai prod "question"            # in the environment prod
```

See [Plugins](plugins.md), [Console](console.md) and [AI](ai.md).

## Environments

The environment is `dev`, `test` or `prod`, from `TRAILS_ENV` (or `ENV`);
`dev` by default. `serve` does not assume dev: without the environment in
the command or in `TRAILS_ENV`, it refuses to start. The `dev`, `prod` and
`test` commands choose their own; `serve`, `migrate`, `routes`, `user`,
`jobs` and the plugin commands accept the environment as an argument.

```sh
TRAILS_ENV=prod ./app.tcl migrate
./app.tcl serve prod
```

The environment chooses the `datasource` section and is seen in code with
`config getenv`, `config is_dev`, `config is_test` and `config is_prod`.
