# HTML em Tcl

Para quem prefere não usar templates, `::trails::html` tem um comando para cada
tag. Ele já está disponível nos controllers e em `app/views/*.tcl`.

```tcl
method index {req} {
  set posts [my service list]
  my render -html [document -title Posts -css /public/app.css {
    h1 - Posts
    ul -class list {
      foreach p $posts {
        li { a -href /post/[$p prop id] - [$p prop title] }
      }
    }
  }]
}
```

## Regras

```
tag ?-atributo valor ...? ?- texto?
tag ?-atributo valor ...? ?script?
```

- `- texto` é o conteúdo, escapado.
- Um script roda no escopo de quem chamou: variáveis, laços e comandos
  funcionam normalmente. As tags chamadas dentro dele entram na tag de fora.
- Uma tag chamada sozinha devolve o seu HTML.
- Os valores dos atributos são escapados.
- Atributos booleanos (`checked`, `disabled`, `selected`, `required`...) saem
  sem valor quando verdadeiros e somem quando falsos:
  `input -type checkbox -checked $ok`.
- Um atributo vazio some, menos `value`, `alt`, `data-*` e `aria-*`.

| Comando | |
|---|---|
| `t texto ...` | texto escapado, no meio de outras tags |
| `raw html` | HTML como está |
| `comment texto` | `<!-- -->` |
| `capture script` | o HTML de um script, dentro de outro |
| `document ?-title -lang -css -js -head -body-attrs? script` | a página inteira |
| `tag nome ...` | uma tag sem comando próprio (`source`, `time`, que já são comandos Tcl) |
| `csrf req` | o input escondido com o token CSRF da requisição, num `form` |

```tcl
p { t "Leia "; a -href /docs - "a documentação"; t " antes." }
```

## Layout

Um layout é uma proc:

```tcl
# app/views/layout.tcl
proc ::layout {title body} {
  document -title $title -css /public/app.css {
    nav { a -href / - Início }
    main { uplevel 1 $body }
  }
}
```

```tcl
my render -html [::layout Posts {
  h1 - Posts
}]
```

## Dentro de um template

`capture` gera um pedaço de HTML que pode ir para um template com `|safe`. O
painel do admin da loja de exemplo faz assim: os cartões e a tabela em Tcl,
dentro do layout dos templates.

```tcl
method index {req} {
  set counts [dict create Produtos [$productService count] Pedidos [$orderService count]]
  set content [capture {
    div -class row {
      dict for {label n} $counts {
        div -class col { div -class fs-2 - $n; div - $label }
      }
    }
  }]
  my render -model [dict create content $content]
}
```

```html
{% extends ../templates/main.html %}
{% block body %}
{{content|safe}}
{% endblock %}
```
