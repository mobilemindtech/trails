# Testing

The tests use `tcltest` and run the application in the `test` environment,
with an in-memory database and no server.

```sh
./app.tcl test                     # all the *.test files of tests/
./app.tcl test -file 'cart*'       # some files
./app.tcl test -match checkout*    # tcltest options
```

Each file runs in its own process; at the end you get the totals and the
files that failed. The exit code is 1 when a test fails.

## Structure

```
tests/
  all.tcl                  runs them all (created by the generator)
  helper.tcl               loads the application (created by the generator)
  domain/Post.test
  controllers/PostController.test
  flows/checkout.test
```

`tests/helper.tcl` starts the application once per process and applies the
migrations. Start each file with:

```tcl
source [file join [file dirname [file dirname [file normalize [info script]]]] helper.tcl]
```

Helper procs of the project (creating a user, a product) fit well in
`helper.tcl`.

## Requests

```tcl
namespace import ::trails::testing::*

test post_index {} -body {
  set r [request GET /post -accept application/json]
  dict get $r status
} -result 200

test post_create {} -setup reset_database -body {
  set r [request POST /post -form {title Hello body Text}]
  list [dict get $r status] [header $r location]
} -result {303 /post/1}
```

`request METHOD PATH ?options?` goes through the filters, middlewares, routes
and controllers of tfast, without a network:

| Option | |
|---|---|
| `-form dict` | urlencoded form |
| `-json text` | JSON body |
| `-body bytes` and `-content-type type` | another body |
| `-accept type` | `Accept` header |
| `-headers dict` | other headers (`cookie`, `authorization`...) |
| `-csrf 0` | without the CSRF token |

POST, PUT, PATCH and DELETE carry the CSRF token a page of the site would
give, bound to the session of the given cookie. To test the refusal, use
`-csrf 0`:

```tcl
test needs_token {} -body {
  dict get [request POST /post -csrf 0 -form {title x}] status
} -result 403
```

The response is a dict with `status`, `headers`, `body`, `kind`, `ctype` and
`error`. `header resp name` reads a header in any case.

### With a logged-in user

```tcl
proc login_as {email {roles customer}} {
  set u [::trails::auth::create_user $email password-1234 $roles]
  set token [::trails::auth::token $u]
  $u destroy
  return [list cookie "trails_session=$token"]
}

test admin_only {} -body {
  set r [request GET /admin -headers [login_as bob@x.com]]
  dict get $r status
} -result 403
```

## Database

`reset_database ?table ...?` deletes the rows of the tables of the models and
of the jobs (or only of the given tables), without touching the migrations.
Use it in the `-setup` of the tests that write.

Services and models can be tested directly:

```tcl
test order_total {} -setup reset_database -body {
  set cart [::trails::di::get CartService]
  $cart add tok1 $product_id 2
  $cart total [$cart items tok1]
} -result 9980
```

## Mails and jobs

In the tests, the mail transport is `test` and the jobs run right away
(`inline`):

| Proc | |
|---|---|
| `mails` | the messages sent (dicts with `to`, `subject`, `text`, `html`...) |
| `clear_mails` | forgets the messages |
| `run_jobs` | runs the jobs that are due, when `jobs.mode` is not `inline` |

```tcl
test order_mail {} -setup clear_mails -body {
  ...
  dict get [lindex [mails] 0] subject
} -result {Pedido #1 recebido}
```

## The tests of Trails

In the Trails repository:

```sh
make deps        # dependencies in .deps
make test        # all of them
make test TEST=html.test
```
