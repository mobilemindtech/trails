# E-mails

Trails envia e-mails por SMTP, com partes HTML e texto, anexos e cabeçalhos
codificados. Em dev os e-mails vão para o log; nos testes, para uma lista.

## Configuração

```yaml
mail:
  from: "Loja <loja@example.com>"
  transport: smtp           # smtp, log, file, test ou none
  smtp:
    host: ${SMTP_HOST}
    port: 587
    user: ${SMTP_USER}
    password: ${SMTP_PASSWORD}
    tls: starttls           # starttls (padrão quando há usuário) ou none
  dir: ./data/mails         # transporte file: um .eml por mensagem
```

O transporte padrão é `log` em dev, `test` em test e `smtp` em prod.

| Transporte | |
|---|---|
| `smtp` | envia pelo servidor configurado |
| `log` | escreve destinatário, assunto e texto no log |
| `file` | grava cada mensagem em `mail.dir` |
| `test` | guarda na memória, para `::trails::testing::mails` |
| `none` | descarta |

## Enviar direto

```tcl
::trails::mail::send \
  -to ana@x.com \
  -subject "Olá" \
  -text "Texto puro" \
  -html "<p>HTML</p>" \
  -cc {bia@x.com} -bcc {log@x.com} -reply-to suporte@x.com \
  -attachments [list [list nota.pdf application/pdf $bytes]]
```

`-to`, `-cc` e `-bcc` aceitam listas, com um endereço por item: `a@b.com` ou
`Nome <a@b.com>`. Endereços com vírgulas, ponto e vírgula, aspas, chaves,
espaços ou sem domínio são recusados, porque acrescentariam destinatários.
`::trails::mail::addr_spec texto` devolve o endereço, ou `""`: use-o para
validar e-mails de formulários. Cada anexo é `{nome tipo bytes}`. Endereços, assunto, `-reply-to` e
`-headers` com quebras de linha são recusados (evita injeção de cabeçalhos). `-bcc` vai só para o
envelope SMTP, não para os cabeçalhos.

## Mailers

Um mailer é uma classe de `app/mailers/`, no namespace `::mailers`, com um
método por e-mail. Os templates ficam em
`app/views/mailers/<mailer>/<view>.html` e `.txt`; o nome da pasta é o da
classe com a inicial minúscula (`OrderMailer`: `orderMailer`).

```tcl
namespace eval ::mailers {
  oo::class create OrderMailer {
    ::trails::mail::Mailer {
      from "Loja <pedidos@example.com>"     ;# padrão: mail.from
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

`my mail` aceita as opções de `send` e mais `-view` e `-model`. Com os dois
arquivos, a mensagem é `multipart/alternative`; com um só, tem só essa parte.
Os valores são escapados no `.html`; no `.txt` saem como são (`<`, `&`).

`./app.tcl generate mailer Order` cria o mailer e os templates de exemplo.

## Agora ou depois

```tcl
[::trails::di::get OrderMailer] confirmation 42      ;# agora, nesta requisição
::trails::mail::later OrderMailer confirmation 42    ;# por um job
```

`later` grava um job na fila `mail` (com até 5 tentativas). A requisição não
espera o servidor SMTP, e uma falha dele é tentada de novo depois. Passe ids,
não objetos: os argumentos são guardados no banco. Veja [Jobs](jobs.md).

Num controller, `my mailer OrderMailer` devolve a instância; num service ou
job, `inject {OrderMailer}`.

## Nos testes

O transporte é `test` e os jobs rodam na hora (modo `inline`), então os
e-mails de `later` já estão na lista quando o teste confere:

```tcl
test signup_sends_welcome {} -setup clear_mails -body {
  request POST /account/signup -form {name Ana email ana@x.com password senha-123 password2 senha-123}
  set m [lindex [mails] 0]
  list [dict get $m to] [dict get $m subject]
} -result {ana@x.com Bem-vindo(a)!}
```

Cada mensagem é um dict com `from`, `to`, `cc`, `bcc`, `subject`, `text`,
`html`, `headers` e `attachments`.
