# AI: Claude (Anthropic Messages API) in the application.
#
# plugins:
#   ai:
#     api_key: ${ANTHROPIC_API_KEY}  # or empty: the environment variables
#                                    # ANTHROPIC_API_KEY or ANTHROPIC_AUTH_TOKEN
#     model: claude-opus-5-5
#     max_tokens: 16000
#     effort: ""                     # low, medium, high, xhigh, max ("" : of the model)
#     fallbacks: default             # another model answers a refusal ("" : off)
#     cache: true                    # prompt caching of the request
#     timeout: 600                   # seconds of one request
#     max_retries: 2                 # 429, 5xx, 529 and network errors
#     max_turns: 10                  # requests of one ask with tools
#     console: true                  # "ask the AI" in the console page
#     ca_file: ""                    # the CAs of https ("" : those of the system)
#
#   ::trails::ai::ask "Summarize: $text"
#   ::trails::ai::ask $question -system "You answer about the shop" -effort low
#   ::trails::ai::ask $text -schema {{"type":"object","properties":{...}}}   ;# a dict
#   ::trails::ai::ask $q -on_text {apply {{t} { puts -nonewline $t }}}       ;# streaming
#
# Tools: Tcl commands Claude may call while it answers
#   ::trails::ai::tool stock -description "Units in stock of a product" \
#     -schema {{"type":"object","properties":{"sku":{"type":"string"}},"required":["sku"]}} \
#     -command {apply {{input} { ::domain::Product stock_of [dict get $input sku] }}}
#   ::trails::ai::ask "Is there a blue mug?" -tools stock
#
# The requests stream (SSE), so a long answer is no timeout. A command:
#   ./app.tcl ai ?env? "a question"
::trails::plugins::define ai {
  version 0.1
  description "Claude in the application: ask, tools, streaming"
  defaults {
    api_key "" base_url https://api.anthropic.com model claude-opus-5-5
    max_tokens 16000 effort "" fallbacks default cache true timeout 600
    max_retries 2 max_turns 10 console true ca_file ""
  }
  http {
    ::trails::ai::Tls
    list
  }
  commands {
    ai {args} {
      ::trails::ai::cli {*}$args
    }
  }
}

namespace eval ::trails::ai {

  package require http
  package require json
  package require json::write

  # https: the certificate of the server is checked, with the CAs of the
  # system (tls does not find them alone)
  proc Tls {} {
    if {[catch {package require tls}]} { return }
    set ca [::trails::plugins::option ai ca_file]
    if {$ca eq ""} {
      foreach f {/etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt
                 /etc/ssl/cert.pem /etc/ssl/ca-bundle.pem /usr/local/etc/openssl/cert.pem} {
        if {[file readable $f]} { set ca $f; break }
      }
    }
    set cmd [list ::tls::socket -autoservername true -require 1]
    if {$ca ne ""} { lappend cmd -cafile $ca }
    ::http::register https 443 $cmd
  }

  namespace export ask tool tools

  variable log [logger::init ::trails::ai]
  variable Version 2026-10-21
  # name -> {description schema command required}
  variable Tools {}
  # tests: cmd url headers body ondata -> {status headers body}
  variable Transport ""
  variable Seq 0

  proc opt {key} { ::trails::plugins::option ai $key }

  # ---- tools

  # A tool: -description, -schema (JSON Schema of the input), -command (a
  # command prefix called with the input, a dict; its result goes to Claude)
  proc tool {name args} {
    variable Tools
    if {![regexp {^[a-zA-Z0-9_-]{1,64}$} $name]} {
      return -code error -errorcode {TRAILS AI ARGS} "bad tool name \"$name\""
    }
    set o [dict merge {-description "" -schema {{"type":"object","properties":{}}} -command ""} $args]
    if {[dict get $o -command] eq ""} {
      return -code error -errorcode {TRAILS AI ARGS} "tool $name needs -command"
    }
    if {[catch {json::json2dict [dict get $o -schema]} schema]} {
      return -code error -errorcode {TRAILS AI ARGS} "tool $name: -schema is not JSON: $schema"
    }
    dict set Tools $name [dict create description [dict get $o -description] \
      schema [dict get $o -schema] command [dict get $o -command] \
      required [dict getdef $schema required {}]]
    return $name
  }

  proc tools {} {
    variable Tools
    dict keys $Tools
  }

  # ---- ask

  # Ask Claude. Returns the text of the answer (-schema: the dict of the
  # JSON; -full: a dict text data stop_reason usage model messages).
  # Options: -system -model -max_tokens -effort -schema -tools -max_turns
  # -on_text CMD (streaming of the text) -messages (the "messages" of a -full
  # result before: the conversation goes on) -cache -full
  proc ask {prompt args} {
    # compact JSON (json::write is global: as it was at the end)
    set ind [json::write indented]
    set ali [json::write aligned]
    json::write indented 0
    json::write aligned 0
    try {
      return [Ask $prompt {*}$args]
    } finally {
      json::write indented $ind
      json::write aligned $ali
    }
  }

  proc Ask {prompt args} {
    variable Tools
    variable log
    set o [dict merge [dict create -system "" -model [opt model] -max_tokens [opt max_tokens] \
             -effort [opt effort] -schema "" -tools {} -max_turns [opt max_turns] \
             -on_text "" -messages {} -cache [opt cache] -full 0] $args]
    foreach t [dict get $o -tools] {
      if {![dict exists $Tools $t]} {
        return -code error -errorcode {TRAILS AI ARGS} "unknown tool \"$t\""
      }
    }
    set messages [dict get $o -messages]
    lappend messages [json::write object role [Str user] content [Str $prompt]]
    set usage {}
    set turns 0
    while 1 {
      if {[incr turns] > [dict get $o -max_turns]} {
        return -code error -errorcode {TRAILS AI TURNS} "ai: more than [dict get $o -max_turns] turns with tools"
      }
      set r [Call [Body $o $messages] [dict get $o -on_text] [dict get $o -model]]
      dict for {k v} [dict get $r usage] {
        if {[string is entier -strict $v]} { dict incr usage $k $v }
      }
      lappend messages [json::write object role [Str assistant] \
                          content [json::write array {*}[dict get $r blocks]]]
      set stop [dict get $r stop_reason]
      if {$stop eq "refusal"} {
        return -code error -errorcode [list TRAILS AI REFUSAL [dict get $r refusal]] \
          "ai: the model declined to answer[expr {[dict get $r refusal] ne "" ? " ([dict get $r refusal])" : ""}]"
      }
      if {$stop ne "tool_use"} { break }
      lappend messages [json::write object role [Str user] \
                          content [json::write array {*}[RunTools [dict get $r tool_uses]]]]
    }
    if {$stop eq "max_tokens"} {
      ${log}::warn "ai: the answer was cut at max_tokens ([dict get $o -max_tokens])"
    }
    set text [dict get $r text]
    set data ""
    if {[dict get $o -schema] ne "" && $stop ne "max_tokens"} {
      set data [json::json2dict $text]
    }
    if {[string is true -strict [dict get $o -full]]} {
      return [dict create text $text data $data stop_reason $stop usage $usage \
                model [dict get $r model] messages $messages]
    }
    expr {[dict get $o -schema] ne "" ? $data : $text}
  }

  # Run the tools of an answer: a tool_result block for each
  proc RunTools {uses} {
    variable Tools
    variable log
    set results {}
    foreach u $uses {
      lassign $u id name input
      set err 0
      if {![dict exists $Tools $name]} {
        set out "unknown tool $name"
        set err 1
      } elseif {[catch {json::json2dict $input} in]} {
        set out "INVALID_JSON: the input of the tool is not valid JSON, call it again"
        set err 1
      } elseif {[llength [set miss [lmap k [dict get $Tools $name required] {
                  expr {[dict exists $in $k] ? [continue] : $k}}]]]} {
        set out "missing fields: [join $miss {, }]"
        set err 1
      } elseif {[catch {{*}[dict get $Tools $name command] $in} out]} {
        ${log}::warn "ai: tool $name: $out"
        set err 1
      }
      set fields [list type [Str tool_result] tool_use_id [Str $id] content [Str $out]]
      if {$err} { lappend fields is_error true }
      lappend results [json::write object {*}$fields]
    }
    return $results
  }

  # The JSON of a request
  proc Body {o messages} {
    variable Tools
    set model [dict get $o -model]
    set f [list model [Str $model] max_tokens [dict get $o -max_tokens] stream true]
    if {[dict get $o -system] ne ""} {
      lappend f system [Str [dict get $o -system]]
    }
    lappend f messages [json::write array {*}$messages]
    if {[llength [dict get $o -tools]]} {
      set ts {}
      foreach name [dict get $o -tools] {
        set t [dict get $Tools $name]
        lappend ts [json::write object name [Str $name] description [Str [dict get $t description]] \
                      input_schema [dict get $t schema] eager_input_streaming true]
      }
      lappend f tools [json::write array {*}$ts]
    }
    set oc {}
    if {[dict get $o -effort] ne ""} { lappend oc effort [Str [dict get $o -effort]] }
    if {[dict get $o -schema] ne ""} {
      lappend oc format [json::write object type [Str json_schema] schema [dict get $o -schema]]
    }
    if {[llength $oc]} { lappend f output_config [json::write object {*}$oc] }
    if {[string is true -strict [dict get $o -cache]]} {
      lappend f cache_control {{"type":"ephemeral"}}
    }
    if {[Fallbacks $model]} { lappend f fallbacks [Str [opt fallbacks]] }
    json::write object {*}$f
  }

  # The fallback of refusals: the models that have it
  proc Fallbacks {model} {
    expr {[opt fallbacks] ne "" && [regexp {^claude-(fable-5-[12]|mythos-5-[12]|opus-5(-5)?|sonnet-5-5)$} $model]}
  }

  proc Str {s} { json::write string $s }

  # ---- the request

  proc Headers {model} {
    variable Version
    set h [list content-type application/json anthropic-version $Version accept-encoding identity]
    set key [opt api_key]
    if {$key eq ""} { set key [expr {[info exists ::env(ANTHROPIC_API_KEY)] ? $::env(ANTHROPIC_API_KEY) : ""}] }
    if {$key ne ""} {
      lappend h x-api-key $key
    } elseif {[info exists ::env(ANTHROPIC_AUTH_TOKEN)] && $::env(ANTHROPIC_AUTH_TOKEN) ne ""} {
      lappend h authorization "Bearer $::env(ANTHROPIC_AUTH_TOKEN)"
    } else {
      return -code error -errorcode {TRAILS AI CONFIG} \
        "ai: no credentials: set ANTHROPIC_API_KEY (or plugins.ai.api_key)"
    }
    if {[Fallbacks $model]} { lappend h anthropic-beta server-side-fallback-2026-07-01 }
    return $h
  }

  # One request (streaming), with the retries. A dict: blocks (the JSON of
  # the content), text, tool_uses {id name input}, stop_reason, refusal,
  # usage, model
  proc Call {body ontext model} {
    variable log
    variable Seq
    set url "[string trimright [opt base_url] /]/v1/messages"
    set headers [Headers $model]
    set attempt 0
    while 1 {
      set st ::trails::ai::S[incr Seq]
      array set $st {buf "" event "" data {} blocks {} stop_reason "" refusal "" usage {} model "" emitted 0 error ""}
      set ${st}(ontext) $ontext
      set t [clock milliseconds]
      try {
        set res [Post $url $headers $body [list ::trails::ai::Feed $st]]
        lassign $res status rheaders rbody
        if {$status == 200} {
          Feed $st "\n\n"
          if {[set ${st}(error)] ne ""} {
            lassign [set ${st}(error)] type msg
            set retry [expr {$type in {overloaded_error api_error rate_limit_error} && ![set ${st}(emitted)]}]
            set fail [list $type "ai: $type: $msg" $retry ""]
          } elseif {[set ${st}(stop_reason)] eq ""} {
            set fail [list incomplete "ai: the stream ended before the answer" [expr {![set ${st}(emitted)]}] ""]
          } else {
            set r [Result $st]
            ::trails::events::emit ai.request [dict merge [dict create model [dict get $r model] \
              ms [expr {[clock milliseconds] - $t}] stop_reason [dict get $r stop_reason]] [dict get $r usage]]
            return $r
          }
        } else {
          set type http_$status
          set msg [string range $rbody 0 300]
          catch {
            set e [json::json2dict $rbody]
            set type [dict get $e error type]
            set msg [dict get $e error message]
          }
          set fail [list $type "ai: $status $type: $msg" [expr {$status in {408 409 429 500 502 503 504 529}}] \
                      [dict getdef $rheaders retry-after ""]]
        }
      } trap {TRAILS AI NET} {err} {
        set fail [list network $err [expr {![set ${st}(emitted)]}] ""]
      } finally {
        unset -nocomplain $st
      }
      lassign $fail type msg retry after
      ::trails::events::emit ai.failed [dict create model $model type $type]
      if {!$retry || [incr attempt] > [opt max_retries]} {
        return -code error -errorcode [list TRAILS AI $type] $msg
      }
      set wait [expr {[string is double -strict $after] ? int($after * 1000)
                      : int(min(8000, 500 * 2 ** ($attempt - 1)) * (0.75 + rand() / 2))}]
      ${log}::warn "$msg: again in $wait ms ($attempt/[opt max_retries])"
      after $wait
    }
  }

  # POST: {status headers body}; ondata gets the bytes of the body as they come
  proc Post {url headers body ondata} {
    variable Transport
    if {$Transport ne ""} {
      return [{*}$Transport $url $headers $body $ondata]
    }
    set hs {}
    foreach {k v} $headers {
      if {$k ne "content-type"} { lappend hs $k $v }
    }
    set id [incr ::trails::ai::Seq]
    set ::trails::ai::Off($id) 0
    try {
      set tok [::http::geturl $url -method POST -type application/json -headers $hs \
                 -query [encoding convertto utf-8 $body] -binary 1 -keepalive 0 \
                 -timeout [expr {int([opt timeout] * 1000)}] \
                 -progress [list ::trails::ai::Progress $id $ondata]]
    } on error {err} {
      unset -nocomplain ::trails::ai::Off($id)
      return -code error -errorcode {TRAILS AI NET} "ai: $err"
    }
    try {
      if {[::http::status $tok] ne "ok"} {
        return -code error -errorcode {TRAILS AI NET} \
          "ai: [::http::status $tok] [::http::error $tok]"
      }
      set status [::http::ncode $tok]
      set data [::http::data $tok]
      set meta {}
      foreach {k v} [::http::meta $tok] { dict set meta [string tolower $k] $v }
      if {$status == 200} {
        # what the progress did not give
        {*}$ondata [string range $data $::trails::ai::Off($id) end]
      }
      return [list $status $meta [encoding convertfrom utf-8 $data]]
    } finally {
      unset -nocomplain ::trails::ai::Off($id)
      ::http::cleanup $tok
    }
  }

  proc Progress {id ondata tok total current} {
    upvar #0 $tok state
    if {![info exists state(body)] || [catch {::http::ncode $tok} code] || $code != 200} { return }
    set off $::trails::ai::Off($id)
    if {[string length $state(body)] > $off} {
      set ::trails::ai::Off($id) [string length $state(body)]
      {*}$ondata [string range $state(body) $off end]
    }
  }

  # ---- the stream (server-sent events)

  # Bytes of the stream: the complete lines are events
  proc Feed {st bytes} {
    upvar #0 $st s
    append s(buf) $bytes
    while {[set i [string first \n $s(buf)]] >= 0} {
      set line [string trimright [encoding convertfrom utf-8 [string range $s(buf) 0 $i-1]] \r]
      set s(buf) [string range $s(buf) $i+1 end]
      if {$line eq ""} {
        if {[llength $s(data)]} {
          Event $st [join $s(data) \n]
        }
        set s(event) ""
        set s(data) {}
      } elseif {[string match data:* $line]} {
        lappend s(data) [string trimleft [string range $line 5 end] " "]
      } elseif {[string match event:* $line]} {
        set s(event) [string trim [string range $line 6 end]]
      }
    }
  }

  proc Event {st json} {
    upvar #0 $st s
    set d [json::json2dict $json]
    switch -- [dict getdef $d type ""] {
      message_start {
        set m [dict get $d message]
        set s(model) [dict getdef $m model ""]
        set s(usage) [dict getdef $m usage {}]
      }
      content_block_start {
        set i [dict get $d index]
        set b [dict get $d content_block]
        set type [dict get $b type]
        switch -- $type {
          text { set blk [dict create type text text ""] }
          thinking { set blk [dict create type thinking thinking "" signature ""] }
          tool_use { set blk [dict create type tool_use id [dict get $b id] name [dict get $b name] json ""] }
          default {
            # another block (redacted thinking, a fallback...): as it came
            set blk [dict create type $type raw [RawField $json content_block]]
          }
        }
        dict set s(blocks) $i $blk
      }
      content_block_delta {
        set i [dict get $d index]
        set delta [dict get $d delta]
        switch -- [dict get $delta type] {
          text_delta {
            set t [dict get $delta text]
            dict set s(blocks) $i text "[dict get $s(blocks) $i text]$t"
            if {$s(ontext) ne ""} {
              set s(emitted) 1
              {*}$s(ontext) $t
            }
          }
          thinking_delta {
            dict set s(blocks) $i thinking "[dict get $s(blocks) $i thinking][dict get $delta thinking]"
          }
          signature_delta {
            dict set s(blocks) $i signature "[dict get $s(blocks) $i signature][dict get $delta signature]"
          }
          input_json_delta {
            dict set s(blocks) $i json "[dict get $s(blocks) $i json][dict get $delta partial_json]"
          }
        }
      }
      message_delta {
        set delta [dict get $d delta]
        if {[dict getdef $delta stop_reason ""] ni {"" null}} {
          set s(stop_reason) [dict get $delta stop_reason]
        }
        set det [dict getdef $delta stop_details {}]
        if {$det ni {"" null} && [dict getdef $det category ""] ni {"" null}} {
          set s(refusal) [dict get $det category]
        }
        set s(usage) [dict merge $s(usage) [dict getdef $d usage {}]]
      }
      error {
        set e [dict get $d error]
        set s(error) [list [dict getdef $e type error] [dict getdef $e message ""]]
      }
    }
  }

  # The answer of a stream
  proc Result {st} {
    upvar #0 $st s
    set blocks {}
    set text ""
    set uses {}
    foreach i [lsort -integer [dict keys $s(blocks)]] {
      set b [dict get $s(blocks) $i]
      switch -- [dict get $b type] {
        text {
          append text [dict get $b text]
          lappend blocks [json::write object type [Str text] text [Str [dict get $b text]]]
        }
        thinking {
          lappend blocks [json::write object type [Str thinking] thinking [Str [dict get $b thinking]] \
                            signature [Str [dict get $b signature]]]
        }
        tool_use {
          set input [string trim [dict get $b json]]
          if {$input eq ""} { set input "{}" }
          lappend uses [list [dict get $b id] [dict get $b name] $input]
          # the input as it came (the types of JSON stay), unless it is not JSON
          set echo [expr {[catch {json::json2dict $input}] ? "{}" : $input}]
          lappend blocks [json::write object type [Str tool_use] id [Str [dict get $b id]] \
                            name [Str [dict get $b name]] input $echo]
        }
        default {
          lappend blocks [dict get $b raw]
        }
      }
    }
    set usage {}
    dict for {k v} $s(usage) {
      if {[string is entier -strict $v]} { dict set usage $k $v }
    }
    dict create blocks $blocks text $text tool_uses $uses stop_reason $s(stop_reason) \
      refusal $s(refusal) usage $usage model $s(model)
  }

  # ---- raw JSON: the text of a value, as it is

  # The text of the value of a key of the object of the JSON
  proc RawField {json key} {
    set i [Skip $json [expr {[string first "\{" $json] + 1}]]
    while {[string index $json $i] eq "\""} {
      set e [ValueEnd $json $i]
      set k [json::json2dict "\[[string range $json $i $e-1]\]"]
      set i [Skip $json [expr {[Skip $json $e] + 1}]]
      set e [ValueEnd $json $i]
      if {[lindex $k 0] eq $key} { return [string range $json $i $e-1] }
      set i [Skip $json $e]
      if {[string index $json $i] eq ","} { set i [Skip $json [expr {$i + 1}]] }
    }
    return null
  }

  proc Skip {json i} {
    while {[string is space -strict [string index $json $i]]} { incr i }
    return $i
  }

  # The index after the value that starts at i
  proc ValueEnd {json i} {
    set c [string index $json $i]
    if {$c eq "\""} { return [StringEnd $json $i] }
    if {$c eq "\{" || $c eq "\["} {
      set depth 0
      while {[regexp -start $i -indices {["\{\}\[\]]} $json m]} {
        set i [lindex $m 0]
        switch -- [string index $json $i] {
          "\"" { set i [StringEnd $json $i]; continue }
          "\{" - "\[" { incr depth }
          default {
            if {[incr depth -1] == 0} { return [expr {$i + 1}] }
          }
        }
        incr i
      }
      return [string length $json]
    }
    if {[regexp -start $i -indices {[,\}\]\s]} $json m]} { return [lindex $m 0] }
    return [string length $json]
  }

  proc StringEnd {json i} {
    incr i
    while {[regexp -start $i -indices {["\\]} $json m]} {
      set i [lindex $m 0]
      if {[string index $json $i] eq "\\"} { incr i 2; continue }
      return [expr {$i + 1}]
    }
    return [string length $json]
  }

  # ---- the command and the console

  # ./app.tcl ai ?-model M? ?-effort E? ?-system S? question...
  proc cli {args} {
    set o {}
    while {[string match -* [lindex $args 0]] && [llength $args] > 1} {
      set args [lassign $args k v]
      dict set o $k $v
    }
    set q [join $args " "]
    if {$q eq ""} {
      puts stderr "usage: ./app.tcl ai ?env? ?-model M? ?-effort E? ?-system S? QUESTION"
      exit 2
    }
    Tls
    fconfigure stdout -buffering none
    ask $q {*}$o -on_text {apply {{t} { puts -nonewline $t }}}
    puts ""
  }

  # Tcl for the console: the code of a request, with the models of the app
  proc console_code {prompt {code ""}} {
    set models {}
    foreach c [lsort [info commands ::domain::*]] {
      if {[info object isa class $c] && ![catch {::trails::domain::fields $c} fs]} {
        lappend models "$c: [join [lmap f $fs {
          set ty ""
          catch {set ty [::trails::domain::field_type $c $f]}
          expr {$ty ne "" ? "$f ($ty)" : $f}
        }] {, }]"
      }
    }
    set system [string cat \
      "You write Tcl 9 code for the console of a Trails web application. The code runs in the server, " \
      "with the application loaded; puts goes to the page and the value of the last command is the result.\n" \
      "Models (TclOO classes of tcldb): ::M get ID (an object or empty), " \
      "::M find {sql condition with :names} ?params dict? (the first or empty), " \
      "::M find_all ?{condition} params? ?-orderby FIELD? ?-limit N? (a list of objects), " \
      "::M count ?{condition} params?, ::M exists {condition} params; conditions use the field names. " \
      "An object: \$obj prop FIELD (read), \$obj prop FIELD VALUE (change), \$obj update (save the changes), " \
      "\$obj delete, \$obj destroy (always destroy the objects you get). " \
      "In raw SQL the columns end with _ (the field name is the column name_). " \
      "Raw SQL: \$::tcldb::ds select|select_one|exec {SQL with :names} ?params dict?.\n" \
      "Models of this application:\n" [join $models \n] "\n" \
      "Answer with the Tcl code only: no Markdown fences, no explanation outside comments. " \
      "Prefer reading to changing data; when the code changes data, say so in a comment at the top."]
    set q $prompt
    if {[string trim $code] ne ""} {
      append q "\n\nThe code in the editor now:\n$code"
    }
    set out [ask $q -system $system]
    regsub {^\s*```[a-zA-Z]*\n} $out "" out
    regsub {\n```\s*$} $out "" out
    string trim $out
  }
}
