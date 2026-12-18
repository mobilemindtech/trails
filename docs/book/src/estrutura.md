# Estrutura e comandos

## Pastas

```
app.tcl                      ponto de entrada: ./app.tcl <comando>
app/conf/application.yaml    configuração
app/domain/                  models (namespace ::domain)
app/services/                services (::services)
app/mailers/                 mailers (::mailers)
app/jobs/                    jobs (::jobs)
app/filters/                 procs de filtros e middlewares
app/handlers/                procs que respondem rotas do application.yaml
app/views/                   templates HTML; *.tcl com procs de HTML em Tcl
app/controllers/             controllers (::controllers)
app/migrations/NNN_*.sql     migrations
app/views/mailers/           templates dos e-mails
app/bootstrap.tcl            hooks de inicialização e encerramento
app/assets/                  arquivos públicos, em /public/...
tests/                       testes (tests/all.tcl roda todos)
data/                        o banco SQLite de desenvolvimento
```

Os arquivos `.tcl` de `app/` são carregados no namespace global, nesta ordem:
`domain`, `services`, `mailers`, `jobs`, `filters`, `handlers`, `views`,
`controllers` e, por último, `app/bootstrap.tcl`. Em cada pasta a ordem é
alfabética, e os arquivos de uma pasta vêm antes dos das subpastas. Assim um
controller já encontra os models, services e procs de que precisa.

Quando um arquivo falha porque usa uma classe que ainda não existe (uma
superclasse definida num arquivo que vem depois, como `AccountController`
herdando de `ShopController`), ele é carregado de novo depois dos outros da
pasta. O erro só aparece se a classe não existir em lugar nenhum.

`app/views/*.html` não são carregados: são lidos a cada requisição.

## Nomes

| Coisa | Nome | Arquivo |
|---|---|---|
| Model | `::domain::Post` | `app/domain/post.tcl` |
| Service | `::services::PostService` | `app/services/PostService.tcl` |
| Mailer | `::mailers::PostMailer` | `app/mailers/PostMailer.tcl` |
| Templates do mailer | | `app/views/mailers/postMailer/*.html`, `*.txt` |
| Job | `::jobs::PublishPost` | `app/jobs/PublishPost.tcl` |
| Controller | `::controllers::PostController` | `app/controllers/PostController.tcl` |
| Rotas | `/post/...` | |
| Views | | `app/views/post/*.html` |
| Tabela | `post` (colunas `title_`...) | `app/migrations/001_create_post.sql` |

As ligações seguem os nomes: `PostController` usa o `PostService`, que usa o
`::domain::Post`. Cada uma pode ser trocada por uma opção, e outros services
e mailers chegam por [injeção](injecao.md).

## Comandos

```
./app.tcl dev ?-no-reload?        servidor em dev; reinicia quando um arquivo muda
./app.tcl prod                    servidor em prod
./app.tcl serve <dev|test|prod>   servidor no ambiente (ou TRAILS_ENV)
./app.tcl migrate ?dev|test|prod? aplica as migrations pendentes
./app.tcl routes ?dev|test|prod?  lista as rotas
./app.tcl test ?-file GLOB? ?opções do tcltest?
./app.tcl generate <o quê> <Nome> ?campo:tipo ...? ?-force?
./app.tcl generate auth
./app.tcl user ?ambiente? <add|list|passwd|roles|enable|disable|totp|delete> ...
./app.tcl jobs ?ambiente? ?work ?fila ...?|list|failed|retry ?ID|all?|clear?
./app.tcl help
```

Todos aceitam `-config ARQUIVO` no lugar de `app/conf/application.yaml`.

## Ambientes

O ambiente é `dev`, `test` ou `prod`, de `TRAILS_ENV` (ou `ENV`); `dev` por
padrão. O `serve` não supõe dev: sem o ambiente no comando ou em
`TRAILS_ENV`, ele recusa subir. Os comandos `dev`, `prod` e `test` escolhem o seu; `serve`, `migrate`,
`routes`, `user` e `jobs` aceitam o ambiente como argumento.

```sh
TRAILS_ENV=prod ./app.tcl migrate
./app.tcl serve prod
```

O ambiente escolhe a seção de `datasource` e é visto em código com
`config getenv`, `config is_dev`, `config is_test` e `config is_prod`.
