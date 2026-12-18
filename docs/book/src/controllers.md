# Controllers

Um controller é uma classe de `::controllers` declarada com `Controller`.
Todo método público (de nome com inicial minúscula) que recebe o request é uma
ação.

```tcl
namespace import ::trails::controllers::Controller

namespace eval ::controllers {
  oo::class create PostController {
    Controller {}

    # GET /post/hello e /post/hello/:id
    method hello {req} {
      my render -text "olá, [my param $req name visitante]"
    }
  }
}
```

## Rotas das ações

Cada ação responde em `/<path>/<ação>` e `/<path>/<ação>/:id`, só a `GET` (e
`HEAD`), a menos que `allowed-methods` diga outra coisa. Uma ação que muda
dados deve pedir `POST`: um `GET` pode vir de qualquer site, com o cookie do
usuário, e o `origin_check` só protege os outros métodos.

```tcl
Controller {
  allowed-methods {add post remove post search get,post webhook any}
}
```
 O path é o
nome do controller sem `Controller`, com a inicial minúscula (`PostController`:
`/post`; `BlogPostController`: `/blogPost`). O `IndexController` responde em
`/`, e a sua ação `index` em `/` mesmo.

A ação `index` de qualquer controller também responde no path dele
(`GET /post`).

## Opções

```tcl
Controller {
  scaffold true                        ;# ações de CRUD (abaixo)
  domain ::domain::Post                ;# padrão: o do service, senão ::domain::<Nome>
  service ::services::PostService      ;# padrão: ::services::<Nome>Service, se existir
  route-path /posts                    ;# padrão: /post
  route-prefix /admin                  ;# /admin/posts/...
  allowed-methods {hello get,post}     ;# métodos por ação (padrão: get; any para todos)
  permit {title body published}        ;# campos que o scaffold aceita de um formulário
  csrf false                           ;# sem token CSRF (APIs, webhooks)
  filters {* {auth enter *} save {audit leave post}}
  roles {* admin index {}}             ;# veja Autenticação
  inject {CommentService {mail PostMailer}}
  abstract true                        ;# só uma base: sem rotas
  websocket true                       ;# veja Websockets
}
```

## Scaffold

Com `scaffold true`, o controller ganha um CRUD em HTML e JSON, a partir do
model:

| Método e caminho | Ação | |
|---|---|---|
| `GET /post` | index | lista |
| `GET /post/create` | create | formulário |
| `POST /post` | save | cria; 303 para `/post/:id`, ou 201 em JSON |
| `GET /post/:id` | show | |
| `GET /post/:id/edit` | edit | formulário |
| `PUT, PATCH /post/:id` | update | |
| `DELETE /post/:id` | delete | |

Uma ação com o mesmo nome substitui a padrão. A resposta é JSON quando o
`Accept` pede JSON, ou quando o corpo é JSON. Erros de validação do service dão
422, com os erros no template (`errors`) ou no JSON. Um erro do banco vai para
o log; o cliente vê só "could not save" (em dev, a mensagem).

`save` e `update` nunca aceitam a chave vinda do formulário. Sem `permit`,
aceitam os demais campos do model; com `permit`, só os listados. Um model
com campos que o cliente não pode mudar (`roles`, `user_id`, `price`...)
precisa de `permit`. O gerador já escreve o `permit` com os campos dados.

## Filtros

Os métodos `enter {req}`, `leave {req resp}` e `recover {req err}` valem para
todas as ações:

- `enter` devolve o request (que pode ter mudado) ou uma resposta, que encerra
  ali;
- `leave` devolve a resposta;
- `recover` trata um erro da ação e devolve uma resposta.

```tcl
method enter {req} {
  if {[req header $req x-api-key] ne [config get api key]} {
    return [render -status 401 -text "chave inválida"]
  }
  req set $req started [clock milliseconds]
}

method leave {req resp} {
  resp header $resp x-time [expr {[clock milliseconds] - [req get $req started]}]
}
```

A opção `filters` dá filtros por ação, no lugar desses métodos:
`ação {proc quando métodos}`, com `*` para todas.

## Herança

Um controller pode herdar de outro: as opções, os filtros e os serviços
injetados se somam. Com `abstract true`, a base não tem rotas próprias.

```tcl
oo::class create ShopController {
  Controller {
    abstract true
    inject {CartService}
  }
  method enter {req} { ... }      ;# o token do carrinho, para todos
}

oo::class create AdminBase {
  superclass ShopController
  Controller {
    abstract true
    roles admin
  }
  method enter {req} {
    set req [next $req]           ;# o enter da base
    ...
  }
}

oo::class create AdminController {
  superclass AdminBase
  Controller { inject {OrderService} }   ;# tem cartService e orderService
  method index {req} { ... }
}
```

A ordem dos arquivos não importa: uma superclasse definida num arquivo que vem
depois é resolvida no carregamento.

## Respostas

```tcl
my render -text hello                       ;# e -html, -json, -status, -headers...
my render -model {name Ana}                 ;# views/<controller>/<ação>.html
my render -view list -model $ctx            ;# views/<controller>/list.html
my render -view /shared/list -model $ctx    ;# views/shared/list.html
my render -tpl-text {Oi {{name}}} -model {name Ana}
my render -json-entity $post                ;# e -json-entities $lista
my render -json-data $dict -tpl {id int title str}
my json {id 1 name Ana} {id int name str}   ;# o mesmo, mais curto
my redirect /post 303
my not_found
```

Também vale devolver um valor do tfast: `render ...`, `redirect ...`, ou uma
lista `{status corpo content-type}`.

Os templates recebem o model e mais `controller`, `action`, `base` (o path,
`/` no `IndexController`), `prefix` (o path sem a barra final, para montar
`{{prefix}}/{{item.id}}`) e `env`.

### view_context

Um método `view_context {req}` devolve um dict que vai para todos os templates
do controller (e das subclasses). Serve para o que o layout mostra em toda
página:

```tcl
method view_context {req} {
  dict create \
    user [req get $req user] \
    cart_count [$cartService count [req get $req cart]]
}
```

## Request

Os comandos `req` e `resp` são do tfast:

```tcl
req param $req id ?padrão?      ;# rota, formulário ou query
req query $req ?nome?
req form $req ?nome?
req files $req                  ;# uploads: dicts {name filename type data}
req json $req
req header $req accept
req cookies $req nome ?padrão?
req get $req user               ;# valores postos por filtros (req set)
resp cookie $resp nome valor -maxage S -httponly 1 -samesite Lax -path /
resp header $resp nome valor
```

E os métodos do controller:

| Método | |
|---|---|
| `my param req nome ?padrão?` | `req param` |
| `my input req` | o formulário ou o JSON, sem `_method` |
| `my wants_json req` | o cliente quer JSON? |
| `my service ?Nome?` | o service do controller, ou outro pelo nome |
| `my mailer Nome` | um mailer |
| `my domain` | a classe do model |
| `my action`, `my request`, `my base` | a ação, o request e o path atuais |

## Upload de arquivos

```tcl
method save {req} {
  foreach f [req files $req] {
    if {[dict get $f name] eq "image" && [dict get $f filename] ne ""} {
      set type [dict get $f type]           ;# image/png...
      set data [dict get $f data]           ;# os bytes
      ...
    }
  }
}
```

O formulário precisa de `enctype="multipart/form-data"`. O corpo pode ter até
64 MB; valide o tipo e o tamanho antes de gravar. O exemplo da loja grava as
imagens em `./data/uploads/products` e as serve com `web.public.assets`.

## Uma instância por worker

Cada worker tem uma instância de cada controller, que atende uma requisição
por vez. Variáveis da instância duram entre requisições: não guarde nelas
dados de um usuário.
