# AI

The plugin `ai` brings Claude (the Anthropic Messages API) into the
application: a question in a service, a JSON with a schema, a conversation
with tools that call Tcl, an answer streamed as it is written.

```yaml
plugins:
  ai:
    api_key: ${ANTHROPIC_API_KEY}  # or empty: the environment variables
                                   # ANTHROPIC_API_KEY or ANTHROPIC_AUTH_TOKEN
    model: claude-opus-5-5
    max_tokens: 16000
    effort: ""                     # low, medium, high, xhigh, max ("" : the model's)
    fallbacks: default             # another model answers when one declines ("" : off)
    cache: true                    # prompt caching
    timeout: 600                   # seconds of one request
    max_retries: 2                 # 429, 5xx, 529 and network errors
    max_turns: 10                  # requests of one ask with tools
    console: true                  # "Ask the AI" in the console page
    ca_file: ""                    # the CAs of https ("" : those of the system)
```

## Asking

```tcl
set summary [::trails::ai::ask "Summarize in one sentence: $text"]

::trails::ai::ask $question -system "You answer questions about the shop" -effort low
```

`ask` returns the text. Its options: `-system`, `-model`, `-max_tokens`,
`-effort`, `-schema`, `-tools`, `-max_turns`, `-on_text`, `-messages`,
`-cache`, `-full`.

### JSON with a schema

With `-schema` (a JSON Schema), the answer is JSON of that shape, returned as
a dict:

```tcl
set p [::trails::ai::ask "Extract the product: $text" -schema {
  {"type":"object","properties":{"name":{"type":"string"},"price":{"type":"number"}},
   "required":["name","price"],"additionalProperties":false}
}]
dict get $p price
```

### Streaming

The requests are always streamed (no timeout on a long answer); `-on_text`
gets each piece of text as it arrives:

```tcl
::trails::ai::ask $q -on_text {apply {{t} { puts -nonewline $t }}}
```

### Tools

A tool is a Tcl command Claude may call while it answers. `ask` runs the
loop: Claude asks for a tool, trails runs the command with the input (a
dict), sends the result back, and so on until the answer.

```tcl
::trails::ai::tool stock -description "Units in stock of a product, by name" \
  -schema {{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}} \
  -command {apply {{input} {
    set p [::domain::Product find {name = :n} [dict create n [dict get $input name]]]
    if {$p eq ""} { return "no such product" }
    try { $p prop stock } finally { $p destroy }
  }}}

::trails::ai::ask "Do you have the Tcl mug?" -tools stock
```

An error of the command goes back to Claude as an error of the tool, which
it can tell the user about or try again. `-max_turns` (default 10) limits the
requests of one `ask`.

### A conversation

`-full 1` returns a dict: `text`, `data` (of `-schema`), `stop_reason`,
`usage` (tokens), `model` and `messages`. Give `messages` back with
`-messages` to go on with the same conversation:

```tcl
set r [::trails::ai::ask "Suggest a name for a mug" -full 1]
set r [::trails::ai::ask "Shorter" -messages [dict get $r messages] -full 1]
```

## Errors

The errors have the error code `TRAILS AI <type>`:

| Error code | When |
|---|---|
| `TRAILS AI CONFIG` | no API key |
| `TRAILS AI REFUSAL <category>` | the model declined (and the fallback too) |
| `TRAILS AI TURNS` | more than `-max_turns` requests with tools |
| `TRAILS AI rate_limit_error`, `overloaded_error`, `http_503`... | the API, after the retries |
| `TRAILS AI network` | the connection, after the retries |

Rate limits (429), overload (529), server errors and network errors are
tried again `max_retries` times, waiting what the API asks (`retry-after`) or
a growing delay.

## In the terminal and in the console

```sh
./app.tcl ai "How do I paginate with tcldb?"
./app.tcl ai prod -effort low "Explain this error: ..."
```

In the [console](console.md), *Ask the AI* writes Tcl for what you ask, with
the models of the application, into the editor; you review and run it.

## Costs and data

Each request is billed by Anthropic by its tokens; `trails_ai_tokens_total`
of the [observability](observability.md) plugin counts them per model, and
the event `ai.request` has the usage of each request. What you send to
`ask` (and the results of the tools) goes to the API: do not send data the
users of the application have not agreed to share.
