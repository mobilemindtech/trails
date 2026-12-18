# Rotas e middlewares

As rotas vêm de três lugares:

1. os **controllers**: cada ação tem a sua rota, a partir dos nomes
   (veja [Controllers](controllers.md));
2. a seção **`web.routes`** do `application.yaml`, para procs ou ações
   em caminhos fora da convenção;
3. o **login e o logout** de [auth](auth.md).

`./app.tcl routes` lista todas, com os métodos, a ação e os papéis exigidos:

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
      handler: ::status                 # uma proc {req}
    - path: /about
      handler: Page.about               # ::controllers::PageController, ação about
    - path: /hook
      methods: post,put                 # padrão: get
      handler: ::hooks::receive
```

| Chave | |
|---|---|
| `path` | o caminho, abaixo do caminho do item de cima |
| `methods` | `get`, `post`, `put`, `patch`, `delete`, `head`, `options`, ou vários com vírgula |
| `handler` | `Controller.ação`, ou uma proc que recebe o request |
| `enter` | procs `{req}` chamadas antes: devolvem o request ou uma resposta |
| `leave` | procs `{req resp}` chamadas depois: devolvem a resposta |
| `roles` | `admin,staff`; `*` é qualquer usuário logado |
| `websocket` | `true`: o handler é uma proc `{event sock data}` |
| `routes` | rotas abaixo deste caminho |

Um handler é uma proc do tfast: recebe o request e devolve uma resposta
(`render`, `redirect`...) ou um valor simples.

```tcl
# app/handlers/status.tcl
proc ::status {req} {
  render -json [::sjson::encode dict [dict create ok 1 time [clock seconds]] -tpl {ok bool time int}]
}
```

### Rotas aninhadas

Um item com `routes` passa o seu caminho, os `enter`, os `leave` e os `roles`
aos de dentro. Um item pode ter `routes` e um `handler` ao mesmo tempo.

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
            - {path: /stats, handler: ::api::stats}     # /api/admin/stats: ::api::auth e admin
```

### Parâmetros

`:nome` pega um segmento; `:nome(regex)` restringe o segmento. No handler,
`req param $req nome` lê o valor (também lê o formulário e a query).

## Middlewares

Middlewares do tfast valem para todas as rotas, ou para um caminho e o que
estiver abaixo dele:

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
| `request_id ?header NOME?` | um id por request (o que veio do cliente, se for curto), em `ctx request_id` e na resposta |
| `security_headers ?frame F? ?referrer P? ?hsts S? ?csp P? ?coop P? ?nosniff B?` | cabeçalhos de segurança, em respostas que não os definem |
| `origin_check ?origins LISTA?` | 403 para POST, PUT, PATCH, DELETE e websockets vindos de outro site |
| `cors ?origin LISTA? ?methods M? ?headers H? ?expose H? ?credentials B? ?max-age S?` | CORS, com resposta ao preflight |
| `rate_limit ?limit N? ?per S? ?key CMD? ?name N?` | no máximo N requisições por período e cliente (429), contadas entre todos os workers |
| `body_limit MAX` | 413 acima de MAX bytes |
| `json_body ?required B? ?max BYTES?` | lê o JSON em `ctx json` (400 se inválido) |
| `form_body ?max BYTES?` | lê o formulário e os arquivos |
| `basic_auth ?users D? ?check CMD? ?realm R?` | autenticação HTTP Basic |
| `bearer_auth ?tokens D? ?check CMD? ?realm R?` | `Authorization: Bearer` |
| `etag` | ETag fraco e 304 para `If-None-Match` |
| `csrf ...` | token nos formulários; o Trails já o liga (veja [Autenticação](auth.md#csrf)) |

A lista completa e as opções estão no README do
[tfast](https://github.com/mobilemindtech/tfast).

## Arquivos públicos

```yaml
web:
  public:
    assets: [./app/assets, ./data/uploads]
    extensions: .css,.js,.png,.jpg,.svg,.ico,.woff2   # padrão: '*'
```

Um arquivo `./app/assets/css/main.css` é servido em `/public/css/main.css`.
Com mais de uma pasta, cada caminho é procurado em ordem.

## Formulários e métodos

Formulários HTML só mandam `GET` e `POST`. Um `POST` com o campo
`_method` (`PUT`, `PATCH` ou `DELETE`), ou com o cabeçalho
`X-HTTP-Method-Override`, é tratado como esse método. Isso vale também para
formulários `multipart/form-data`, os de upload:

```html
<form method="post" action="/admin/products/{{p.id}}" enctype="multipart/form-data">
  <input type="hidden" name="_method" value="PUT">
  <input type="file" name="image">
</form>
```

## Páginas de erro

```yaml
web:
  template:
    errors:
      - {status: 404, template: 404.html}
      - {status: 500, template: 500.html}
      - {status: '*', template: error.html}     # os demais erros
```

As páginas respondem a quem pede HTML, quando a resposta ainda não é HTML. O
template recebe `status`, `message` (o texto do status), `path` e `env`; em
dev, também `error`, o erro com a pilha.
