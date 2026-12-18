# Routes and middlewares

Routes come from four places:

1. the **controllers**: each action has its route, derived from the names
   (see [Controllers](controllers.md));
2. the **`web.routes`** section of `application.yaml`, for procs or actions
   on paths outside the convention;
3. the **login and logout** of [auth](auth.md);
4. the [plugins](plugins.md) in use, after those of the application.

`./app.tcl routes` lists them all, with the methods, the action and the
required roles:

```
GET            /                            IndexController.index
POST           /cart/add/:id                CartController.add
GET            /checkout                    CheckoutController.index  roles: *
GET            /admin/products              AdminProductController.index  roles: admin
GET            /api/products/:id([0-9]+)    ::api::product
```

## web.routes

```yaml
web:
  routes:
    - path: /status
      handler: ::status                 # a proc {req}
    - path: /about
      handler: Page.about               # ::controllers::PageController, action about
    - path: /hook
      methods: post,put                 # default: get
      handler: ::hooks::receive
```

| Key | |
|---|---|
| `path` | the path, below the path of the item above |
| `methods` | `get`, `post`, `put`, `patch`, `delete`, `head`, `options`, or several separated by commas |
| `handler` | `Controller.action`, or a proc that receives the request |
| `enter` | `{req}` procs called before: they return the request or a response |
| `leave` | `{req resp}` procs called after: they return the response |
| `roles` | `admin,staff`; `*` is any logged-in user |
| `websocket` | `true`: the handler is a proc `{event sock data}` |
| `routes` | routes below this path |

A handler is a tfast proc: it receives the request and returns a response
(`render`, `redirect`...) or a plain value.

```tcl
# app/handlers/status.tcl
proc ::status {req} {
  render -json [::sjson::encode dict [dict create ok 1 time [clock seconds]] -tpl {ok bool time int}]
}
```

### Nested routes

An item with `routes` passes its path, its `enter`, its `leave` and its
`roles` to the ones inside. An item can have `routes` and a `handler` at the
same time.

```yaml
web:
  routes:
    - path: /api
      enter: [::api::auth]
      routes:
        - path: /products
          handler: ::api::products
        - path: /products/:id([0-9]+)
          handler: ::api::product
        - path: /admin
          roles: admin
          routes:
            - {path: /stats, handler: ::api::stats}     # /api/admin/stats: ::api::auth and admin
```

### Parameters

`:name` captures a segment; `:name(regex)` restricts the segment. In the
handler, `req param $req name` reads the value (it also reads the form and
the query).

## Middlewares

tfast middlewares apply to all routes, or to a path and everything below it:

```yaml
web:
  middlewares:
    - request_id
    - security_headers
    - origin_check
    - etag
    - {path: /api, use: "cors origin https://app.example.com"}
    - {path: /api, use: "rate_limit limit 100 per 60"}
```

| Middleware | |
|---|---|
| `request_id ?header NAME?` | an id per request (the one sent by the client, if short), in `ctx request_id` and in the response |
| `security_headers ?frame F? ?referrer P? ?hsts S? ?csp P? ?coop P? ?nosniff B?` | security headers, on responses that do not set them |
| `origin_check ?origins LIST?` | 403 for POST, PUT, PATCH, DELETE and websockets coming from another site |
| `cors ?origin LIST? ?methods M? ?headers H? ?expose H? ?credentials B? ?max-age S?` | CORS, with an answer to the preflight |
| `rate_limit ?limit N? ?per S? ?key CMD? ?name N?` | at most N requests per period and client (429), counted across all workers |
| `body_limit MAX` | 413 above MAX bytes |
| `json_body ?required B? ?max BYTES?` | reads the JSON into `ctx json` (400 if invalid) |
| `form_body ?max BYTES?` | reads the form and the files |
| `basic_auth ?users D? ?check CMD? ?realm R?` | HTTP Basic authentication |
| `bearer_auth ?tokens D? ?check CMD? ?realm R?` | `Authorization: Bearer` |
| `etag` | weak ETag and 304 for `If-None-Match` |
| `csrf ...` | a token in the forms; Trails already turns it on (see [Authentication](auth.md#csrf)) |

The full list and the options are in the README of
[tfast](https://github.com/mobilemindtech/tfast).

## Public files

```yaml
web:
  public:
    assets: [./app/assets, ./data/uploads]
    extensions: .css,.js,.png,.jpg,.svg,.ico,.woff2   # default: '*'
```

A file `./app/assets/css/main.css` is served at `/public/css/main.css`.
With more than one folder, each path is looked up in order. The `app/assets`
folders of the plugins come after those of the application.

## Forms and methods

HTML forms only send `GET` and `POST`. A `POST` with the `_method` field
(`PUT`, `PATCH` or `DELETE`), or with the `X-HTTP-Method-Override` header, is
treated as that method. This also applies to `multipart/form-data` forms,
the upload ones:

```html
<form method="post" action="/admin/products/{{p.id}}" enctype="multipart/form-data">
  <input type="hidden" name="_method" value="PUT">
  <input type="file" name="image">
</form>
```

## Error pages

```yaml
web:
  template:
    errors:
      - {status: 404, template: 404.html}
      - {status: 500, template: 500.html}
      - {status: '*', template: error.html}     # the other errors
```

The pages answer clients that ask for HTML, when the response is not HTML
yet. The template receives `status`, `message` (the status text), `path` and
`env`; in dev, also `error`, the error with its stack trace.
