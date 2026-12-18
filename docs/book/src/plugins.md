# Plugins

A plugin is a folder with a `plugin.tcl` and the same folders as an
application: models, services, controllers, jobs, views, translations and
assets. Trails ships three: [console](console.md),
[observability](observability.md) and [ai](ai.md).

## Turning one on

```yaml
plugins:
  console: {roles: admin}
  observability: {}
```

The options of each plugin are merged over its defaults. A plugin is looked
for in `./plugins/<name>` of the application, then in the plugins of trails,
then as the Tcl package `trails-<name>`. `./app.tcl routes` lists the routes
of the plugins with the others, and `./app.tcl help` their commands.

## Writing one

```
plugins/search/
  plugin.tcl
  app/
    services/SearchService.tcl
    controllers/SearchController.tcl
    views/search/index.html
    i18n/en.yaml
    assets/search/search.js     # at /public/search/search.js
```

```tcl
# plugins/search/plugin.tcl
::trails::plugins::define search {
  version 0.1
  description "Full text search of the products"
  requires {}                   ;# other plugins, loaded before this one
  defaults {path /search limit 20}
  http {
    # after the routes of the application: routes and middlewares;
    # returns the routes, for ./app.tcl routes
    ::tfast::tfast get [option path] {req { ::search::page $req }}
    list [dict create methods get path [option path] action search controller {} roles {}]
  }
  commands {
    reindex {args} {            ;# ./app.tcl reindex ?env?
      ::search::reindex
    }
  }
}
```

The `http` script and the commands run in the namespace
`::trails::plugins::<name>`. The options are read with
`::trails::plugins::option search limit` (or `options search` for all).

The files of a plugin are loaded before those of the application, so the
application can change what a plugin defines. Its views and translations are
found after the application's: an application overrides a view of a plugin
by writing a file with the same path. Keep the views and assets of a plugin
in a folder with its name (`views/search/`, `assets/search/`) so they do not
clash with those of the application.

For work at boot, start or stop, a plugin uses [`trails::on`](lifecycle.md);
to know about jobs, mails and requests to Claude, the
[events](lifecycle.md#events).

## A plugin as a package

A package `trails-search` says where its plugin is:

```tcl
package provide trails-search 0.1
::trails::plugins::provide search [file dirname [info script]]
```
