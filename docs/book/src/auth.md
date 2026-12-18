# Authentication and roles

Trails authenticates users stored in the database, with signed sessions,
roles per route or per action, and a second factor by TOTP (Google
Authenticator, Authy, 1Password...).

## Turning it on

```sh
./app.tcl generate auth       # app/domain/user.tcl and the app_user migration
```

```yaml
auth:
  enabled: true
  secret: ${AUTH_SECRET}      # 32 characters or more
```

The model needs the fields `username`, `password`, `roles`, `active` and
`totp_secret`. `totp_step` and `session_version` are optional, and the
generator already includes them (see below). It may have other fields
(`name`, `created_at`...).

With `auth.enabled`, every request with a valid session carries the user:

```tcl
req get $req user        ;# the username
req get $req user_id
req get $req roles       ;# a list
```

The session comes from the `trails_session` cookie (HttpOnly, SameSite=Lax) or
from the `Authorization: Bearer TOKEN` header.

## Options

```yaml
auth:
  enabled: true
  secret: ${AUTH_SECRET}
  model: ::domain::User
  max_age: 86400               # seconds of a session
  secure_cookie: false         # true behind HTTPS
  login: /login                # "" turns off the login and logout routes
  logout: /logout
  home: /                      # where a login goes without ?next=
  after_logout: /login
  min_password: 8
  login_rate: 10 60            # attempts per seconds, per address
  login_view: login.html       # template of the login page
  messages:                    # optional: fixed login error messages
    invalid: invalid e-mail or password
    inactive: account disabled
    otp: enter the authenticator code
    locked: too many wrong passwords
    unconfirmed: confirm your e-mail first
  lockout: {attempts: 5, minutes: 15}  # wrong passwords before a username waits
  base_url: https://shop.example.com   # of the links of the mails (required in prod)
  password_reset: /password            # "" turns off the routes of a new password
  reset_ttl: 3600
  confirm_email: false                 # true: no login before the e-mail is confirmed
  confirm_path: /confirm
  confirm_ttl: 172800
  mail_command: ""                     # sends the mails of the account itself
  rules:                       # paths and the roles they require
    - {path: /admin, roles: admin}
```

## Login and logout

- `GET /login` shows the form: the `login_view` template, if it exists, with
  `next`, `error`, `username`, `otp` (is the code asked for?), `action`,
  `csrf_field`, `csrf_token`, `t` and `locale`; otherwise, a simple default
  page.
- `POST /login` receives `username`, `password`, `otp` and `next`. With a
  form, it redirects to `next` (only paths of the site itself). With JSON, it
  answers `{"token", "user", "roles"}`, for API clients.
- `POST /logout` deletes the cookie and goes to `after_logout`.

Login attempts are limited by `login_rate`.

### Messages of the login page

The texts of the default login page and the login errors come from the i18n
keys `auth.*`, in the current locale (see
[Internationalization](i18n.md)). Trails ships them in English and Brazilian
Portuguese (`i18n/en.yaml` and `i18n/pt-BR.yaml`), and the app can override
any of them in `app/i18n/<locale>.yaml`:

```yaml
# app/i18n/en.yaml
auth:
  title: Sign in               # title and heading of the default page
  username: E-mail
  password: Password
  otp: Authenticator code
  submit: Sign in
  invalid: invalid e-mail or password
  inactive: account disabled
  code: enter the authenticator code
```

For the errors, an entry in `auth.messages` (`invalid`, `inactive`, `otp`)
takes precedence over the i18n key (`auth.invalid`, `auth.inactive`,
`auth.code`), but it is the same text in every locale; prefer the i18n files
in a site with more than one language. A `login_view` template can use
`{{t.auth.title}}` and the other keys as well.

## Passwords and sessions

- Passwords: PBKDF2-HMAC-SHA256 with 600 thousand iterations and a random
  salt (OpenSSL libcrypto through tjit's FFI). Old hashes, with fewer
  iterations, are redone on the next login.
- Session: `id.expiry.signature`, with an HMAC-SHA256 of the `secret` and of
  the user's state: part of the password hash, the TOTP secret and, if the
  model has the field, `session_version`. Changing the password, turning the
  second factor on or off and disabling the user end the sessions.
- With the `session_version` field (integer, default 0), logout also ends the
  session on the server: a copied token stops working. It ends all sessions of
  the user, on every device. `::trails::auth::revoke_sessions user` does the
  same in code.
- The login gives the [session](sessions.md) of the server a new id (its
  data stays) and the logout ends it.
- Usernames are compared case-insensitively: `Ana@X.com` and `ana@x.com` are
  the same account.
- The `next` of the login only accepts paths of the site itself (`/...`),
  without control characters: `//other.site` or `/\tother.site` go to
  `home`.

## Roles

In a controller:

```tcl
Controller {
  roles admin,staff                    ;# all actions
}
Controller {
  roles {* * index {} show {}}         ;# index and show public; the others, any logged-in user
}
Controller {
  roles {* admin me *}                 ;# me: logged in; the others: admin
}
```

The dict gives the roles per action: `*` as a key is the other actions; `*` as
a value is any logged-in user; `{}` is public. A value is only read as a dict
when all keys are `*` or actions of the controller: `roles {admin staff}` and
`roles {admin, staff}` are lists of roles, required in all actions.

In the YAML routes, `roles: admin` (see [Routes](routes.md)); by path,
`auth.rules`.

Without a user, a request for HTML goes to `/login?next=...`, and a request
for JSON (or one that sends `Authorization`) gets 401. With a user but without
the role: 403.

In code:

```tcl
::trails::auth::check $req {admin}           ;# 1 or 0
::trails::auth::current_user $req            ;# the entity (destroy it), or ""
::trails::auth::require_middleware {admin}   ;# a tfast middleware
```

## Creating accounts

```tcl
method signup {req} {
  set in [my input $req]
  try {
    set user [::trails::auth::create_user [dict get $in email] [dict get $in password] customer \
                [dict create name [dict get $in name]]]
  } trap {TRAILS AUTH EXISTS} {} {
    return [my render -status 422 -model {error "e-mail already registered"}]
  } trap {TRAILS AUTH PASSWORD} {} {
    return [my render -status 422 -model {error "password too short"}]
  }
  try {
    # logged in right away
    return [::trails::auth::start_session [my redirect / 303] $user]
  } finally {
    $user destroy
  }
}
```

| Proc | |
|---|---|
| `create_user username password ?roles? ?values?` | saves a user; errors `TRAILS AUTH EXISTS`, `TRAILS AUTH PASSWORD`, `TRAILS AUTH USERNAME` |
| `set_password user password` | changes the password (and ends the other sessions) |
| `start_session resp user` | the response with the session cookie |
| `end_session resp` | the response without the session |
| `token user` | a token for `Authorization: Bearer` |
| `login_user username password ?otp?` | `{ok USER}` or `{error invalid\|inactive\|otp}` |
| `use_totp user code` | checks the code and, with `totp_step`, rejects a code already used |
| `revoke_sessions user` | ends all sessions (needs `session_version`) |

## Forgotten passwords

With auth on, `/password/forgot` asks for the username and sends a mail with
a link to `/password/reset?token=...`, where the user chooses a new password.

- The answer is the same whether the account exists or not: the page does
  not tell who has an account. The address has the same limit of
  `login_rate` as the login.
- The link lasts `reset_ttl` seconds and works once: it is signed with a part
  of the hash of the password, which the new password changes. The new
  password also ends the sessions of the user.
- The host of the link is `auth.base_url`, never the `Host` of the request,
  which anyone can forge to receive the link of somebody else's account.
  In production, without `base_url`, the mail is not sent (an error in the
  log).
- The mail goes to the field `email` of the model, when it has one, else to
  the username. `mail_command: ::myapp::account_mail` sends the mails
  instead: `cmd reset|confirm user url`.
- The pages are default ones, in the language of the request; the templates
  `password_forgot.html` (ctx `message`, `action`, `csrf_field`) and
  `password_reset.html` (`token`, `error`, `action`, `csrf_field`) replace
  them (`password_forgot_view`, `password_reset_view`).

## Confirming the e-mail

With the field `confirmed_at` (an integer, the time) in the model, after a
sign up the application sends the link:

```tcl
set user [::trails::auth::create_user $email $password customer {name Ana}]
::trails::auth::account::send_confirmation $user
```

`/confirm?token=...` sets `confirmed_at`. With `confirm_email: true`, a login
before that is refused (`unconfirmed`). A new password by mail also confirms
the address (the link reached it).

## Lockout

After `lockout.attempts` wrong passwords for a username, its logins are
refused for `lockout.minutes`, even with the right password (`locked`); a
right password before that clears the count. The count is in the
[cache](cache.md): with several processes, use `cache.store: redis`. It
counts by username, also for usernames that do not exist, so the answer
does not tell which exist. `lockout: {attempts: 0}` turns it off.

The other limit, `login_rate`, counts the attempts of an address, for any
username.

## Second factor (TOTP)

A user with `totp_secret` needs the 6-digit code to log in. With the
`totp_step` field (integer) in the model, a code already used is rejected,
even within the 30 seconds in which it is still valid.

From the command line:

```sh
./app.tcl user totp ana@x.com          # shows the secret and the otpauth:// URI
./app.tcl user totp ana@x.com -off
```

From the site, as in the example shop: the page shows a new secret and the QR
code of the URI; the user confirms with the password and a code from the app,
and only then is the secret saved. Since this ends the other sessions, the
response carries a new session (`start_session`). Ask for the password to turn
it off as well, and put a `rate_limit` on these routes.

```tcl
set secret [::trails::auth::totp::secret]
set uri [::trails::auth::totp::uri $secret $username "My Shop"]
...
if {[::trails::auth::password::verify [req form $req password] [$user prop password]]
    && [::trails::auth::totp::verify $secret [req form $req code]]} {
  $user prop totp_secret $secret
  $user save
  return [::trails::auth::start_session [my redirect /account/security 303] $user]
}
```

To require the second factor for a group (the admins, for example), an
`enter` in a base controller is enough:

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

Trails turns on the tfast `csrf` middleware. POST, PUT, PATCH and DELETE need
the page's token: in the `_csrf` field of a form or in the `X-CSRF-Token`
header. Without it, the response is 403.

```html
<form method="post" action="/cart/add/{{product.id}}">
  {{csrf_field|safe}}
  ...
</form>
```

- Templates get `csrf_field` (the hidden input; use `|safe`) and
  `csrf_token`. For a `fetch`, put the token in a `<meta>` and send the
  header:

  ```html
  <meta name="csrf" content="{{csrf_token}}">
  ```
  ```js
  fetch("/cart/add/1", {method: "POST", headers: {"X-CSRF-Token":
    document.querySelector("meta[name=csrf]").content}})
  ```

- In the HTML DSL: `::trails::html::csrf $req` inside the `form`.
- The default login page and the generator's forms already include the field.
- The token is bound to the session: after login (or logout), pages carry a
  new one, and an earlier token is rejected.
- The `csrf` cookie is only sent in the response of a page that asked for the
  token, and only when the request did not have a valid one.
- The key comes from `auth.secret` (or from `web.csrf.secret`), so all
  processes of the site accept the same tokens.
- Excluded:
  - requests with `Authorization: Bearer` and no session cookie, which the
    browser does not send on its own;
  - controllers with `csrf false`;
  - `web.routes` routes with `csrf: false` (this also applies to the routes
    below them);
  - the paths in `web.csrf.exempt`.

```yaml
web:
  csrf: true             # default; false turns it off
  # or:
  csrf:
    exempt: [/hooks/*]   # globs of paths without the check
    secret: ...          # without auth: the key (default: random per process)
```

```tcl
oo::class create WebhookController {
  Controller { csrf false allowed-methods {stripe post} }
  method stripe {req} { ... }   ;# checks the Stripe signature
}
```

`origin_check` is still useful alongside it: it rejects what comes from other
origins; the token covers what arrives without `Origin` and what comes from
other subdomains.

## From the command line

```
./app.tcl user add ana@x.com -roles admin,staff    # asks for the password
./app.tcl user list
./app.tcl user passwd ana@x.com
./app.tcl user roles ana@x.com admin
./app.tcl user enable|disable ana@x.com
./app.tcl user delete ana@x.com
./app.tcl user prod list                           # in another environment
```
