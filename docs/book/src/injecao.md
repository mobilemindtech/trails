# Injeção de dependências

Controllers, services, mailers e jobs pedem os objetos de que precisam com a
opção `inject`. Cada um vira uma variável da instância.

```tcl
oo::class create CheckoutController {
  Controller {
    inject {OrderService CartService {mail OrderMailer}}
  }
  method place {req} {
    set id [$orderService place ...]       ;# OrderService -> orderService
    $mail confirmation $id                 ;# {mail OrderMailer} -> mail
  }
}
```

- Um item é o nome de uma classe, ou `{variável Classe}`.
- A variável padrão é o nome com a inicial minúscula.
- Um nome sem `::` é procurado em `::services`, `::mailers` e depois em `::`.
  Um nome com `::` é usado como está.

## Instâncias

`::trails::di::get Nome` devolve a instância única daquela classe no
interpretador (cada worker tem o seu), criada no primeiro pedido. As
dependências da instância são injetadas antes de ela ser usada; ciclos
(`A` injeta `B`, que injeta `A`) funcionam, porque a instância fica
registrada antes de receber as suas.

```tcl
set orders [::trails::di::get OrderService]
$orders place ...
```

Num controller, `my service Nome` e `my mailer Nome` fazem o mesmo.

## Convenções que continuam valendo

O controller `PostController` já recebe `PostService` (se existir) na variável
`postService`, sem `inject`. A opção `service` troca o service da convenção.

## Herança

O `inject` de uma classe se soma ao das superclasses: uma base que injeta
`CartService` e uma subclasse que injeta `OrderService` têm as duas variáveis,
e os métodos da base veem a sua.

```tcl
oo::class create ShopController {
  Controller { abstract true; inject {CartService} }
}
oo::class create CartController {
  superclass ShopController
  Controller {}
  method index {req} { $cartService items ... }   ;# herdado
}
```

## Nos testes

As instâncias são as mesmas dos controllers: um teste pode chamar o service
direto.

```tcl
test cart_total {} -body {
  set cart [::trails::di::get CartService]
  $cart add tok1 $product_id 2
  $cart total [$cart items tok1]
} -result 9980
```
