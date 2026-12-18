# Inicialização e encerramento

`app/bootstrap.tcl` é carregado depois dos outros arquivos de `app/`. Nele, a
aplicação registra código para três momentos:

```tcl
# app/bootstrap.tcl

# cada interpretador: o principal e cada worker (HTTP e de jobs)
trails::on boot {
  file mkdir ./data/uploads/products
  ::myapp::load_settings
}

# uma vez, no processo principal, antes de atender
trails::on start {
  ::myapp::seed
  ${::trails::app::log}::info "pronto"
}

# cada interpretador, quando o servidor para
trails::on stop {
  ::myapp::flush_metrics
}
```

| Evento | Quando | Onde |
|---|---|---|
| `boot` | depois da configuração, do banco e dos arquivos de `app/`, antes das rotas | em cada interpretador: o principal, cada worker HTTP, cada thread de jobs, os testes e os comandos (`routes`, `user`, `jobs`) |
| `start` | antes de o servidor começar a atender | só no processo principal do servidor; não roda nos testes nem nos comandos |
| `stop` | quando o servidor para | em cada interpretador que rodou `boot` no servidor |

- Os scripts rodam no namespace global, na ordem em que foram registrados.
- Pode haver vários de cada evento.
- Um erro em `boot` ou `start` impede a aplicação de subir; um erro em `stop`
  vai para o log, e os outros scripts de `stop` rodam mesmo assim.
- `stop` roda sempre que `boot` rodou: também quando `start` falha, e nos
  comandos (`user`, `jobs`).

## Para que serve cada um

- **boot**: o que cada interpretador precisa ter: pastas, caches locais,
  filtros de template, conexões a serviços externos.
- **start**: o que deve acontecer uma vez só: dados iniciais (o primeiro
  admin, produtos de demonstração), avisos, conferência de configuração.
- **stop**: fechar conexões, gravar o que estava em memória.

A loja de exemplo cria o admin a partir de `ADMIN_EMAIL` e `ADMIN_PASSWORD`
no `start`:

```tcl
trails::on start {
  if {[info exists ::env(ADMIN_EMAIL)]
      && ![::domain::User exists {lower(username) = lower(:u)} [dict create u $::env(ADMIN_EMAIL)]]} {
    [::trails::auth::create_user $::env(ADMIN_EMAIL) $::env(ADMIN_PASSWORD) admin] destroy
  }
}
```

## Sinais

O servidor para com `SIGTERM` (o `docker stop`, o systemd) ou `SIGINT`
(Ctrl+C):

1. para de aceitar conexões e termina as requisições em andamento;
2. as threads de jobs terminam o job em andamento e saem;
3. `stop` roda em cada interpretador;
4. o processo sai com código 0.

Em dev, o recarregador reinicia o servidor da mesma forma quando um arquivo
muda: os hooks `stop` e `boot` rodam a cada reinício.
