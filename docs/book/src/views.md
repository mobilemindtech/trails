# Views e templates

Os templates ficam em `app/views` (ou em `web.template.views`). Cada um é
compilado uma vez para uma proc do Tcl e guardado; é compilado de novo
quando ele, ou um template que ele estende ou inclui, muda de data. Mudar um
template não exige reiniciar, e renderizar custa uma fração de milissegundo.

```
app/views/
  templates/main.html          layout
  post/index.html              PostController, ação index
  post/form.html               incluído por create.html e edit.html
  404.html  500.html  error.html
  mailers/postMailer/*.html    e-mails
```

`my render` sem opção de corpo usa `views/<controller>/<ação>.html`. Com
`-view nome`, `views/<controller>/nome.html`; com `-view /nome`, a partir da
raiz. Um nome sem `.html` ganha a extensão.

## Sintaxe

O motor padrão é o [SimpleTemplater](https://github.com/mobilemindtech/tcl-simple-templater).

```html
<h1>{{post.title}}</h1>                     <!-- escapado -->
<div>{{post.body_html|safe}}</div>          <!-- sem escapar -->

{% for c in comments %}
<p>{{loop.count}}. {{c.author}}: {{c.text}}</p>
{% endfor %}

{% if user %}
<a href="/logout">Sair</a>
{% else %}
<a href="/login">Entrar</a>
{% endif %}

{% if not items %}
<p>Nada aqui.</p>
{% endif %}

{% if post.status == "draft" %}
<span class="badge">rascunho</span>
{% endif %}
```

- `{{a.b}}` lê a chave `b` do dict `a`; `{{lista.0}}`, um item de lista.
- Os `if` aceitam `== != < > <= >= in ni` e `not`.
- As tags `{% for %}`, `{% if %}`, `{% else %}` e `{% end... %}` ficam em
  linhas próprias.
- Os valores são escapados; `|safe` desliga isso para HTML confiável.

## Layouts e includes

```html
<!-- app/views/templates/main.html -->
<!doctype html>
<html>
  <head><title>{% block title %}Blog{% endblock %}</title></head>
  <body>
    <main>{% block body %}{% endblock %}</main>
  </body>
</html>
```

```html
<!-- app/views/post/show.html -->
{% extends ../templates/main.html %}
{% block title %}{{post.title}}{% endblock %}
{% block body %}
<h1>{{post.title}}</h1>
{% include comments.html %}
{% endblock %}
```

Os caminhos de `extends` e `include` são relativos ao arquivo do template.
Um template pode estender outro que também estende: um `simple.html` estende
`main.html` e só troca a navegação, por exemplo.

## O que os templates recebem

- o model passado em `-model`;
- `controller`, `action`, `base` (o path do controller), `prefix` (o path
  sem a barra final) e `env`;
- `csrf_field` (o input escondido com o token, para `{{csrf_field|safe}}`
  em cada formulário) e `csrf_token` (veja [CSRF](auth.md#csrf));
- o dict de `view_context`, quando o controller tem esse método
  (veja [Controllers](controllers.md#view_context)).

Monte nos controllers ou services os valores já formatados (datas,
dinheiro): os templates não chamam procs.

```tcl
method show {req} {
  set p [$productService get [my param $req id]]
  if {$p eq ""} { return [my not_found] }
  my render -model [dict create product [$productService view $p]]
}
```

## Outro motor

```yaml
web:
  template:
    render:
      file: ::myengine::render_file     # {arquivo contexto}
      text: ::myengine::render_text     # {texto contexto}
```

## Fora de um controller

```tcl
::trails::views::render post/show {post {title Oi}}
::trails::views::render_text {Oi {{name}}} {name Ana}
```
