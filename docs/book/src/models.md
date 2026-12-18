# Models e migrations

Models são classes do [tcldb](https://github.com/mobilemindtech/tcldb)
declaradas com `ActiveRecord`, em `::domain`:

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

Cada campo é `nome {{coluna tipo ?key?} ?{json NOME tipo}?}`. O nome é o
usado em Tcl e nas consultas; a coluna é a da tabela. Campos sem a parte
`json` ficam fora do JSON (uma senha, por exemplo).

Tipos: `string`, `int`, `double`, `bool`, `date`, `datetime`. Campos `bool`
recebidos como `true`/`false` (de um JSON ou de um checkbox) são gravados
como `1`/`0`.

## Usar

```tcl
set p [::domain::Product new name Caneca price_cents 4990 active 1]
$p save                       ;# insert (e preenche o id) ou update
$p prop name "Caneca Tcl"
$p save
$p delete
$p destroy                    ;# o objeto Tcl; não apaga do banco

::domain::Product get 1                                  ;# pela chave, ou ""
::domain::Product find {name = :n} {n Caneca}            ;# o primeiro, ou ""
::domain::Product find_all {active = 1} {} -orderby {name} -limit 20 -offset 40
::domain::Product find_all {price_cents < :max} {max 5000} -fetch {category}
::domain::Product count {active = 1}
::domain::Product exists {name = :n} {n Caneca}
```

As condições usam os nomes dos campos, traduzidos para as colunas. Os
parâmetros são `:nome`, ligados pelo tdbc: nunca monte SQL com valores do
usuário.

| Opção | |
|---|---|
| `-orderby {campo ?desc? ...}` | ordem |
| `-limit n`, `-offset n` | paginação |
| `-fetch {relação ...}` | carrega relações no mesmo SELECT |
| `-cols {campo ...}` | só esses campos |
| `-list {param}` | um parâmetro lista, em `IN (:param)` |
| `-exists {relação ?cond?}`, `-not_exists` | subconsultas |

Os objetos devolvidos são do chamador: chame `destroy` quando terminar, ou
use `::trails::domain::to_dicts $lista true`, que converte e destrói.

## Transações

```tcl
::domain::Order with_transaction {
  set o [::domain::Order new ...]
  $o save
  foreach it $items { ... }
}
```

O corpo roda no escopo de quem chamou. Um erro desfaz tudo; uma transação
dentro de outra se junta a ela. `with_new_transaction` abre outra conexão,
independente da de fora.

Um erro desfaz a transação: `error`, `throw`, `::trails::services::invalid` ou
`return -code error` vindo de uma proc chamada no corpo. Um `return` simples
só sai do corpo, e a transação faz commit; o código depois do
`with_transaction` continua.

## SQL direto

O DataSource padrão é `$::tcldb::ds`:

```tcl
$::tcldb::ds exec {update product set stock_ = stock_ - :q where id_ = :id and stock_ >= :q} \
  [dict create q 2 id 7]                                    ;# linhas afetadas
$::tcldb::ds select {select id_, name_ from product}       ;# lista de listas
$::tcldb::ds select_one {select count(*) from product}     ;# a primeira linha
$::tcldb::ds select_dicts {select * from product where id_ in (:ids)} {ids {1 2 3}} -list ids
```

## JSON

```tcl
$p to_json_string                           ;# {"id":1,"name":"Caneca",...}
::trails::domain::to_json $p                ;# o mesmo
::trails::domain::list_to_json $lista       ;# um array
my render -json-entity $p                   ;# num controller
```

Helpers de `::trails::domain`: `fields cls`, `key cls`, `to_dict e`,
`to_dicts lista ?destroy?`, `pick cls dict` (só os campos do model, com os
booleanos normalizados).

## Migrations

Arquivos `app/migrations/NNN_descricao.sql`, aplicados em ordem numérica. Os
aplicados ficam na tabela `tcldb_migrations`:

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
./app.tcl migrate              # o ambiente atual (dev)
./app.tcl migrate prod
```

Em dev, `datasource.dev.auto_migrate: true` aplica as pendentes ao subir. Os
testes aplicam todas num banco em memória.

Cada arquivo roda numa transação (no MySQL, DDL não é transacional). As
instruções são separadas por `;`; corpos de trigger com `;` não são
suportados.

`./app.tcl generate migration Post title:string` cria um arquivo com o SQL do
driver configurado.
