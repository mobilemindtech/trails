# Jobs

Jobs são tarefas em segundo plano, guardadas na tabela `trails_jobs` do banco:
enviar um e-mail, gerar um relatório, limpar dados velhos. Um job que falha é
tentado de novo, e um job pode rodar periodicamente.

## Definir

```tcl
# app/jobs/SendReceipt.tcl
namespace eval ::jobs {
  oo::class create SendReceipt {
    ::trails::jobs::Job {
      queue mail            ;# padrão: default
      retries 5             ;# tentativas ao todo; padrão: 3
      inject {OrderService}
    }
    method perform {order_id} {
      set order [$orderService detail $order_id]
      ...
    }
  }
}
```

`./app.tcl generate job SendReceipt` cria o arquivo.

## Enfileirar

```tcl
::trails::jobs::enqueue SendReceipt 42                 ;# assim que possível
::trails::jobs::enqueue SendReceipt 42 -in 300         ;# daqui a 5 minutos
::trails::jobs::enqueue SendReceipt 42 -at $epoch      ;# num momento
::trails::jobs::enqueue SendReceipt 42 -queue urgent   ;# noutra fila
```

As opções vêm no fim, depois dos argumentos: um argumento que seja `-in` não é
confundido com a opção. Os argumentos são valores guardados no banco: passe
ids, não objetos. O job lê o que precisa quando roda.

## Periódicos

```tcl
oo::class create CleanCarts {
  ::trails::jobs::Job {
    every 3600              ;# segundos
    inject {CartService}
  }
  method perform {} {
    $cartService cleanup 30
  }
}
```

Ao subir, existe sempre um agendamento de cada job periódico (e um só, mesmo
com o servidor e `./app.tcl jobs` subindo juntos); depois de cada execução, o
próximo é marcado para `every` segundos depois. Um job periódico que esgota as
tentativas não para: fica para o próximo período, com o erro guardado.

## Falhas

Um erro em `perform` agenda uma nova tentativa depois de 15 s, 60 s,
135 s... (tentativas² × 15 s). Depois de `retries` tentativas ao todo, o job
fica `failed`, com o último erro guardado.

Um job em `running` há mais de `jobs.timeout` segundos (padrão 600) é dado como
morto (o processo caiu no meio) e volta para a fila; os workers conferem isso a
cada minuto. Um job que demora mais que isso roda de novo: mantenha os jobs
curtos, ou aumente o `timeout`. Cada worker só muda as linhas que ele pegou.

## Quem roda

```yaml
jobs:
  mode: thread       # padrão
  workers: 1         # threads do modo thread
  poll: 1            # segundos entre olhadas na tabela quando não há jobs
  keep_done: false   # guarda as linhas dos jobs concluídos
  timeout: 600       # segundos até um job em execução ser dado como morto
```

| Modo | |
|---|---|
| `thread` | threads dentro do processo do servidor (padrão fora dos testes) |
| `process` | nenhuma no servidor: rode `./app.tcl jobs` num processo à parte |
| `inline` | `enqueue` roda o job na hora (padrão nos testes) |
| `off` | os jobs são guardados e nada os roda |

As threads de jobs carregam a aplicação como os workers HTTP (com o hook
`boot`) e param junto com o servidor, terminando o job em andamento.

Com `process`, rode quantos processos quiser, de todas as filas ou de
algumas:

```sh
./app.tcl jobs                    # todas as filas
./app.tcl jobs work mail urgent   # só estas
./app.tcl jobs prod               # noutro ambiente
```

Cada job é pego por um só worker (uma atualização condicional no banco), então
processos e threads podem dividir a mesma tabela.

## Administrar

```sh
./app.tcl jobs list               # pendentes, em execução e falhos
./app.tcl jobs failed             # os falhos, com o erro
./app.tcl jobs retry 12           # um falho volta para a fila
./app.tcl jobs retry all
./app.tcl jobs clear              # apaga os falhos e os concluídos
```

## Nos testes

No modo `inline`, `enqueue` roda o job na hora: o efeito já está lá quando o
teste confere. Para testar a fila, mude o modo e rode os jobs à mão:

```tcl
test receipt_queued {} -setup {
  config set jobs mode thread
} -body {
  ::trails::jobs::enqueue SendReceipt 42
  set before [llength [mails]]
  ::trails::testing::run_jobs           ;# roda os que estão no prazo
  expr {[llength [mails]] - $before}
} -cleanup {
  config set jobs mode inline
} -result 1
```
