# Services

Um service guarda a lógica de negócio de um model: validação, regras e
operações que tocam mais de uma tabela. Fica em `app/services/`, no namespace
`::services`.

```tcl
namespace import ::trails::services::Service

namespace eval ::services {
  oo::class create ProductService {
    Service {
      domain ::domain::Product     ;# padrão: ::domain::<Nome> de <Nome>Service
    }

    method validate {p} {
      set errors {}
      if {[string trim [$p prop name]] eq ""} {
        dict set errors name "o nome é obrigatório"
      }
      if {![string is integer -strict [$p prop price_cents]] || [$p prop price_cents] < 0} {
        dict set errors price "preço inválido"
      }
      if {[dict size $errors]} {
        ::trails::services::invalid $errors
      }
    }

    # os produtos que aparecem na loja
    method visible {} {
      my list {active = 1} {} -orderby {name}
    }
  }
}
```

## Métodos

| Método | |
|---|---|
| `list ?where? ?params? ?opções?` | `find_all` do model |
| `get id` | pela chave, ou `""` |
| `find`, `count`, `exists` | os do model |
| `build valores` | uma entidade nova, não gravada, com os campos de `valores` (que pode ter outras chaves, como um formulário) |
| `create valores` | `build`, `validate` e `save`; devolve a entidade |
| `update id valores` | muda os campos, valida e grava; `""` se não existe |
| `delete id` | 1, ou 0 se não existe |
| `save entidade` | `validate` e `save` |
| `validate entidade` | vazio por padrão; levante `invalid` para recusar |
| `with_transaction`, `with_new_transaction` | os do model |
| `domain` | a classe do model |

## Validação

`::trails::services::invalid {campo mensagem ...}` levanta um erro com o
código `TRAILS VALIDATION` (também dentro de `with_transaction`, que é
desfeita). Os controllers de scaffold respondem 422 com os
erros (`errors` no template, ou no JSON). Num controller próprio:

```tcl
method save {req} {
  try {
    set p [$productService create [my input $req]]
  } trap {TRAILS VALIDATION} {err opts} {
    set errors [lindex [dict get $opts -errorcode] 2]
    return [my render -view form -model [dict create errors $errors] -status 422]
  }
  my redirect /admin/products 303
}
```

## Uma instância por interpretador

Cada worker tem uma instância de cada service, criada no primeiro uso. O
controller `ProductController` recebe o `ProductService` na variável
`productService` e em `[my service]`. Outros services chegam por
[injeção](injecao.md):

```tcl
oo::class create OrderService {
  Service {
    domain ::domain::Order
    inject {CartService}           ;# variável cartService
  }
  method place {token user_id info} {
    set items [$cartService items $token]
    ...
  }
}
```

Como a instância é compartilhada entre requisições do worker, não guarde
nela dados de uma requisição.

## Herança

Um service pode herdar de outro service, ou de uma classe comum da
aplicação: a superclasse é mantida, e o `inject` se soma. O mesmo vale para
jobs e mailers.

```tcl
oo::class create BaseService {
  Service { inject {AuditService} }
  method log {msg} { $auditService record $msg }
}
oo::class create OrderService {
  superclass BaseService
  Service { domain ::domain::Order inject {CartService} }   ;# auditService e cartService
}
```

## Services sem model

Um service não precisa de model: sem `domain` e sem `::domain::<Nome>`, os
métodos de CRUD dão erro, e os seus métodos funcionam normalmente.

```tcl
oo::class create PaymentService {
  Service {}
  method charge {order_id} { ... }
}
```
