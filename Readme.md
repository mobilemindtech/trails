# Trails: Tcl on Rails

Trails é um framework web MVC para Tcl 9, no estilo do Rails: convenções no
lugar de configuração, gerador de código e uma aplicação que sobe com um
comando.

**Documentação completa: [mobilemindtech.github.io/trails](https://mobilemindtech.github.io/trails/)**

- controllers TclOO com rotas a partir dos nomes, e CRUD completo com `scaffold`;
- models com consultas, relações, transações e JSON; migrations em SQL;
- services com validação e injeção de dependências;
- views em templates ou em HTML escrito em Tcl;
- autenticação no banco, papéis por rota ou ação, segundo fator (TOTP);
- e-mails com templates, jobs em segundo plano, websockets;
- hooks de inicialização e encerramento, parada limpa com SIGTERM;
- testes que fazem requisições sem servidor.

Roda sobre o [tfast](https://github.com/mobilemindtech/tfast) (servidor
HTTP com threads), o [tcldb](https://github.com/mobilemindtech/tcldb)
(SQLite, MySQL, PostgreSQL), o [sjson](https://github.com/mobilemindtech/tcl-sjson)
e o [SimpleTemplater](https://github.com/mobilemindtech/tcl-simple-templater).

## Um gosto

```sh
./app.tcl generate scaffold Post title:string body:text published:bool
./app.tcl dev                     # http://localhost:5151/post
```

Um controller:

```tcl
namespace eval ::controllers {
  oo::class create PostController {
    Controller {
      scaffold true                     ;# index, show, create, save, edit, update, delete
      roles {* admin index {} show {}}  ;# leitura pública; o resto, admin
      inject {{mail PostMailer}}
    }

    # GET /post/published
    method published {req} {
      my render -model [dict create posts [$postService list {published = 1} {} -orderby {id desc}]]
    }
  }
}
```

Um service, com validação:

```tcl
namespace eval ::services {
  oo::class create PostService {
    Service {}
    method validate {post} {
      if {[$post prop title] eq ""} {
        ::trails::services::invalid {title "o título é obrigatório"}
      }
    }
  }
}
```

Um job periódico e um e-mail em segundo plano:

```tcl
namespace eval ::jobs {
  oo::class create Digest {
    ::trails::jobs::Job { every 86400 inject {PostService} }
    method perform {} { ... }
  }
}

::trails::mail::later PostMailer published $post_id
```

Rotas e middlewares no `application.yaml`:

```yaml
web:
  server: {port: 5151, workers: 4}
  middlewares:
    - security_headers
    - {path: /api, use: "rate_limit limit 100 per 60"}
  routes:
    - path: /api
      roles: '*'
      routes:
        - {path: /posts, handler: ::api::posts}
```

E um teste:

```tcl
test create_post {} -setup reset_database -body {
  dict get [request POST /post -form {title Olá body Texto}] status
} -result 303
```

## Exemplo

O [trails-app](https://github.com/mobilemindtech/trails-app) é uma loja virtual
pequena: contas, admin com 2FA, produtos com imagem, carrinho, checkout,
e-mails e jobs.

## Desenvolvimento do Trails

```
make deps          clona tfast, tcldb, tcl-sjson, tcl-tools e tcl-simple-templater em .deps
make check-deps    confere os pacotes (tjit, tcllib, tdbc, libcrypto...)
make test          roda os testes (TEST=html.test para alguns arquivos)
make install       instala em [info library]/trails (LIBDIR=..., DESTDIR=...)
mdbook serve docs/book   o livro, em http://localhost:3000
```

O CI roda os testes com Tcl 9.0 e 9.1 e publica o livro no GitHub Pages.

## Licença

[Apache 2.0](LICENSE)
