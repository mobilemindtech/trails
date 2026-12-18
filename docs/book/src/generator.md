# Code generator

```
./app.tcl generate <what> <Name> ?field:type ...? ?-force? ?-driver D?
```

| What | Creates |
|---|---|
| `scaffold` | model, migration, service, controller, views and tests |
| `domain` | `app/domain/<name>.tcl` (with a `validate` block) and the test |
| `migration` | `app/migrations/NNN_create_<table>.sql` |
| `service` | `app/services/<Name>Service.tcl` and the test |
| `controller` | `app/controllers/<Name>Controller.tcl` and the test |
| `views` | `app/views/<name>/{index,show,create,edit,form}.html` |
| `job` | `app/jobs/<Name>.tcl` |
| `mailer` | `app/mailers/<Name>Mailer.tcl` and `app/views/mailers/<name>Mailer/welcome.{html,txt}` |
| `auth` | `app/domain/user.tcl` and the `app_user` migration |

Field types: `string` (default), `text`, `int`, `double`, `bool`, `date`,
`datetime`.

```sh
./app.tcl generate scaffold Post title:string body:text published:bool
./app.tcl generate job PublishPost
./app.tcl generate mailer Post
```

- Files that already exist are kept, unless `-force` is given.
- The migration uses the SQL of the driver of the current environment;
  `-driver mysql` chooses another.
- The first generated test also creates `tests/helper.tcl` and
  `tests/all.tcl`.
- The scaffold generates views with the `templates/main.html` layout,
  created if it does not exist.

The application itself is created by `trails create NAME` (see
[Getting started](getting-started.md#a-new-application)), with the layout,
the tests helper and a start page already in place.

After the scaffold:

```sh
./app.tcl migrate
./app.tcl test
./app.tcl dev       # http://localhost:3000/post
```
