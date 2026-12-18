# Testes

Os testes usam o `tcltest` e rodam a aplicação no ambiente `test`, com um
banco em memória e sem servidor.

```sh
./app.tcl test                     # todos os *.test de tests/
./app.tcl test -file 'cart*'       # alguns arquivos
./app.tcl test -match checkout*    # opções do tcltest
```

Cada arquivo roda num processo próprio; no fim aparecem os totais e os
arquivos que falharam. O código de saída é 1 quando algum teste falha.

## Estrutura

```
tests/
  all.tcl                  roda todos (criado pelo gerador)
  helper.tcl               carrega a aplicação (criado pelo gerador)
  domain/Post.test
  controllers/PostController.test
  flows/checkout.test
```

`tests/helper.tcl` sobe a aplicação uma vez por processo e aplica as
migrations. Comece cada arquivo com:

```tcl
source [file join [file dirname [file dirname [file normalize [info script]]]] helper.tcl]
```

Procs auxiliares do projeto (criar um usuário, um produto) cabem bem no
`helper.tcl`.

## Requisições

```tcl
namespace import ::trails::testing::*

test post_index {} -body {
  set r [request GET /post -accept application/json]
  dict get $r status
} -result 200

test post_create {} -setup reset_database -body {
  set r [request POST /post -form {title Olá body Texto}]
  list [dict get $r status] [header $r location]
} -result {303 /post/1}
```

`request METHOD PATH ?opções?` passa pelos filtros, middlewares, rotas e
controllers do tfast, sem rede:

| Opção | |
|---|---|
| `-form dict` | formulário urlencoded |
| `-json texto` | corpo JSON |
| `-body bytes` e `-content-type tipo` | outro corpo |
| `-accept tipo` | cabeçalho `Accept` |
| `-headers dict` | outros cabeçalhos (`cookie`, `authorization`...) |
| `-csrf 0` | sem o token CSRF |

POST, PUT, PATCH e DELETE levam o token CSRF que uma página do site daria,
preso à sessão do cookie dado. Para testar a recusa, use `-csrf 0`:

```tcl
test needs_token {} -body {
  dict get [request POST /post -csrf 0 -form {title x}] status
} -result 403
```

A resposta é um dict com `status`, `headers`, `body`, `kind`, `ctype` e
`error`. `header resp nome` lê um cabeçalho em qualquer caixa.

### Com um usuário logado

```tcl
proc login_as {email {roles customer}} {
  set u [::trails::auth::create_user $email senha-1234 $roles]
  set token [::trails::auth::token $u]
  $u destroy
  return [list cookie "trails_session=$token"]
}

test admin_only {} -body {
  set r [request GET /admin -headers [login_as bob@x.com]]
  dict get $r status
} -result 403
```

## Banco

`reset_database ?tabela ...?` apaga as linhas das tabelas dos models e dos
jobs (ou só das tabelas dadas), sem tocar nas migrations. Use no `-setup` dos testes que
gravam.

Services e models podem ser testados direto:

```tcl
test order_total {} -setup reset_database -body {
  set cart [::trails::di::get CartService]
  $cart add tok1 $product_id 2
  $cart total [$cart items tok1]
} -result 9980
```

## E-mails e jobs

Nos testes, o transporte de e-mail é `test` e os jobs rodam na hora (`inline`):

| Proc | |
|---|---|
| `mails` | as mensagens enviadas (dicts com `to`, `subject`, `text`, `html`...) |
| `clear_mails` | esquece as mensagens |
| `run_jobs` | roda os jobs no prazo, quando `jobs.mode` não é `inline` |

```tcl
test order_mail {} -setup clear_mails -body {
  ...
  dict get [lindex [mails] 0] subject
} -result {Pedido #1 recebido}
```

## Os testes do Trails

No repositório do Trails:

```sh
make deps        # dependências em .deps
make test        # todos
make test TEST=html.test
```
