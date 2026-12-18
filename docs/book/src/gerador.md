# Gerador de código

```
./app.tcl generate <o quê> <Nome> ?campo:tipo ...? ?-force? ?-driver D?
```

| O quê | Cria |
|---|---|
| `scaffold` | model, migration, service, controller, views e testes |
| `domain` | `app/domain/<nome>.tcl` e o teste |
| `migration` | `app/migrations/NNN_create_<tabela>.sql` |
| `service` | `app/services/<Nome>Service.tcl` e o teste |
| `controller` | `app/controllers/<Nome>Controller.tcl` e o teste |
| `views` | `app/views/<nome>/{index,show,create,edit,form}.html` |
| `job` | `app/jobs/<Nome>.tcl` |
| `mailer` | `app/mailers/<Nome>Mailer.tcl` e `app/views/mailers/<nome>Mailer/welcome.{html,txt}` |
| `auth` | `app/domain/user.tcl` e a migration de `app_user` |

Tipos dos campos: `string` (padrão), `text`, `int`, `double`, `bool`, `date`,
`datetime`.

```sh
./app.tcl generate scaffold Post title:string body:text published:bool
./app.tcl generate job PublishPost
./app.tcl generate mailer Post
```

- Arquivos que já existem são mantidos, a menos que se passe `-force`.
- A migration usa o SQL do driver do ambiente atual; `-driver mysql` escolhe
  outro.
- O primeiro teste gerado cria também `tests/helper.tcl` e `tests/all.tcl`.
- O scaffold gera views com o layout `templates/main.html`, criado se não
  existir.

Depois do scaffold:

```sh
./app.tcl migrate
./app.tcl test
./app.tcl dev       # http://localhost:5151/post
```
