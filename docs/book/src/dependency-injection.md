# Dependency injection

Controllers, services, mailers and jobs ask for the objects they need with the
`inject` option. Each one becomes an instance variable.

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

- An item is a class name, or `{variable Class}`.
- The default variable is the name with a lowercase first letter.
- A name without `::` is looked up in `::services`, `::mailers` and then in
  `::`. A name with `::` is used as is.

## Instances

`::trails::di::get Name` returns the single instance of that class in the
interpreter (each worker has its own), created on first request. The
dependencies of the instance are injected before it is used; cycles (`A`
injects `B`, which injects `A`) work, because the instance is registered
before it gets its own.

```tcl
set orders [::trails::di::get OrderService]
$orders place ...
```

In a controller, `my service Name` and `my mailer Name` do the same.

## Conventions that still apply

The `PostController` controller already gets `PostService` (if it exists) in
the `postService` variable, without `inject`. The `service` option replaces the
conventional service.

## Inheritance

The `inject` of a class adds up with that of its superclasses: a base that
injects `CartService` and a subclass that injects `OrderService` have both
variables, and the base methods see theirs.

```tcl
oo::class create ShopController {
  Controller { abstract true; inject {CartService} }
}
oo::class create CartController {
  superclass ShopController
  Controller {}
  method index {req} { $cartService items ... }   ;# inherited
}
```

## In tests

The instances are the same as the controllers': a test can call the service
directly.

```tcl
test cart_total {} -body {
  set cart [::trails::di::get CartService]
  $cart add tok1 $product_id 2
  $cart total [$cart items tok1]
} -result 9980
```
