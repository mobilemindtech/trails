# Websockets

Um controller com `websocket true` aceita conexões websocket no seu path.

```tcl
namespace eval ::controllers {
  oo::class create ChatController {
    Controller {
      websocket true            ;# GET /chat faz o upgrade
      roles {websocket *}       ;# só usuários logados abrem a conexão
    }

    method on_open {sock info} {
      my broadcast "[my socket_user $sock] entrou" text $sock
    }
    method on_message {sock text} {
      my broadcast "[my socket_user $sock]: $text"
    }
    method on_binary {sock bytes} {}
    method on_close {sock} {}

    # uma ação comum continua funcionando: GET /chat/online
    method online {req} {
      my json [dict create n [llength [my sockets]]] {n int}
    }
  }
}
```

```js
const ws = new WebSocket(`ws://${location.host}/chat`)
ws.onmessage = (e) => console.log(e.data)
ws.send('olá')
```

## Eventos

| Método | |
|---|---|
| `on_open {sock info}` | `info`: `path`, `params`, `query`, `headers`, `remote` e `ctx` (com `user` e `roles`, quando há auth) |
| `on_message {sock text}` | uma mensagem de texto inteira |
| `on_binary {sock bytes}` | uma mensagem binária |
| `on_close {sock}` | |

Os papéis do upgrade são os da ação `websocket` na opção `roles`. Antes do
upgrade rodam também os middlewares globais e os filtros `enter` do
controller (de uma base que exige o segundo fator, por exemplo).

## Enviar

| Método | |
|---|---|
| `my send sock dado ?text\|binary?` | para um cliente; 0 se ele já fechou |
| `my broadcast dado ?tipo? ?exceto?` | para todos os clientes do controller |
| `my sockets` | os clientes abertos |
| `my socket_info sock ?chave?` | o `info` da abertura |
| `my socket_user sock` | o usuário (com auth), ou `""` |
| `my close_socket sock ?código? ?motivo?` | fecha |

## Vários workers

Cada worker tem os seus sockets: `broadcast` alcança só os clientes daquele
worker. Para falar com todos, passe a mensagem pelos outros workers (com
`tsv`, a thread compartilhada do Tcl) ou por um banco, ou rode com
`workers: 1`.

## Segurança

Navegadores não aplicam a política de mesma origem a websockets: com sessão em
cookie, use o middleware `origin_check`, que recusa upgrades vindos de outros
sites.

## Sem controller

Uma proc também serve, na configuração:

```yaml
web:
  routes:
    - path: /events
      websocket: true
      roles: '*'
      handler: ::events          # proc {event sock data}: open, text, binary, close
```
