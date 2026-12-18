# Models and migrations

Models are [tcldb](https://github.com/mobilemindtech/tcldb) classes declared
with `ActiveRecord`, in `::domain`:

```tcl
namespace import ::trails::domain::ActiveRecord

namespace eval ::domain {
  oo::class create Product {
    ActiveRecord {
      table_name product
      fields {
        id          {{id_ int key}         {json id int}}
        name        {{name_ string}        {json name str}}
        price_cents {{price_cents_ int}    {json price_cents int}}
        active      {{active_ bool}        {json active bool}}
        category_id {{category_id_ int}}
      }
      belongs_to {
        category {class Category fk category_id}
      }
    }
  }
}
```

Each field is `name {{column type ?key?} ?{json NAME type}?}`. The name is
the one used in Tcl and in queries; the column is the table's. Fields without
the `json` part are left out of the JSON (a password, for example).

Types: `string`, `int`, `double`, `bool`, `date`, `datetime`. `bool` fields
received as `true`/`false` (from a JSON or a checkbox) are stored as
`1`/`0`.

## Usage

```tcl
set p [::domain::Product new name Caneca price_cents 4990 active 1]
$p save                       ;# insert (and fills in the id) or update
$p prop name "Caneca Tcl"
$p save
$p delete
$p destroy                    ;# the Tcl object; does not delete from the database

::domain::Product get 1                                  ;# by key, or ""
::domain::Product find {name = :n} {n Caneca}            ;# the first one, or ""
::domain::Product find_all {active = 1} {} -orderby {name} -limit 20 -offset 40
::domain::Product find_all {price_cents < :max} {max 5000} -fetch {category}
::domain::Product count {active = 1}
::domain::Product exists {name = :n} {n Caneca}
```

Conditions use the field names, translated to the columns. Parameters are
`:name`, bound by tdbc: never build SQL with values from the user.

| Option | |
|---|---|
| `-orderby {field ?desc? ...}` | order |
| `-limit n`, `-offset n` | a part of the list (see `paginate`) |
| `-fetch {relation ...}` | loads relations in the same SELECT |
| `-cols {field ...}` | only these fields |
| `-list {param}` | a list parameter, in `IN (:param)` |
| `-exists {relation ?cond?}`, `-not_exists` | subqueries |

The returned objects belong to the caller: call `destroy` when done, or use
`::trails::domain::to_dicts $list true`, which converts and destroys them.

## Relations

```tcl
oo::class create Order {
  ActiveRecord {
    table_name orders
    fields { ... }
    belongs_to { customer {class Customer fk customer_id} }   ;# the key is here
    has_one    { invoice {class Invoice fk order_id} }        ;# the key is there
    has_many   { items {class OrderItem fk order_id} }        ;# many, the key is there
  }
}
oo::class create Post {
  ActiveRecord {
    ...
    many_to_many { tags {class Tag through post_tag fk post_id other_fk tag_id} }
  }
}
```

```tcl
$order related customer                   ;# an entity, or ""
$order related items                      ;# a list (by the key of OrderItem)
$order related items -orderby {price desc}
::domain::Order find_all {status = :s} {s paid} -fetch {customer items items.product}

$post link_many tags $tag1 $tag2          ;# entities or keys; the ones linked already are kept
$post unlink_many tags $tag1
$post set_many tags [list $t2 $t3]        ;# just these
```

`-fetch` loads a `belongs_to`/`has_one` in the same SELECT, and each
`has_many`/`many_to_many` with one more query for all the entities found
(`... where order_id in (...)`): no query per entity, and `-limit` counts
orders, not items. The entities of `related` stay in the entity (destroyed
with it); `clear_related ?name?` reads them again next time.

Conditions can use the fields of a `belongs_to`/`has_one`
(`customer.name = :n`, a join), and `-exists {items {price > 100}}` asks for
entities with items like that. `many_to_many` cannot be in conditions. The
items of a `has_many` are written by themselves: set their key
(`order_id`) and save them.

## Pages

```tcl
set r [::domain::Product paginate $page 20 {active = 1} {} -orderby {name}]
dict get $r items      ;# the entities of the page (destroy them)
dict get $r total      ;# all of them: 137
dict get $r pages      ;# 7
dict get $r page       ;# the page, between 1 and pages
```

A page beyond the last gives the last one; `per` goes up to 1000. In a
controller, [`my paginate`](controllers.md#pagination) also reads the page
of the URL and makes the links.

## Transactions

```tcl
::domain::Order with_transaction {
  set o [::domain::Order new ...]
  $o save
  foreach it $items { ... }
}
```

The body runs in the caller's scope. An error rolls everything back; a
transaction inside another joins it. `with_new_transaction` opens another
connection, independent of the outer one.

These roll the transaction back: `error`, `throw`,
`::trails::services::invalid` or `return -code error` coming from a proc
called in the body. A plain `return` only leaves the body, and the
transaction commits; the code after `with_transaction` goes on.

## Plain SQL

The default DataSource is `$::tcldb::ds`:

```tcl
$::tcldb::ds exec {update product set stock_ = stock_ - :q where id_ = :id and stock_ >= :q} \
  [dict create q 2 id 7]                                    ;# affected rows
$::tcldb::ds select {select id_, name_ from product}       ;# list of lists
$::tcldb::ds select_one {select count(*) from product}     ;# the first row
$::tcldb::ds select_dicts {select * from product where id_ in (:ids)} {ids {1 2 3}} -list ids
```

## JSON

```tcl
$p to_json_string                           ;# {"id":1,"name":"Caneca",...}
::trails::domain::to_json $p                ;# the same
::trails::domain::list_to_json $list        ;# an array
my render -json-entity $p                   ;# in a controller
```

Helpers in `::trails::domain`: `fields cls`, `key cls`, `to_dict e`,
`to_dicts list ?destroy?`, `bind cls dict ?-permit L? ?-checkboxes B?` (the
model's fields, in their types; see [Forms and validation](forms.md)) and
`pick cls dict` (only the fields, with booleans normalized).

The `validate` key of `ActiveRecord` gives the rules of the fields:

```tcl
ActiveRecord {
  table_name person
  fields { ... }
  validate {
    name  {required {max_length 120}}
    email {required email {unique -nocase}}
  }
}
```

## Migrations

Files `app/migrations/NNN_description.sql`, applied in numeric order. The
applied ones are kept in the `tcldb_migrations` table:

```sql
-- app/migrations/002_create_product.sql
create table product (
  id_ integer primary key autoincrement,
  name_ varchar(200) not null,
  price_cents_ integer not null,
  active_ boolean not null default 1
);
create index product_active on product (active_);
```

```sh
./app.tcl migrate              # the current environment (dev)
./app.tcl migrate prod
./app.tcl migrate status       # applied, pending, and which can be undone
./app.tcl migrate rollback     # undo the last one
./app.tcl migrate prod rollback 3
```

What comes after a line `-- down` undoes the migration; `migrate` applies only
what comes before it:

```sql
alter table app_user add column confirmed_at_ bigint;

-- down
alter table app_user drop column confirmed_at_;
```

`rollback` undoes the last ones, each in a transaction with its record in
`tcldb_migrations`. When one of them has no `-- down` (or its file is gone),
nothing is undone. The generator writes the `-- down` of its migrations.

In dev, `datasource.dev.auto_migrate: true` applies the pending ones on
startup. Tests apply all of them to an in-memory database.

Each file runs in a transaction (in MySQL, DDL is not transactional).
Statements are separated by `;`; trigger bodies with `;` are not supported.

`./app.tcl generate migration Post title:string` creates a file with the SQL
of the configured driver.
