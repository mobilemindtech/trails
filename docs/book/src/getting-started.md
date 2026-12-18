# Getting started

## Requirements

- Tcl 9.0 or 9.1, with Thread and tdbc (they come in the Tcl tarball) and the
  database driver (`tdbc::sqlite3` also comes in it);
- [tcllib](https://core.tcl-lang.org/tcllib) (logger, yaml, base32, base64;
  smtp and mime for [emails](mail.md));
- [tjit](https://github.com/mobilemindtech/tjit), used by tfast;
- OpenSSL (`libcrypto`), only for [authentication](auth.md).

## Installing

```sh
git clone https://github.com/mobilemindtech/trails.git && cd trails
make check-deps     # checks tjit, tcllib, tdbc, libcrypto...
make install        # the package in [info library]/trails, the command in /usr/local/bin/trails
```

`make install` installs the package into the Tcl library directory
(`LIBDIR=...` changes it) and the `trails` command into `$(BINDIR)`
(`/usr/local/bin` by default; `make install BINDIR=~/.local/bin`). `make deps`
clones tfast, tcldb, tcl-sjson, tcl-tools and tcl-simple-templater into
`.deps`; they are needed by the application too, installed in the system or
in its `.tcl/` folder (see [below](#dependencies-in-tcl)).

## A new application

```sh
trails create myapp
cd myapp
./app.tcl dev        # http://localhost:3000
```

```
trails create NAME ?-dir PARENT? ?-title TITLE? ?-force?
```

`-dir` creates the application in `PARENT/NAME` (default: the current
folder); `-title` is the name shown on the pages (default: from the name,
`my-app` becomes `My App`); `-force` writes into a folder that is not empty.
`trails version` prints the version.

The generated application:

```
myapp/
  app.tcl                       ./app.tcl <command>
  README.md
  .gitignore                    .tcl/ and data/
  app/
    bootstrap.tcl               startup and shutdown hooks
    conf/application.yaml       the configuration (port 3000, SQLite, i18n en and pt-BR)
    controllers/IndexController.tcl
    views/
      index/index.html          the welcome page
      templates/main.html       the layout
      404.html  error.html      the error pages
    i18n/en.yaml  pt-BR.yaml    the messages
    assets/css/app.css          at /public/css/app.css
    domain/  services/  migrations/  mailers/  jobs/  filters/  handlers/
  tests/
    all.tcl  helper.tcl  index.test
  data/                         the SQLite database of dev
  plugins/                      plugins of the application
```

`IndexController` answers `/` with a welcome page that shows the versions
of Trails and Tcl, the environment and the next steps, with a link to switch
the language between `en` and `pt-BR` (`?lang=pt-BR`; see
[Internationalization](i18n.md)). `auth.secret` gets a random value for dev.

`tests/index.test` has 3 tests: the start page, the page in pt-BR and a 404.

```sh
./app.tcl test
```

### Dependencies in .tcl

An application finds its packages in the system or in its `.tcl/` folder,
which comes before the system packages (and is in `.gitignore`):

```
myapp/
  app.tcl
  .tcl/
    trails/  tfast/  tcldb/  sjson/  tools/  tcl-simple-templater/
```

```sh
mkdir -p .tcl
for r in trails tfast tcldb tcl-sjson tcl-tools tcl-simple-templater; do
  git clone -q https://github.com/mobilemindtech/$r.git .tcl/$r
done
```

tclp does the same from a `tclp.yaml` and generates a `deps.tcl`, which
`app.tcl` sources when it exists, before the `auto_path` line.

> Tcl searches for packages from the **end** of `auto_path`, and between two
> copies of the same version the last one found wins. That is why `./.tcl`
> must appear only once, at the start: if it also appears at the end (the
> `deps.tcl` appends it there), a copy of the same version installed in the
> system wins.

The generated `app.tcl`:

```tcl
#!/usr/bin/env tclsh
# myapp: ./app.tcl help
cd [file dirname [file normalize [info script]]]
if {[file exists deps.tcl]} { source deps.tcl }

# the packages of ./.tcl before the ones installed in the system, even of
# the same version: ./.tcl once, at the start of auto_path
set local [file normalize ./.tcl]
set ::auto_path [linsert [lsearch -all -inline -not -exact $::auto_path $local] 0 $local]

package require trails

namespace import ::trails::*

run_app
```

The minimum `app/conf/application.yaml`, for an application made by hand:

```yaml
web:
  server:
    port: 3000

datasource:
  dev:
    driver: sqlite3
    database: ./data/dev.db
    auto_migrate: true
  test:
    driver: sqlite3
    database: ':memory:'
```

## A CRUD

```sh
./app.tcl generate scaffold Post title:string body:text published:bool
```

The generator creates the model, the migration, the service, the controller,
the views and the tests:

```
app/domain/post.tcl
app/migrations/001_create_post.sql
app/services/PostService.tcl
app/controllers/PostController.tcl
app/views/post/{index,show,create,edit,form}.html
tests/{domain,services,controllers}/*.test
```

The views use the layout `app/views/templates/main.html`; `tests/helper.tcl`
and `tests/all.tcl` are kept as they are.

```sh
./app.tcl test        # the 3 tests of the start page and the 4 of Post
./app.tcl dev         # http://localhost:3000/post
```

In `dev` the migration is applied at startup and the server restarts when a
`.tcl`, `.yaml` or `.sql` file changes. `./app.tcl routes` lists the routes:

```
::>   GET            /post                        PostController.index
::>   GET            /post/create                 PostController.create
::>   POST           /post                        PostController.save
::>   GET            /post/:id                    PostController.show
::>   GET            /post/:id/edit               PostController.edit
::>   PUT,PATCH      /post/:id                    PostController.update
::>   DELETE         /post/:id                    PostController.delete
```

The same routes answer JSON:

```sh
curl -H 'accept: application/json' localhost:3000/post
curl -H 'content-type: application/json' -d '{"title":"Hi","body":"...","published":true}' localhost:3000/post
```

## An action

`app/controllers/PostController.tcl` has only the scaffold declaration. An
action is a public method that receives the request:

```tcl
oo::class create PostController {
  Controller {
    scaffold true
  }

  # GET /post/published
  method published {req} {
    set posts [$postService list {published = 1} {} -orderby {id desc}]
    try {
      my render -json-entities $posts
    } finally {
      foreach p $posts { $p destroy }
    }
  }
}
```

`$postService` is the `PostService`, which the controller receives by name.
Entities are TclOO objects: whoever fetches them destroys them. The next
chapters cover each part in detail.
