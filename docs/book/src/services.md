# Services

A service holds the business logic of a model: validation, rules and
operations that touch more than one table. It lives in `app/services/`, in the
`::services` namespace.

```tcl
namespace import ::trails::services::Service

namespace eval ::services {
  oo::class create ProductService {
    Service {
      domain ::domain::Product     ;# default: ::domain::<Name> from <Name>Service
    }

    # on top of the model rules (validate of the ActiveRecord)
    method validate {p} {
      if {[$p prop active] && [$p prop image] eq ""} {
        ::trails::services::invalid {image "um produto ativo precisa de imagem"}
      }
    }

    # the products shown in the shop
    method visible {} {
      my list {active = 1} {} -orderby {name}
    }
  }
}
```

## Methods

| Method | |
|---|---|
| `list ?where? ?params? ?options?` | `find_all` of the model |
| `get id` | by key, or `""` |
| `find`, `count`, `exists` | those of the model |
| `build values` | a new, unsaved entity with the fields in `values` (which may have other keys, like a form), in the model's types |
| `create values` | `build`, `check` and `save`; returns the entity |
| `update id values` | changes the fields, `check` and saves; `""` if it does not exist |
| `delete id` | 1, or 0 if it does not exist |
| `save entity` | `check` and `save` |
| `check entity` | the model rules (the types and `validate` of the `ActiveRecord`) and then `validate`; the errors of all of them together |
| `validate entity` | empty by default; raise `invalid` to reject |
| `with_transaction`, `with_new_transaction` | those of the model |
| `domain` | the model class |

## Validation

Field rules live in the model (see [Forms and
validation](forms.md)); the `validate` method is for the rest.
`::trails::services::invalid {field message ...}` raises an error with the
code `TRAILS VALIDATION` (also inside `with_transaction`, which is rolled
back). Scaffold controllers answer 422 with the errors (`errors` in the
template, or in the JSON). In your own controller:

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

## One instance per interpreter

Each worker has one instance of each service, created on first use. The
`ProductController` controller gets the `ProductService` in the
`productService` variable and in `[my service]`. Other services come by
[injection](dependency-injection.md):

```tcl
oo::class create OrderService {
  Service {
    domain ::domain::Order
    inject {CartService}           ;# variable cartService
  }
  method place {token user_id info} {
    set items [$cartService items $token]
    ...
  }
}
```

Since the instance is shared between the requests of the worker, do not keep
per-request data in it.

## Inheritance

A service can inherit from another service, or from a common class of the
application: the superclass is kept, and `inject` adds up. The same holds for
jobs and mailers.

```tcl
oo::class create BaseService {
  Service { inject {AuditService} }
  method log {msg} { $auditService record $msg }
}
oo::class create OrderService {
  superclass BaseService
  Service { domain ::domain::Order inject {CartService} }   ;# auditService and cartService
}
```

## Services without a model

A service does not need a model: without `domain` and without
`::domain::<Name>`, the CRUD methods raise an error, and your own methods work
as usual.

```tcl
oo::class create PaymentService {
  Service {}
  method charge {order_id} { ... }
}
```
