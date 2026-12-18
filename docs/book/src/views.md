# Views and templates

Templates live in `app/views` (or in `web.template.views`). Each one is
compiled once into a Tcl proc and cached; it is compiled again when it, or a
template it extends or includes, changes its modification time. Changing a
template does not require a restart, and rendering takes a fraction of a
millisecond.

```
app/views/
  templates/main.html          layout
  post/index.html              PostController, index action
  post/form.html               included by create.html and edit.html
  404.html  500.html  error.html
  mailers/postMailer/*.html    e-mails
```

`my render` without a body option uses `views/<controller>/<action>.html`.
With `-view name`, `views/<controller>/name.html`; with `-view /name`, from
the root. A name without `.html` gets the extension.

## Syntax

The default engine is [SimpleTemplater](https://github.com/mobilemindtech/tcl-simple-templater).

```html
<h1>{{post.title}}</h1>                     <!-- escaped -->
<div>{{post.body_html|safe}}</div>          <!-- not escaped -->

{% for c in comments %}
<p>{{loop.count}}. {{c.author}}: {{c.text}}</p>
{% endfor %}

{% if user %}
<a href="/logout">Log out</a>
{% else %}
<a href="/login">Log in</a>
{% endif %}

{% if not items %}
<p>Nothing here.</p>
{% endif %}

{% if post.status == "draft" %}
<span class="badge">draft</span>
{% endif %}
```

- `{{a.b}}` reads the key `b` of the dict `a`; `{{list.0}}`, an item of a
  list.
- `if` accepts `== != < > <= >= in ni` and `not`.
- The tags can be anywhere in a line, several in one line:
  `<p>{% for t in tags %}<span>{{t}}</span> {% endfor %}</p>`. A tag alone in
  its line leaves no line in the page.
- A value can be a string, for its filters: `{{"css/app.css"|asset}}`.
- Values are escaped; `|safe` turns that off for trusted HTML.
- `{% elif %}` does not exist: use an `{% if %}` in the `{% else %}`.

## Layouts and includes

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

The paths of `extends` and `include` are relative to the template file. A
template can extend another that also extends one: a `simple.html` extends
`main.html` and only changes the navigation, for example.

## What templates get

- the model passed in `-model`;
- `controller`, `action`, `base` (the controller's path), `prefix` (the path
  without the trailing slash) and `env`;
- `csrf_field` (the hidden input with the token, for `{{csrf_field|safe}}`
  in each form) and `csrf_token` (see [CSRF](auth.md#csrf));
- `t`, the tree of translations of the current locale
  (`{{t.welcome.title}}`), `locale` (the locale of the request) and
  `locales` (those the site offers; see [Internationalization](i18n.md));
- the filters `asset`, `integrity` ([Assets](#assets)) and `pager`
  ([Pages of a list](#pages-of-a-list));
- `flash`, the messages of the [flash](sessions.md#flash)
  (`{{flash.notice}}`);
- the dict of `view_context`, when the controller has that method
  (see [Controllers](controllers.md#view_context)).

```html
<h1>{{t.welcome.title}}</h1>
<html lang="{{locale}}">
```

## Filters

Besides `safe`, the templates have the filters of
[Internationalization](i18n.md):

| Filter | |
|---|---|
| `{{order.status\|t:"status."}}` | translates a key built from the value, with a prefix (`status.pending`) |
| `{{order.total\|number:"2"}}` | a number in the locale's format, with 2 decimals (`1.234,50` in pt-BR) |
| `{{order.created_at\|date}}` | a date (in seconds) in `format.date` of the locale |
| `{{order.created_at\|datetime}}` | a date and time in `format.datetime` |

Templates do not call procs: anything else (money with a currency, a value
that depends on the user) is formatted in the controller or the service.

```tcl
method show {req} {
  set p [$productService get [my param $req id]]
  if {$p eq ""} { return [my not_found] }
  my render -model [dict create product [$productService view $p]]
}
```

## Assets

The filter `asset` gives the URL of a file of `/public` with a version, the
start of the hash of its content:

```html
<link rel="stylesheet" href="{{"css/app.css"|asset}}">
<!-- /public/css/app.css?v=3f2a9c01d4 -->
<script src="{{"js/app.js"|asset}}" integrity="{{"js/app.js"|integrity}}"></script>
```

An answer of `/public` asked with the version of the file it serves goes with
`Cache-Control: public, max-age=31536000, immutable`: the browser keeps it
for a year and does not even ask again. A new content gives a new version,
so a new URL. Without the version (or with an old one), the files are served
as before, with `ETag` and `Last-Modified`.

```yaml
web:
  assets:
    host: https://cdn.example.com   # a CDN in front of /public
    max_age: 31536000
```

`integrity` gives `sha256-...`, for
[Subresource Integrity](https://developer.mozilla.org/docs/Web/Security/Subresource_Integrity).
In code: `::trails::assets::path css/app.css` (`my asset css/app.css` in a
controller). A file that is not found keeps its URL without a version, and
a warning in dev.

## Pages of a list

The filter `pager` makes the links of a page of
[pagination](controllers.md#pagination):

```html
{% for p in page.items %}<li>{{p.name}}</li>{% endfor %}
{{page|pager|safe}}
```

It writes Bootstrap's classes (`pagination`, `page-item`, `page-link`), and
nothing when there is only one page.

## Error pages

The error pages listed in `web.template.errors` (`404.html`, `500.html`...) get
`status`, `message`, `path` and `env` (and `error` in dev), plus `t`,
`locale` and `locales`, so they can be translated as well.

## Another engine

```yaml
web:
  template:
    render:
      file: ::myengine::render_file     # {file context}
      text: ::myengine::render_text     # {text context}
```

## Outside a controller

```tcl
::trails::views::render post/show {post {title Hi}}
::trails::views::render_text {Hi {{name}}} {name Ana}
```
