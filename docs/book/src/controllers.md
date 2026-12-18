# Controllers

A controller is a class in `::controllers` declared with `Controller`.
Every public method (with a lowercase first letter) that takes the request is
an action.

```tcl
namespace import ::trails::controllers::Controller

namespace eval ::controllers {
  oo::class create PostController {
    Controller {}

    # GET /post/hello and /post/hello/:id
    method hello {req} {
      my render -text "hello, [my param $req name visitor]"
    }
  }
}
```

## Action routes

Each action answers at `/<path>/<action>` and `/<path>/<action>/:id`, only to
`GET` (and `HEAD`), unless `allowed-methods` says otherwise. An action that
changes data should require `POST`: a `GET` can come from any site, with the
user's cookie, and `origin_check` only protects the other methods.

```tcl
Controller {
  allowed-methods {add post remove post search get,post webhook any}
}
```

The path is the controller name without `Controller`, with a lowercase first
letter (`PostController`: `/post`; `BlogPostController`: `/blogPost`). The
`IndexController` answers at `/`, and its `index` action at `/` as well.

The `index` action of any controller also answers at the controller's path
(`GET /post`).

## Options

```tcl
Controller {
  scaffold true                        ;# CRUD actions (below)
  domain ::domain::Post                ;# default: the service's, else ::domain::<Name>
  service ::services::PostService      ;# default: ::services::<Name>Service, if it exists
  route-path /posts                    ;# default: /post
  route-prefix /admin                  ;# /admin/posts/...
  allowed-methods {hello get,post}     ;# methods per action (default: get; any for all)
  permit {title body published}        ;# fields the scaffold accepts from a form
  csrf false                           ;# no CSRF token (APIs, webhooks)
  filters {* {auth enter *} save {audit leave post}}
  roles {* admin index {}}             ;# see Authentication
  inject {CommentService {mail PostMailer}}
  abstract true                        ;# only a base: no routes
  websocket true                       ;# see Websockets
}
```

## Scaffold

With `scaffold true`, the controller gets a CRUD in HTML and JSON, built from
the model:

| Method and path | Action | |
|---|---|---|
| `GET /post` | index | list |
| `GET /post/create` | create | form |
| `POST /post` | save | creates; 303 to `/post/:id`, or 201 in JSON |
| `GET /post/:id` | show | |
| `GET /post/:id/edit` | edit | form |
| `PUT, PATCH /post/:id` | update | |
| `DELETE /post/:id` | delete | |

An action with the same name replaces the default one. The response is JSON
when the `Accept` header asks for JSON, or when the body is JSON. Validation
errors from the service give 422, with the errors in the template (`errors`)
or in the JSON. A database error goes to the log; the client only sees
"could not save" (in dev, the message).

`save` and `update` read the form with `my bind` (in the model's types; an
unchecked box is 0) and validate it with the model's rules. They never
accept the key coming from the form. Without `permit`, they accept the other
fields of the model; with `permit`, only the listed ones. A model with fields
the client must not change (`roles`, `user_id`, `price`...) needs `permit`.
The generator already writes `permit` with the given fields.

## Filters

The methods `enter {req}`, `leave {req resp}` and `recover {req err}` apply to
all actions:

- `enter` returns the request (which may have changed) or a response, which
  ends the request there;
- `leave` returns the response;
- `recover` handles an error of the action and returns a response.

```tcl
method enter {req} {
  if {[req header $req x-api-key] ne [config get api key]} {
    return [render -status 401 -text "invalid key"]
  }
  req set $req started [clock milliseconds]
}

method leave {req resp} {
  resp header $resp x-time [expr {[clock milliseconds] - [req get $req started]}]
}
```

The `filters` option gives filters per action, instead of these methods:
`action {proc when methods}`, with `*` for all.

## Inheritance

A controller can inherit from another: the options, the filters and the
injected services add up. With `abstract true`, the base has no routes of its
own.

```tcl
oo::class create ShopController {
  Controller {
    abstract true
    inject {CartService}
  }
  method enter {req} { ... }      ;# the cart token, for all
}

oo::class create AdminBase {
  superclass ShopController
  Controller {
    abstract true
    roles admin
  }
  method enter {req} {
    set req [next $req]           ;# the base's enter
    ...
  }
}

oo::class create AdminController {
  superclass AdminBase
  Controller { inject {OrderService} }   ;# has cartService and orderService
  method index {req} { ... }
}
```

The order of the files does not matter: a superclass defined in a file that
comes later is resolved at load time.

## Responses

```tcl
my render -text hello                       ;# and -html, -json, -status, -headers...
my render -model {name Ana}                 ;# views/<controller>/<action>.html
my render -view list -model $ctx            ;# views/<controller>/list.html
my render -view /shared/list -model $ctx    ;# views/shared/list.html
my render -tpl-text {Hi {{name}}} -model {name Ana}
my render -json-entity $post                ;# and -json-entities $list
my render -json-data $dict -tpl {id int title str}
my json {id 1 name Ana} {id int name str}   ;# the same, shorter
my redirect /post 303
my not_found
```

Returning a tfast value also works: `render ...`, `redirect ...`, or a list
`{status body content-type}`.

Templates get the model plus `controller`, `action`, `base` (the path, `/` in
the `IndexController`), `prefix` (the path without the trailing slash, to
build `{{prefix}}/{{item.id}}`), `env`, the translations (`t`, `locale`,
`locales`) and the CSRF token (`csrf_token`, `csrf_field`). See
[Views and templates](views.md#what-templates-get).

### view_context

A `view_context {req}` method returns a dict that goes to every template of
the controller (and of its subclasses). It is meant for what the layout shows
on every page:

```tcl
method view_context {req} {
  dict create \
    user [req get $req user] \
    cart_count [$cartService count [req get $req cart]]
}
```

## Translations

`my t key ?args?` translates a key of the messages of the current locale
(`app/i18n/<locale>.yaml`), the same as `::trails::i18n::t`:

```tcl
my t cart.empty
my t cart.items -count 3          ;# the plural form
my t greeting name Ana            ;# "Hello, {name}"
```

A key that is not found is returned as it is. See
[Internationalization](i18n.md).

## Session and flash

`my session get|set|unset|...` reads and writes the session of the visitor,
and `my flash key message` leaves a message for the next page (after a
redirect); see [Sessions and flash](sessions.md).

```tcl
method save {req} {
  my session set last_search [req query $req q]
  my flash notice "Saved"
  my redirect [my base] 303
}
```

## Pagination

`my paginate $req SOURCE ?where? ?params? ?options?` gives the page the
request asks for (`?page=3`, and `?per=50` up to `web.pagination.max_per`) of
a model or a service:

```tcl
method index {req} {
  set page [my paginate $req ::domain::Product {active = 1} {} -orderby {name}]
  my render -model [dict create page $page]
}
```

```html
{% for p in page.items %}<li>{{p.name}}</li>{% endfor %}
{{page|pager|safe}}
```

The result has `items` (dicts of the entities; with `-objects 1`, the
entities, to be destroyed), `total`, `page`, `per`, `pages`, and for links of
your own: `prev_url`, `next_url`, `first`, `last` and `links` (each
`{number url current gap}`: the first page, the last, and the ones near the
current; `gap 1` is a "..."). The URLs keep the other parameters of the
query. `-per N` changes the default of `web.pagination.per` (20).

The scaffold pages its index (with `X-Total-Count` in JSON).

## Cache

`my cache fetch key ttl {script}` and the other commands of the
[cache](cache.md); the script runs in the action.

## Request

The `req` and `resp` commands come from tfast:

```tcl
req param $req id ?default?     ;# route, form or query
req query $req ?name?
req form $req ?name?
req files $req                  ;# uploads: dicts {name filename type data}
req json $req
req header $req accept
req cookies $req name ?default?
req get $req user               ;# values set by filters (req set)
resp cookie $resp name value -maxage S -httponly 1 -samesite Lax -path /
resp header $resp name value
```

And the controller methods:

| Method | |
|---|---|
| `my param req name ?default?` | `req param` |
| `my input req` | the form or the JSON, without `_method` |
| `my bind req ?-permit L? ?-model C? ?-into E?` | the model's fields, in their types (see [Forms and validation](forms.md)) |
| `my wants_json req` | does the client want JSON? |
| `my t key ?args?` | a translated message (see [Internationalization](i18n.md)) |
| `my service ?Name?` | the controller's service, or another one by name |
| `my mailer Name` | a mailer |
| `my domain` | the model class |
| `my action`, `my request`, `my base` | the current action, request and path |

## File uploads

```tcl
method save {req} {
  foreach f [req files $req] {
    if {[dict get $f name] eq "image" && [dict get $f filename] ne ""} {
      set type [dict get $f type]           ;# image/png...
      set data [dict get $f data]           ;# the bytes
      ...
    }
  }
}
```

The form needs `enctype="multipart/form-data"`. The body can be up to 64 MB;
validate the type and the size before saving. The shop example saves the
images in `./data/uploads/products` and serves them with `web.public.assets`.

## One instance per worker

Each worker has one instance of each controller, which handles one request at
a time. Instance variables last between requests: do not keep a user's data
in them.
