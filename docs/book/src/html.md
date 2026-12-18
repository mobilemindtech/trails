# HTML in Tcl

For those who prefer not to use templates, `::trails::html` has a command for
each tag. It is already available in controllers and in `app/views/*.tcl`.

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

## Rules

```
tag ?-attribute value ...? ?- text?
tag ?-attribute value ...? ?script?
```

- `- text` is the content, escaped.
- A script runs in the caller's scope: variables, loops and commands work as
  usual. The tags called inside it go into the outer tag.
- A tag called on its own returns its HTML.
- Attribute values are escaped.
- Boolean attributes (`checked`, `disabled`, `selected`, `required`...) are
  written without a value when true and left out when false:
  `input -type checkbox -checked $ok`.
- An empty attribute is left out, except `value`, `alt`, `data-*` and
  `aria-*`.

| Command | |
|---|---|
| `t text ...` | escaped text, in between other tags |
| `raw html` | HTML as it is |
| `comment text` | `<!-- -->` |
| `capture script` | the HTML of a script, inside another one |
| `document ?-title -lang -css -js -head -body-attrs? script` | the whole page |
| `tag name ...` | a tag without its own command (`source`, `time`, which are already Tcl commands) |
| `csrf req` | the hidden input with the request's CSRF token, in a `form` |

```tcl
p { t "Read "; a -href /docs - "the documentation"; t " first." }
```

The `t` command here writes text; to translate a key in a controller, use
`my t` (see [Internationalization](i18n.md)).

## Layout

A layout is a proc:

```tcl
# app/views/layout.tcl
proc ::layout {title body} {
  document -title $title -css /public/app.css {
    nav { a -href / - Home }
    main { uplevel 1 $body }
  }
}
```

```tcl
my render -html [::layout Posts {
  h1 - Posts
}]
```

## Inside a template

`capture` generates a piece of HTML that can go into a template with `|safe`.
The admin panel of the example shop does this: the cards and the table in
Tcl, inside the templates' layout.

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
