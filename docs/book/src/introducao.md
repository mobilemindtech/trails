# Trails

Trails é um framework web MVC para Tcl 9, no estilo do Rails: convenções no
lugar de configuração, um gerador de código e uma aplicação que roda com um
único comando.

```tcl
namespace eval ::controllers {
  oo::class create HelloController {
    Controller {}

    # GET /hello/greet?name=Ana
    method greet {req} {
      my render -text "Olá, [my param $req name mundo]"
    }
  }
}
```

Uma aplicação Trails tem:

- **controllers**: classes TclOO cujos métodos públicos são ações, com rotas
  a partir do nome; com `scaffold true`, um CRUD completo em HTML e JSON;
- **models**: classes ligadas a tabelas, com consultas, relações, transações
  e JSON;
- **services**: a lógica de negócio de um model, com validação;
- **views**: templates HTML, ou HTML escrito em Tcl;
- **migrations** em SQL, aplicadas na subida em desenvolvimento;
- **autenticação** com usuários no banco, papéis por rota ou por ação e
  segundo fator (Google Authenticator);
- **injeção de dependências**: services e mailers entregues a quem pede;
- **e-mails** com templates HTML e texto, por SMTP;
- **jobs** em segundo plano, com novas tentativas e agendamento periódico;
- **hooks** de inicialização e encerramento;
- **websockets** em controllers;
- **testes** que fazem requisições sem servidor.

## Sobre o que ele é feito

Trails junta bibliotecas que também podem ser usadas sozinhas:

| Biblioteca | Papel |
|---|---|
| [tfast](https://github.com/mobilemindtech/tfast) | servidor HTTP/1.1 com threads, rotas, middlewares e websockets, compilado com o [tjit](https://github.com/mobilemindtech/tjit) |
| [tcldb](https://github.com/mobilemindtech/tcldb) | pool de conexões tdbc, models, SQL e migrations |
| [sjson](https://github.com/mobilemindtech/tcl-sjson) | JSON com templates de tipos |
| [tools](https://github.com/mobilemindtech/tcl-tools) | `Props`, a base dos models e controllers |
| [SimpleTemplater](https://github.com/mobilemindtech/tcl-simple-templater) | templates HTML |

Os bancos suportados são SQLite, MySQL e PostgreSQL (drivers do tdbc).

## Este livro

[Primeiros passos](primeiros-passos.md) cria uma aplicação do zero. Os
capítulos seguintes tratam de cada parte; a [Referência](referencia.md) junta
comandos, opções e métodos numa página.

O código está em [github.com/mobilemindtech/trails](https://github.com/mobilemindtech/trails).
O [exemplo](exemplo.md) é uma loja virtual pequena, em
[trails-app](https://github.com/mobilemindtech/trails-app).
