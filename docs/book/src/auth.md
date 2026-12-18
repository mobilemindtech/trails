# Autenticação e papéis

Trails autentica usuários guardados no banco, com sessões assinadas, papéis
(roles) por rota ou por ação e segundo fator por TOTP (Google Authenticator,
Authy, 1Password...).

## Ligar

```sh
./app.tcl generate auth       # app/domain/user.tcl e a migration de app_user
```

```yaml
auth:
  enabled: true
  secret: ${AUTH_SECRET}      # 32 caracteres ou mais
```

O model precisa dos campos `username`, `password`, `roles`, `active` e
`totp_secret`. `totp_step` e `session_version` são opcionais, e o gerador já os
inclui (veja abaixo). Pode ter outros campos (`name`, `created_at`...).

Com `auth.enabled`, todo request com uma sessão válida traz o usuário:

```tcl
req get $req user        ;# o username
req get $req user_id
req get $req roles       ;# lista
```

A sessão vem do cookie `trails_session` (HttpOnly, SameSite=Lax) ou do
cabeçalho `Authorization: Bearer TOKEN`.

## Opções

```yaml
auth:
  enabled: true
  secret: ${AUTH_SECRET}
  model: ::domain::User
  max_age: 86400               # segundos de uma sessão
  secure_cookie: false         # true atrás de HTTPS
  login: /login                # "" desliga as rotas de login e logout
  logout: /logout
  home: /                      # para onde o login vai sem ?next=
  after_logout: /login
  min_password: 8
  login_rate: 10 60            # tentativas por segundos, por endereço
  login_view: login.html       # template da página de login
  messages:                    # mensagens da página de login
    invalid: e-mail ou senha inválidos
    inactive: conta desativada
    otp: informe o código do autenticador
  rules:                       # caminhos e os papéis que exigem
    - {path: /admin, roles: admin}
```

## Login e logout

- `GET /login` mostra o formulário: o template `login_view`, se existir, com
  `next`, `error`, `username`, `otp` (o código é pedido?) e `action`; senão,
  uma página simples.
- `POST /login` recebe `username`, `password`, `otp` e `next`. Com formulário,
  redireciona para `next` (só caminhos do próprio site). Com JSON, responde
  `{"token", "user", "roles"}`, para clientes de API.
- `POST /logout` apaga o cookie e vai para `after_logout`.

As tentativas de login são limitadas por `login_rate`.

## Senhas e sessões

- Senhas: PBKDF2-HMAC-SHA256 com 600 mil iterações e salt aleatório (libcrypto
  do OpenSSL via FFI do tjit). Hashes antigos, com menos iterações, são
  refeitos no próximo login.
- Sessão: `id.expira.assinatura`, com HMAC-SHA256 do `secret` e do estado do
  usuário: parte do hash da senha, o segredo TOTP e, se o model tiver o campo,
  `session_version`. Trocar a senha, ligar ou desligar o segundo fator e
  desativar o usuário encerram as sessões.
- Com o campo `session_version` (inteiro, padrão 0), o logout encerra a sessão
  também no servidor: um token copiado para de valer. Ele encerra todas as
  sessões do usuário, em todos os aparelhos. `::trails::auth::revoke_sessions
  user` faz o mesmo em código.
- Usernames são comparados sem diferenciar maiúsculas: `Ana@X.com` e
  `ana@x.com` são a mesma conta.
- O `next` do login só aceita caminhos do próprio site (`/...`), sem
  caracteres de controle: `//outro.site` ou `/\toutro.site` vão para `home`.

## Papéis

Num controller:

```tcl
Controller {
  roles admin,staff                    ;# todas as ações
}
Controller {
  roles {* * index {} show {}}         ;# index e show públicas; as demais, qualquer usuário logado
}
Controller {
  roles {* admin me *}                 ;# me: logado; as demais: admin
}
```

O dict dá os papéis por ação: `*` como chave são as demais ações; `*` como
valor é qualquer usuário logado; `{}` é público. Um valor só é lido como dict
quando todas as chaves são `*` ou ações do controller: `roles {admin staff}`
e `roles {admin, staff}` são listas de papéis, exigidas em todas as ações.

Nas rotas do YAML, `roles: admin` (veja [Rotas](rotas.md)); por caminho,
`auth.rules`.

Sem usuário, quem pede HTML vai para `/login?next=...`, e quem pede JSON (ou
manda `Authorization`) recebe 401. Com usuário e sem o papel: 403.

Em código:

```tcl
::trails::auth::check $req {admin}           ;# 1 ou 0
::trails::auth::current_user $req            ;# a entidade (destrua), ou ""
::trails::auth::require_middleware {admin}   ;# um middleware do tfast
```

## Criar contas

```tcl
method signup {req} {
  set in [my input $req]
  try {
    set user [::trails::auth::create_user [dict get $in email] [dict get $in password] customer \
                [dict create name [dict get $in name]]]
  } trap {TRAILS AUTH EXISTS} {} {
    return [my render -status 422 -model {error "e-mail já cadastrado"}]
  } trap {TRAILS AUTH PASSWORD} {} {
    return [my render -status 422 -model {error "senha curta"}]
  }
  try {
    # já entra logado
    return [::trails::auth::start_session [my redirect / 303] $user]
  } finally {
    $user destroy
  }
}
```

| Proc | |
|---|---|
| `create_user username senha ?roles? ?valores?` | grava um usuário; erros `TRAILS AUTH EXISTS`, `TRAILS AUTH PASSWORD`, `TRAILS AUTH USERNAME` |
| `set_password user senha` | troca a senha (e encerra as outras sessões) |
| `start_session resp user` | a resposta com o cookie da sessão |
| `end_session resp` | a resposta sem a sessão |
| `token user` | um token para `Authorization: Bearer` |
| `login_user username senha ?otp?` | `{ok USER}` ou `{error invalid\|inactive\|otp}` |
| `use_totp user código` | confere o código e, com `totp_step`, recusa um código já usado |
| `revoke_sessions user` | encerra todas as sessões (precisa de `session_version`) |

## Segundo fator (TOTP)

Um usuário com `totp_secret` precisa do código de 6 dígitos no login. Com o
campo `totp_step` (inteiro) no model, um código já usado é recusado, mesmo
dentro dos 30 segundos em que ainda vale.

Pela linha de comando:

```sh
./app.tcl user totp ana@x.com          # mostra o segredo e a URI otpauth://
./app.tcl user totp ana@x.com -off
```

Pelo site, como na loja de exemplo: a página mostra um segredo novo e o
QR code da URI; o usuário confirma com a senha e um código do aplicativo, e só
então o segredo é gravado. Como isso encerra as outras sessões, a resposta
traz uma sessão nova (`start_session`). Peça a senha também para desligar, e
ponha um `rate_limit` nessas rotas.

```tcl
set secret [::trails::auth::totp::secret]
set uri [::trails::auth::totp::uri $secret $username "Minha Loja"]
...
if {[::trails::auth::password::verify [req form $req password] [$user prop password]]
    && [::trails::auth::totp::verify $secret [req form $req code]]} {
  $user prop totp_secret $secret
  $user save
  return [::trails::auth::start_session [my redirect /account/security 303] $user]
}
```

Para exigir o segundo fator de um grupo (os admins, por exemplo), um `enter`
numa base dos controllers basta:

```tcl
method enter {req} {
  set user [::trails::auth::current_user $req]
  if {$user eq ""} { return $req }
  set on [expr {[$user prop totp_secret] ne ""}]
  $user destroy
  if {!$on} {
    return [redirect /account/security?required=1 303]
  }
  return $req
}
```

## CSRF

O Trails liga o middleware `csrf` do tfast. POST, PUT, PATCH e DELETE
precisam do token da página: no campo `_csrf` de um formulário ou no
cabeçalho `X-CSRF-Token`. Sem ele, a resposta é 403.

```html
<form method="post" action="/cart/add/{{product.id}}">
  {{csrf_field|safe}}
  ...
</form>
```

- Os templates recebem `csrf_field` (o input escondido; use `|safe`) e
  `csrf_token`. Para um `fetch`, ponha o token numa `<meta>` e envie o
  cabeçalho:

  ```html
  <meta name="csrf" content="{{csrf_token}}">
  ```
  ```js
  fetch("/cart/add/1", {method: "POST", headers: {"X-CSRF-Token":
    document.querySelector("meta[name=csrf]").content}})
  ```

- Na DSL de HTML: `::trails::html::csrf $req` dentro do `form`.
- A página de login padrão e os formulários do gerador já trazem o campo.
- O token fica preso à sessão: depois do login (ou do logout), as páginas
  trazem um novo, e um token de antes é recusado.
- O cookie `csrf` só vai na resposta de uma página que pediu o token, e só
  quando a requisição não tinha um válido.
- A chave vem de `auth.secret` (ou de `web.csrf.secret`), então todos os
  processos do site aceitam os mesmos tokens.
- Ficam de fora:
  - requisições com `Authorization: Bearer` e sem cookie de sessão, que o
    navegador não manda sozinho;
  - os controllers com `csrf false`;
  - as rotas de `web.routes` com `csrf: false` (vale também para as rotas
    abaixo delas);
  - os paths de `web.csrf.exempt`.

```yaml
web:
  csrf: true             # padrão; false desliga
  # ou:
  csrf:
    exempt: [/hooks/*]   # globs de paths sem a verificação
    secret: ...          # sem auth: a chave (padrão: aleatória por processo)
```

```tcl
oo::class create WebhookController {
  Controller { csrf false allowed-methods {stripe post} }
  method stripe {req} { ... }   ;# confere a assinatura do Stripe
}
```

O `origin_check` continua útil junto: ele recusa o que vem de outras
origens; o token cobre o que chega sem `Origin` e o que vem de outros
subdomínios.

## Pela linha de comando

```
./app.tcl user add ana@x.com -roles admin,staff    # pede a senha
./app.tcl user list
./app.tcl user passwd ana@x.com
./app.tcl user roles ana@x.com admin
./app.tcl user enable|disable ana@x.com
./app.tcl user delete ana@x.com
./app.tcl user prod list                           # em outro ambiente
```
