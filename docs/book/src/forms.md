# Forms and validation

Two pieces work together:

- **bind** reads the form (or the JSON) and converts each field to the
  model's type;
- the **validator** checks the values with rules declared in the model, or
  with standalone rules for forms without a model.

## Rules in the model

The rules go in the `validate` key of `ActiveRecord`:

```tcl
oo::class create Product {
  ActiveRecord {
    table_name product
    fields {
      id          {{id_ int key}}
      name        {{name_ string}}
      sku         {{sku_ string}}
      price_cents {{price_cents_ int}}
      stock       {{stock_ int}}
    }
    validate {
      name        {required {max_length 120} {label {the name}}}
      sku         {{format {^[A-Z0-9-]+$}} {unique -nocase}}
      price_cents {required {min 0 -message {invalid price}}}
      stock       {required {min 0} {label labels.stock}}
    }
  }
}
```

The services' `create`, `update` and `save` check, in this order:

1. the type of each field: an `int` field only accepts whole numbers,
   `double` accepts numbers, `bool` accepts yes or no;
2. the `validate` rules;
3. the service's `validate` method, for what depends on other tables or on
   business rules.

The errors of the three steps come together, one per field, in the `TRAILS
VALIDATION` error. The scaffold answers 422 with them; in your own
controller:

```tcl
try {
  set p [$productService create [my bind $req]]
} trap {TRAILS VALIDATION} {err opts} {
  set errors [lindex [dict get $opts -errorcode] 2]   ;# {field message ...}
  return [my render -status 422 -view create -model [dict create item [my bind $req] errors $errors]]
}
```

The generator already writes a `validate` block with `max_length 255` on
`string` fields, and `date`/`datetime` on date fields.

## Rules

An empty value passes every rule except `required` and `accepted`. Add
`required` when the field is mandatory.

| Rule | |
|---|---|
| `required` | not empty (spaces do not count) |
| `accepted` | a checked box (terms of use) |
| `int`, `number`, `bool` | a whole number, a number, yes/no |
| `date`, `datetime` | `YYYY-MM-DD`, `YYYY-MM-DD HH:MM(:SS)`; dates that do not exist are rejected |
| `email` | an address, without a name and without commas |
| `url` | `http://` or `https://` |
| `{min N}`, `{max N}` | limits of a number |
| `{length MIN MAX}`, `{min_length N}`, `{max_length N}` | the length of the text |
| `{format REGEX}` | matches the expression |
| `{in LIST}`, `{not_in LIST}` | one of the values, or none of them |
| `{confirm FIELD}` | equal to another field (password and confirmation) |
| `{unique ?-nocase?}` | no other row with the value (models only; the entity itself does not count) |
| `{check CMD}` | `CMD value values` returns true when it is valid |
| `{label TEXT}` | the name of the field in the messages |

Any rule accepts `-message TEXT`. An application rule:

```tcl
::trails::validation::register cpf ::shop::valid_cpf "{label} is not a valid CPF"
# then: validate { cpf {required cpf} }
```

`::shop::valid_cpf value ?args? values` returns true when the value is
valid.

## Messages

The messages come from the locale of the request (see
[Internationalization](i18n.md)). Trails ships them in English and in
Brazilian Portuguese, under the `validation.<rule>` keys; the application
changes any of them in `app/i18n/<locale>.yaml`. `{label}` is the name of the
field; `{0}`, `{1}`... are the arguments of the rule; `{values}` is the list
of `in`.

```yaml
# app/i18n/en.yaml
validation:
  required: "please fill in {label}"
  min: "{label} must be at least {0}"
  unique: "{label} is already in use"
labels:
  email: e-mail
  stock: the stock
```

A message is chosen in this order: `-message` of the rule,
`validation.messages` in `application.yaml` (the same for every locale), the
key `validation.<rule>` of the locale, the message given to `register`, and
the built-in one.

```yaml
# application.yaml
validation:
  messages:
    required: "{label} is required"
  labels:
    email: e-mail
```

The name of a field comes from `{label ...}` in the rule, from
`validation.labels` in `application.yaml`, from the key `labels.<field>` of
the locale or, without any of these, from the field itself (`first_name`
becomes "first name").

A `-message` or a `{label ...}` can also be a key of the messages, such as
`{label labels.price}` or `-message errors.price`: when the locale has the
key, its text is used; otherwise the text is used as it is.

## Forms without a model

`check` returns the errors (an empty dict when everything is fine); `assert`
raises `TRAILS VALIDATION`:

```tcl
set errors [::trails::validation::check $values {
  name      {required {label {the name}}}
  email     {required email {label e-mail}}
  password  {required {min_length 8} {label {the password}}}
  password2 {{confirm password -message {the passwords do not match}}}
}]

::trails::validation::assert $values $rules
```

The rules of a model also apply to a dict, as in the shop's checkout:

```tcl
set info [::trails::domain::bind ::domain::Order $form -permit {name email address city zip}]
::trails::validation::assert $info [::trails::validation::rules_of ::domain::Order]
```

## Bind

`my bind $req` reads the request's form or JSON and returns a dict with the
model's fields, already in their types:

```tcl
method save {req} {
  set values [my bind $req -permit {name description stock active}]
  ...
}
```

- Only the fields in `-permit` go in; without it, those of the controller's
  `permit` option; without either, all fields except the key. A field in
  `-permit` that the model does not have is an error.
- `-model Class`: the model; the default is the controller's (the `domain`
  option, the service's domain or `::domain::<Name>`).
- `-into entity`: puts the values into the entity as well.

The conversions:

| Type | |
|---|---|
| `string` | without spaces at the ends |
| `int` | `" 007 "` becomes `7` |
| `double` | `59,90` becomes `59.90` |
| `bool` | `on`, `true`, `yes`, `1` become `1`; `off`, `false`, `no`, `0` become `0`. In a form, an unchecked box (which the browser does not send) becomes `0` |
| `datetime` | `2026-01-31T10:00` (HTML's `datetime-local`) becomes `2026-01-31 10:00:00` |

A value that does not convert stays as it came: validation reports the
error, and the form shows back what the user typed.

Outside a controller: `::trails::domain::bind Class values ?-permit
LIST? ?-checkboxes 0|1?`.
