# Desenvolvimento e produção

## Em desenvolvimento

```sh
./app.tcl dev
```

- O servidor reinicia quando um arquivo `.tcl` de `app/` (ou do próprio
  Trails, em `.tcl/trails`) muda. Templates não precisam de reinício: são lidos
  a cada requisição. `-no-reload` desliga o recarregador.
- As migrations pendentes são aplicadas na subida (`auto_migrate`).
- E-mails vão para o log; jobs rodam numa thread do servidor.
- As páginas de erro mostram a pilha do erro.

## Em produção

```sh
./app.tcl migrate prod
./app.tcl prod                 # ou: ./app.tcl serve prod, ou TRAILS_ENV=prod ./app.tcl serve
```

`./app.tcl serve` sem ambiente recusa subir, para não rodar em dev por
descuido (com a pilha dos erros nas páginas e segredos de desenvolvimento).

### Lista de conferência

- `auth.secret` de uma variável de ambiente, com 32 caracteres ou mais:
  `openssl rand -base64 48`.
- `auth.secure_cookie: true` quando o site está em HTTPS.
- Senhas do banco e do SMTP em variáveis (`${DB_PASSWORD}`), nunca no YAML.
- `web.server.workers` de acordo com os núcleos e o banco: cada worker abre
  até `pool_size` conexões.
- Middlewares `security_headers` (com `nosniff`, e uma `csp`) e
  `origin_check`; `rate_limit` nas rotas de API, no cadastro e nas que mudam o
  segundo fator.
- `permit` nos controllers de scaffold, e `allowed-methods` com `post` nas
  ações que mudam dados.
- O CSRF ligado (o padrão), com `{{csrf_field|safe}}` em todo formulário.
- Os campos `session_version` e `totp_step` no model de usuários.
- `log.level: info` e `web.server.log` para o access log.

### Atrás de um proxy

O tfast fala HTTP/1.1 sem TLS. Em produção, ponha um nginx, Caddy ou um balanceador na
frente, terminando o TLS:

```nginx
location / {
  proxy_pass http://127.0.0.1:5151;
  proxy_set_header Host $host;
  proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
  proxy_http_version 1.1;
  proxy_set_header Upgrade $http_upgrade;       # websockets
  proxy_set_header Connection "upgrade";
}
```

Com `rate_limit` atrás de um proxy, conte pelo cabeçalho do proxy
(`key`), senão todos os clientes parecem um só.

### systemd

```ini
[Unit]
Description=loja
After=network.target

[Service]
WorkingDirectory=/srv/loja
ExecStart=/srv/loja/app.tcl prod
EnvironmentFile=/srv/loja/.env
Restart=on-failure
User=loja

[Install]
WantedBy=multi-user.target
```

`systemctl stop` manda `SIGTERM`: o servidor termina as requisições e os jobs
em andamento, roda os hooks `stop` e sai (veja
[Inicialização e encerramento](ciclo-de-vida.md)).

### Jobs num processo à parte

Com `jobs.mode: process`, o servidor não roda jobs; rode um ou mais
processos:

```ini
ExecStart=/srv/loja/app.tcl jobs prod
```

### Banco

SQLite serve bem para sites pequenos, com os padrões de WAL e `immediate`
(veja [Configuração](configuracao.md#sqlite-com-vários-workers)). Para mais
escrita concorrente, ou mais de uma máquina, use MySQL ou PostgreSQL: basta
trocar a seção `datasource.prod`. As migrations em SQL precisam ser
compatíveis com o banco escolhido.

## Instalar o Trails no sistema

No repositório do Trails:

```sh
make check-deps     # confere tjit, tcllib, tdbc, libcrypto...
make install        # em [info library]/trails; LIBDIR=... e DESTDIR=... mudam o destino
```

Com o Trails instalado, uma aplicação não precisa de `.tcl/trails`.
