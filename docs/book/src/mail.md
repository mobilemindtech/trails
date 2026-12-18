# Mail

Trails sends e-mail over SMTP, with HTML and text parts, attachments and
encoded headers. In dev the messages go to the log; in tests, to a list.

## Configuration

```yaml
mail:
  from: "Loja <loja@example.com>"
  transport: smtp           # smtp, log, file, test or none
  smtp:
    host: ${SMTP_HOST}
    port: 587
    user: ${SMTP_USER}
    password: ${SMTP_PASSWORD}
    tls: starttls           # starttls (default when there is a user) or none
  dir: ./data/mails         # file transport: one .eml per message
```

The default transport is `log` in dev, `test` in test and `smtp` in prod.

| Transport | |
|---|---|
| `smtp` | sends through the configured server |
| `log` | writes recipient, subject and text to the log |
| `file` | saves each message in `mail.dir` |
| `test` | keeps it in memory, for `::trails::testing::mails` |
| `none` | discards |

## Sending directly

```tcl
::trails::mail::send \
  -to ana@x.com \
  -subject "Hello" \
  -text "Plain text" \
  -html "<p>HTML</p>" \
  -cc {bia@x.com} -bcc {log@x.com} -reply-to suporte@x.com \
  -attachments [list [list nota.pdf application/pdf $bytes]]
```

`-to`, `-cc` and `-bcc` take lists, one address per item: `a@b.com` or
`Name <a@b.com>`. Addresses with commas, semicolons, quotes, braces, spaces or
no domain are rejected, because they would add recipients.
`::trails::mail::addr_spec text` returns the address, or `""`: use it to
validate e-mail addresses from forms. Each attachment is `{name type bytes}`.
Addresses, subject, `-reply-to` and `-headers` with line breaks are rejected
(this prevents header injection). `-bcc` goes only to the SMTP envelope, not
to the headers.

Each delivery emits an event: `mail.sent` (with `to`, `subject` and `ms`) or
`mail.failed` (the same, plus `error`). Subscribe to them with
`::trails::events::on`; see [Events](lifecycle.md#events).

## Mailers

A mailer is a class in `app/mailers/`, in the `::mailers` namespace, with one
method per e-mail. The templates live in
`app/views/mailers/<mailer>/<view>.html` and `.txt`; the folder name is the
class name with a lowercase first letter (`OrderMailer`: `orderMailer`).

```tcl
namespace eval ::mailers {
  oo::class create OrderMailer {
    ::trails::mail::Mailer {
      from "Loja <pedidos@example.com>"     ;# default: mail.from
      inject {OrderService}
    }

    method confirmation {order_id} {
      set order [$orderService detail $order_id]
      my mail -to [dict get $order email] \
        -subject "Pedido #$order_id recebido" \
        -view confirmation \
        -model [dict create order $order items [dict get $order items]]
    }
  }
}
```

```html
<!-- app/views/mailers/orderMailer/confirmation.html -->
<p>Olá, {{order.name}}!</p>
<p>Recebemos o seu pedido #{{order.id}}.</p>
<ul>
{% for it in items %}
  <li>{{it.quantity}} x {{it.name}}: {{it.subtotal}}</li>
{% endfor %}
</ul>
```

`app/views/mailers/orderMailer/confirmation.txt`:

```
Olá, {{order.name}}!
Recebemos o seu pedido #{{order.id}}.
{% for it in items %}
{{it.quantity}} x {{it.name}}: {{it.subtotal}}
{% endfor %}
```

`my mail` takes the options of `send` plus `-view` and `-model`. With both
files, the message is `multipart/alternative`; with only one, it has only that
part. Values are escaped in the `.html`; in the `.txt` they come out as they
are (`<`, `&`).

Like pages, mail templates get `t` (the messages of the current locale) and
`locale`, so `{{t.order.received}}` works the same way (see
[Internationalization](i18n.md)). A value of the same name in `-model` takes
precedence.

`./app.tcl generate mailer Order` creates the mailer and example templates.

## Now or later

```tcl
[::trails::di::get OrderMailer] confirmation 42      ;# now, in this request
::trails::mail::later OrderMailer confirmation 42    ;# by a job
```

`later` writes a job to the `mail` queue (with up to 5 attempts). The request
does not wait for the SMTP server, and a failure there is retried later. Pass
ids, not objects: the arguments are stored in the database. See
[Jobs](jobs.md).

`later` keeps the current locale: the job records the locale of the request
and runs the mailer inside `::trails::i18n::with`, so the message is written
in the language of the user who triggered it.

In a controller, `my mailer OrderMailer` returns the instance; in a service or
job, `inject {OrderMailer}`.

## In tests

The transport is `test` and jobs run right away (`inline` mode), so the
messages from `later` are already in the list when the test checks:

```tcl
test signup_sends_welcome {} -setup clear_mails -body {
  request POST /account/signup -form {name Ana email ana@x.com password senha-123 password2 senha-123}
  set m [lindex [mails] 0]
  list [dict get $m to] [dict get $m subject]
} -result {ana@x.com Bem-vindo(a)!}
```

Each message is a dict with `from`, `to`, `cc`, `bcc`, `subject`, `text`,
`html`, `headers` and `attachments`.
