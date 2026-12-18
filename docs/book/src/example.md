# Example: a shop

[trails-app](https://github.com/mobilemindtech/trails-app) is a small online
shop, made to show Trails in a real case: customer accounts, an admin with a
second factor, products with images, cart, checkout, mails, jobs, messages in
Portuguese and the plugins console, observability and ai.

```sh
git clone https://github.com/mobilemindtech/trails-app.git && cd trails-app
# the dependencies in .tcl/ (see Getting started), then:
ADMIN_EMAIL=admin@loja.com ADMIN_PASSWORD=admin-12345 ./app.tcl dev
```

## What it uses from each part

| Part | Files | Features |
|---|---|---|
| Storefront | `IndexController`, `views/index/` | templates with layout, `view_context` |
| Cart | `CartController`, `CartService` | cart cookie in `enter`/`leave`, injection |
| Accounts | `AccountController` | `create_user`, `start_session`, roles per action, `validation::check` |
| Checkout | `CheckoutController`, `OrderService` | rules of the `Order` model, transaction with stock decrement, mail through a job |
| Admin | `AdminBase`, `AdminController` | `admin` role, mandatory 2FA, HTML in Tcl |
| Products | `AdminProductController`, `ProductService` | scaffold, `my bind`, rules in the model, multipart upload, `_method` |
| Orders | `AdminOrderController` | status change, shipping mail |
| Mails | `app/mailers/`, `views/mailers/` | mailers with HTML and text |
| Jobs | `app/jobs/CleanCarts.tcl` | periodic job |
| API | `app/handlers/api.tcl` | nested routes in the YAML, CORS, rate limit |
| Startup | `app/bootstrap.tcl` | `boot`, `start`, `stop` hooks |
| Messages | `app/i18n/pt-BR.yaml` | validation messages in Portuguese, `pt-BR` locale and time zone |
| Plugins | `app/conf/application.yaml` | console, observability, ai |

## Some excerpts

### A base controller

All controllers of the shop inherit from `ShopController`, which takes care
of the anonymous cart and gives the layout the user and the number of items:

```tcl
oo::class create ShopController {
  Controller {
    abstract true
    inject {CartService}
  }

  method enter {req} {
    set token [req cookies $req cart ""]
    if {![regexp {^[A-Za-z0-9_-]{16,64}$} $token]} {
      set token [::trails::auth::crypto::random_token 18]
      set req [req set $req new_cart 1]
    }
    req set $req cart $token
  }

  method leave {req resp} {
    if {[req get $req new_cart] ne ""} {
      set resp [resp cookie $resp cart [req get $req cart] -maxage [expr {30 * 86400}] \
                  -httponly 1 -samesite Lax -path /]
    }
    return $resp
  }

  method view_context {req} {
    dict create user [req get $req user] \
      is_admin [expr {"admin" in [req get $req roles]}] \
      cart_count [$cartService count [req get $req cart]]
  }
}
```

### The order

`OrderService::place` validates the data, and in a transaction stores the
order, decrements the stock with a conditional update (which fails if another
customer bought the last item in the meantime) and empties the cart. The mail
goes out through a job, after the commit:

```tcl
::domain::Order with_transaction {
  set order [::domain::Order new user_id $user_id status pending ...]
  $order save
  foreach it $items {
    if {[$::tcldb::ds exec {update product set stock_ = stock_ - :q
                            where id_ = :p and stock_ >= :q and active_ = 1} \
           [dict create q [dict get $it quantity] p [dict get $it product_id]]] != 1} {
      throw [list TRAILS VALIDATION [dict create cart "sem estoque"]] "sem estoque"
    }
    ...
  }
  $cartService clear $token
}
::trails::mail::later OrderMailer confirmation $id
```

The catalog has 12 products per page (`paginate`), kept in the
[cache](cache.md) for a minute, with a version in the key that the admin
increments when it saves a product. The layout links the CSS with
`{{"css/main.css"|asset}}`. The login page links to `/password/forgot`, the
sign up sends the link to confirm the e-mail (`CONFIRM_EMAIL=true` to require
it), and five wrong passwords lock a login for fifteen minutes.

After the order, the page of the order says "Pedido recebido!" once: a
[flash](sessions.md#flash) (`my flash placed 1`). The errors of the cart and
the "Produto salvo" of the admin are flashes too, shown by the layout
(`flash.notice`, `flash.alert`); the session is in memory, or in Redis with
`SESSION_STORE=redis`.

### Admin with a second factor

```tcl
oo::class create AdminBase {
  superclass ShopController
  Controller { abstract true; roles admin }

  method enter {req} {
    set req [next $req]
    set user [::trails::auth::current_user $req]
    if {$user eq ""} { return $req }
    set totp [$user prop totp_secret]
    $user destroy
    if {$totp eq ""} {
      return [redirect /account/security?required=1 303]
    }
    return $req
  }
}
```

### API

```yaml
web:
  middlewares:
    - {path: /api, use: "cors origin *"}
    - {path: /api, use: "rate_limit limit 120 per 60"}
  routes:
    - path: /api
      routes:
        - {path: /products, handler: ::api::products}
        - {path: '/products/:id([0-9]+)', handler: ::api::product}
```

### Messages in Portuguese

The site is in Portuguese: the default locale is `pt-BR`, and the dates are
shown in São Paulo time. The validation messages are in
`app/i18n/pt-BR.yaml` (they used to be in `application.yaml`); see
[Internationalization](i18n.md).

```yaml
i18n:
  default: pt-BR
  locales: [pt-BR]
  timezone: America/Sao_Paulo
```

```yaml
# app/i18n/pt-BR.yaml
validation:
    required: "informe {label}"
    email: "{label} inválido"
    max_length: "{label} deve ter no máximo {0} caracteres"
    ...
```

### Plugins

The shop enables three [plugins](plugins.md) of Trails:

```yaml
plugins:
  # Tcl in the server at /console: admins with the second factor
  console:
    enabled: ${CONSOLE:-dev}
    setup: /account/security
  # /metrics (Prometheus: METRICS_TOKEN), /health, /ready and /observability (admins)
  observability:
    metrics_token: ${METRICS_TOKEN}
    slow_ms: 500
  # Claude (ANTHROPIC_API_KEY): "ask the AI" in the console
  ai:
    effort: low
```

- [console](console.md): `/console` is on in dev; `CONSOLE=true` turns it on
  in other environments. Only admins with the second factor get in; an admin
  without it is sent to `/account/security` to turn it on.
- [observability](observability.md): `/metrics` for a Prometheus with
  `METRICS_TOKEN`, `/health` and `/ready` for the probes, a warning in the
  log for requests slower than 500 ms, and the `/observability` page for
  admins.
- [ai](ai.md): with `ANTHROPIC_API_KEY`, the console has "ask the AI", which
  writes Tcl with the models of the shop; `effort: low` keeps the answers
  fast.

## Tests

`tests/unit/shop.test` tests the services (money, cart, order, stock and
rollback); `tests/flows/shop.test` goes through the flows with requests
(storefront, cart, sign-up, checkout, admin with 2FA, API);
`tests/flows/plugins.test` tests the plugins (`/health` and `/ready`, the
`/observability` page only for admins, the shop's requests in `/metrics`, the
console off in the tests).

```sh
./app.tcl test
```
