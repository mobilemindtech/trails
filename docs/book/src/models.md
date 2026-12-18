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
| `-limit n`, `-offset n` | pagination |
| `-fetch {relation ...}` | loads relations in the same SELECT |
| `-cols {field ...}` | only these fields |
| `-list {param}` | a list parameter, in `IN (:param)` |
| `-exists {relation ?cond?}`, `-not_exists` | subqueries |

The returned objects belong to the caller: call `destroy` when done, or use
`::trails::domain::to_dicts $list true`, which converts and destroys them.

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
```

In dev, `datasource.dev.auto_migrate: true` applies the pending ones on
startup. Tests apply all of them to an in-memory database.

Each file runs in a transaction (in MySQL, DDL is not transactional).
Statements are separated by `;`; trigger bodies with `;` are not supported.

`./app.tcl generate migration Post title:string` creates a file with the SQL
of the configured driver.
