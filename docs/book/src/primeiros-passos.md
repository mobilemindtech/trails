# Primeiros passos

## Requisitos

- Tcl 9.0 ou 9.1, com Thread e tdbc (vêm no tarball do Tcl) e o driver do
  banco (`tdbc::sqlite3` também vem nele);
- [tcllib](https://core.tcl-lang.org/tcllib) (logger, yaml, base32, base64;
  smtp e mime para [e-mails](emails.md));
- [tjit](https://github.com/mobilemindtech/tjit), usado pelo tfast;
- OpenSSL (`libcrypto`), só para a [autenticação](auth.md).

## Uma aplicação

Uma aplicação é uma pasta com o script `app.tcl`, a configuração e as pastas
de `app/`. As dependências ficam em `.tcl/`, que vem antes dos pacotes do
sistema:

```
blog/
  app.tcl
  app/conf/application.yaml
  .tcl/
    trails/  tfast/  tcldb/  sjson/  tools/  tcl-simple-templater/
```

```sh
mkdir -p blog/.tcl blog/app/conf && cd blog
for r in trails tfast tcldb tcl-sjson tcl-tools tcl-simple-templater; do
  git clone -q https://github.com/mobilemindtech/$r.git .tcl/$r
done
```

O tclp faz o mesmo a partir de um
`tclp.yaml` e gera um `deps.tcl`; nesse caso, `source deps.tcl` no `app.tcl`,
antes da linha do `auto_path`.

> O Tcl procura os pacotes a partir do **fim** do `auto_path`, e entre duas
> cópias da mesma versão vale a última encontrada. Por isso `./.tcl` deve
> aparecer uma vez só, no começo: se aparecer também no fim (o `deps.tcl` a
> acrescenta lá), uma cópia instalada no sistema, de mesma versão, ganha.

`app.tcl`:

```tcl
#!/usr/bin/env tclsh
cd [file dirname [file normalize [info script]]]
# os pacotes de ./.tcl antes dos instalados no sistema, mesmo os de mesma
# versão: ./.tcl uma vez só, no começo do auto_path
set local [file normalize ./.tcl]
set ::auto_path [linsert [lsearch -all -inline -not -exact $::auto_path $local] 0 $local]

package require trails
namespace import ::trails::*

run_app
```

`app/conf/application.yaml`, o mínimo:

```yaml
web:
  server:
    port: 5151

datasource:
  dev:
    driver: sqlite3
    database: ./data/dev.db
    auto_migrate: true
  test:
    driver: sqlite3
    database: ':memory:'
```

```sh
chmod +x app.tcl
```

## Um CRUD

```sh
./app.tcl generate scaffold Post title:string body:text published:bool
```

O gerador cria o model, a migration, o service, o controller, as views e os
testes:

```
app/domain/post.tcl
app/migrations/001_create_post.sql
app/services/PostService.tcl
app/controllers/PostController.tcl
app/views/post/{index,show,create,edit,form}.html
app/views/templates/main.html
tests/helper.tcl  tests/all.tcl  tests/{domain,services,controllers}/*.test
```

```sh
./app.tcl test        # 4 testes
./app.tcl dev         # http://localhost:5151/post
```

Em `dev` a migration é aplicada na subida e o servidor reinicia quando um
arquivo `.tcl`, `.yaml` ou `.sql` muda. `./app.tcl routes` lista as rotas:

```
::>   GET            /post                        PostController.index
::>   GET            /post/create                 PostController.create
::>   POST           /post                        PostController.save
::>   GET            /post/:id                    PostController.show
::>   GET            /post/:id/edit               PostController.edit
::>   PUT,PATCH      /post/:id                    PostController.update
::>   DELETE         /post/:id                    PostController.delete
```

As mesmas rotas respondem JSON:

```sh
curl -H 'accept: application/json' localhost:5151/post
curl -H 'content-type: application/json' -d '{"title":"Oi","body":"...","published":true}' localhost:5151/post
```

## Uma ação

`app/controllers/PostController.tcl` tem só a declaração do scaffold. Uma
ação é um método público que recebe o request:

```tcl
oo::class create PostController {
  Controller {
    scaffold true
  }

  # GET /post/published
  method published {req} {
    set posts [$postService list {published = 1} {} -orderby {id desc}]
    try {
      my render -json-entities $posts
    } finally {
      foreach p $posts { $p destroy }
    }
  }
}
```

`$postService` é o `PostService`, que o controller recebe pelo nome. As
entidades são objetos TclOO: quem as busca as destrói. Os próximos capítulos
detalham cada parte.
