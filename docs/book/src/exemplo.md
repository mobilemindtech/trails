# Exemplo: uma loja

O [trails-app](https://github.com/mobilemindtech/trails-app) é uma loja
virtual pequena, feita para mostrar o Trails num caso real: contas de
clientes, admin com segundo fator, produtos com imagem, carrinho, checkout,
e-mails e jobs.

```sh
git clone https://github.com/mobilemindtech/trails-app.git && cd trails-app
# as dependências em .tcl/ (veja Primeiros passos), depois:
ADMIN_EMAIL=admin@loja.com ADMIN_PASSWORD=admin-12345 ./app.tcl dev
```

## O que usa de cada parte

| Parte | Arquivos | Recursos |
|---|---|---|
| Vitrine | `IndexController`, `views/index/` | templates com layout, `view_context` |
| Carrinho | `CartController`, `CartService` | cookie do carrinho em `enter`/`leave`, injeção |
| Contas | `AccountController` | `create_user`, `start_session`, papéis por ação |
| Checkout | `CheckoutController`, `OrderService` | transação com baixa de estoque, e-mail por job |
| Admin | `AdminBase`, `AdminController` | papel `admin`, 2FA obrigatório, HTML em Tcl |
| Produtos | `AdminProductController`, `ProductService` | scaffold, upload multipart, `_method` |
| Pedidos | `AdminOrderController` | mudança de status, e-mail de envio |
| E-mails | `app/mailers/`, `views/mailers/` | mailers com HTML e texto |
| Jobs | `app/jobs/CleanCarts.tcl` | job periódico |
| API | `app/handlers/api.tcl` | rotas aninhadas no YAML, CORS, rate limit |
| Início | `app/bootstrap.tcl` | hooks `boot`, `start`, `stop` |

## Alguns trechos

### Um controller base

Todos os controllers da loja herdam de `ShopController`, que cuida do
carrinho anônimo e dá ao layout o usuário e o número de itens:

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

### O pedido

`OrderService::place` valida os dados, e numa transação grava o pedido,
baixa o estoque com uma atualização condicional (que falha se outro cliente
comprou o último item no meio do caminho) e esvazia o carrinho. O e-mail sai
por um job, depois do commit:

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

### Admin com segundo fator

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

## Testes

`tests/unit/shop.test` testa os services (dinheiro, carrinho, pedido, estoque
e rollback); `tests/flows/shop.test` percorre os fluxos por requisições
(vitrine, carrinho, cadastro, checkout, admin com 2FA, API).

```sh
./app.tcl test
```
