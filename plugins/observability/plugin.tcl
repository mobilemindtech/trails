# Observability: metrics (Prometheus), health checks, traces and request
# logs, and a page with the numbers of the site.
#
# plugins:
#   observability:
#     metrics_path: /metrics      # Prometheus text format
#     metrics_token: ${METRICS_TOKEN}   # Bearer token of the scraper; without
#                                 # it, /metrics answers only to localhost
#     health_path: /health        # alive: always 200
#     ready_path: /ready          # ready: the database and the checks (503)
#     path: /observability        # the page (roles); "" turns it off
#     roles: admin
#     log_requests: false         # a JSON line per request in the log
#     slow_ms: 1000               # a warning for slower requests (0: none)
#     buckets: [5, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000]  # ms
#     keep_requests: 100          # the last requests, with their SQL (0: none)
#     keep_errors: 100            # different errors, with their stack (0: none)
#     keep_sql: 300               # different statements of SQL (0: none)
#
# The numbers are of the process: the workers (threads) add to the same
# counters. A check of the application, for /ready:
#   ::trails::plugins::observability::check smtp {::shop::smtp_up}
# Numbers of the application, in /metrics and in the page:
#   ::trails::plugins::observability::count shop_orders_total 1 {status paid}
#   ::trails::plugins::observability::gauge shop_carts 12
#   ::trails::plugins::observability::observe shop_payment_seconds 0.8
# Each request has a trace (W3C traceparent: the one received, or a new
# one): ctx trace_id, the header X-Trace-Id in the answer, and
# ::trails::plugins::observability::traceparent for the calls it makes.
::trails::plugins::define observability {
  version 0.1
  description "Metrics, health checks, traces and request logs"
  defaults {
    metrics_path /metrics metrics_token "" health_path /health ready_path /ready
    path /observability roles admin log_requests false slow_ms 1000
    buckets {5 10 25 50 100 250 500 1000 2500 5000 10000}
    keep_requests 100 keep_errors 100 keep_sql 300
  }
  http {
    ::trails::plugins::observability::routes
  }
}

namespace eval ::trails::plugins::observability {

  package require Thread

  variable log [logger::init ::trails::observability]
  # the request being answered in this thread
  variable Start ""
  variable Route ""
  variable SqlN 0
  variable SqlUs 0
  # (set by routes: read again, the file does not lose them)
  variable Buckets
  if {![info exists Buckets]} { set Buckets {} }
  # name -> cmd, for /ready
  variable Checks {}
  # the statements of the request: {start_us us ok sql}, the first MaxSpans
  variable Spans {}
  variable MaxSpans 50
  # its error, "" when none
  variable Failure ""
  # the queries of the plugin itself are not counted
  variable Quiet 0
  # the paths of the plugin: not in the last requests
  variable Own
  if {![info exists Own]} { set Own {} }

  proc opt {key} { ::trails::plugins::option observability $key }

  # A check of the application for /ready: cmd returns true when it is fine
  proc check {name cmd} {
    variable Checks
    dict set Checks $name $cmd
  }

  # ---- counting

  tsv::lock trails_obs {
    if {![tsv::exists trails_obs start]} { tsv::set trails_obs start [clock seconds] }
  }

  # The keys are lists: {http GET /product/:id 200}
  proc Incr {key {n 1}} { tsv::incr trails_obs $key $n }

  # SQL of this interpreter
  proc OnQuery {sql us ok} {
    variable SqlN
    variable SqlUs
    variable Quiet
    if {$Quiet} return
    incr SqlN
    incr SqlUs $us
    Incr [list sql [expr {$ok ? "ok" : "error"}]]
    Incr sql_us $us
    set text [Statement $sql]
    KeepSql $text $us $ok
    variable Start
    variable Spans
    variable MaxSpans
    if {$Start ne "" && [llength $Spans] < $MaxSpans} {
      lappend Spans [list [expr {max(0, [clock microseconds] - $us - $Start)}] $us $ok $text]
    }
  }
  ::tcldb::db::on_query ::trails::plugins::observability::OnQuery

  proc OnJob {result data} {
    set j [dict get $data job]
    Incr [list job $j $result]
    Incr [list job_us $j] [expr {int([dict get $data ms] * 1000)}]
    if {$result eq "failed"} {
      KeepError job $j [dict get $data error] [dict getdef $data stack ""] ""
    }
  }
  ::trails::events::on job.done {::trails::plugins::observability::OnJob done}
  ::trails::events::on job.failed {::trails::plugins::observability::OnJob failed}
  # Claude (the plugin ai): requests and tokens by model
  proc OnAi {data} {
    set m [dict get $data model]
    Incr [list ai $m requests]
    foreach k {input_tokens output_tokens cache_read_input_tokens cache_creation_input_tokens} {
      Incr [list ai $m $k] [dict getdef $data $k 0]
    }
  }
  ::trails::events::on ai.request ::trails::plugins::observability::OnAi
  ::trails::events::on ai.failed {apply {{d} { ::trails::plugins::observability::Incr [list ai [dict get $d model] failed] }}}
  ::trails::events::on mail.sent {apply {{d} { ::trails::plugins::observability::Incr {mail sent} }}}
  ::trails::events::on mail.failed {apply {{d} { ::trails::plugins::observability::Incr {mail failed} }}}

  # ---- the requests

  # Filter of every request (before the routes)
  proc Enter {req} {
    variable Start
    variable Route
    variable SqlN
    variable SqlUs
    # a request of before that did not get to the end (an answer of a
    # filter): it is not in flight anymore
    if {$Start ne ""} { Incr inflight -1 }
    set Start [clock microseconds]
    set Route ""
    set SqlN 0
    set SqlUs 0
    variable Spans {}
    variable Failure ""
    Incr inflight
    # W3C trace context: 00-TRACE-PARENT-FLAGS
    set tp [::tfast::req header $req traceparent]
    if {[regexp {^[0-9a-f]{2}-([0-9a-f]{32})-([0-9a-f]{16})-[0-9a-f]{2}$} $tp -> trace parent]
        && $trace ne [string repeat 0 32]} {
      set req [::tfast::req set $req trace_parent $parent]
    } else {
      set trace [Hex 16]
    }
    set req [::tfast::req set $req trace_id $trace]
    ::tfast::req set $req span_id [Hex 8]
  }

  # Middleware of every route (after the routing): the route
  proc RouteEnter {req} {
    variable Route
    set Route [dict get $req route]
    if {[string equal -nocase [::tfast::req header $req upgrade] websocket]} {
      # a websocket has no answer to count: it is not in flight
      variable Start
      Incr [list ws $Route]
      Incr inflight -1
      set Start ""
    }
    return $req
  }

  # Filter of every answer (errors too)
  proc Leave {req resp} {
    variable Start
    variable Route
    variable SqlN
    variable SqlUs
    variable log
    if {$Start eq ""} { return $resp }
    set us [expr {[clock microseconds] - $Start}]
    set Start ""
    Incr inflight -1
    set method [dict get $req method]
    set path [dict get $req path]
    set route [expr {$Route ne "" ? $Route : ([string match /public/* $path] ? "/public/*" : "(unmatched)")}]
    set status [dict get $resp status]
    Incr [list http $method $route $status]
    Incr [list http_us $method $route] $us
    Incr [list http_b $method $route [Bucket [expr {$us / 1000.0}]]]
    Minute $status $us
    set ms [format %.2f [expr {$us / 1000.0}]]
    set trace [::tfast::req get $req trace_id]
    if {[string is true -strict [opt log_requests]]} {
      ${log}::info [Json [dict create time [clock format [clock seconds] -format %Y-%m-%dT%H:%M:%SZ -gmt 1] \
        method $method path $path route $route status $status ms $ms sql $SqlN sql_ms [format %.2f [expr {$SqlUs / 1000.0}]] \
        trace_id $trace user [::tfast::req get $req user] ip [dict get $req remote]] {status ms sql sql_ms}]
    }
    KeepRequest $req $route $status $us $trace
    set slow [opt slow_ms]
    if {[string is double -strict $slow] && $slow > 0 && $ms > $slow} {
      ${log}::warn "slow: $method $path ${ms} ms ($SqlN queries, [format %.1f [expr {$SqlUs / 1000.0}]] ms of SQL) trace $trace"
    }
    if {$trace ne ""} {
      set resp [::tfast::resp header $resp X-Trace-Id $trace]
    }
    return $resp
  }

  # An error of a request (tfast on_error), before its answer
  proc OnError {req err opts} {
    variable Failure
    variable Route
    variable log
    set Failure $err
    set what "[dict get $req method] [expr {$Route ne "" ? $Route : [dict get $req path]}]"
    set trace [::tfast::req get $req trace_id]
    # (the stack is in the log of tfast)
    ${log}::error "error: $what: [lindex [split $err \n] 0] trace $trace"
    KeepError request $what $err [dict get $opts -errorinfo] $trace
  }

  # ---- what is kept, up to a limit, in the memory shared by the workers

  # A limit of the options: a number, 0 when it is not one
  proc Limit {key} {
    set n [opt $key]
    expr {[string is integer -strict $n] && $n > 0 ? $n : 0}
  }

  # SQL without its values: no data of anyone in the page, and the same
  # statement with other values is the same
  variable Statements {}
  proc Statement {sql} {
    variable Statements
    if {[dict exists $Statements $sql]} { return [dict get $Statements $sql] }
    if {$::tcldb::ds ne "" && [$::tcldb::ds driver] eq "mysql"} {
      # there "..." is a string too, and \' a quote in one
      set t [regsub -all {'(?:[^'\\]|''|\\.)*'|"(?:[^"\\]|""|\\.)*"} $sql ?]
    } else {
      set t [regsub -all {'(?:[^']|'')*'} $sql ?]
    }
    set t [regsub -all {(^|[^\w:$."`])[0-9]+(?:\.[0-9]+)?\M} $t {\1?}]
    set t [regsub -all {\(\s*([?]|:\w+)(?:\s*,\s*(?:[?]|:\w+))+\s*\)} $t {(\1, ...)}]
    set t [string range [string trim [regsub -all {\s+} $t { }]] 0 499]
    if {[dict size $Statements] >= 500} { set Statements {} }
    dict set Statements $sql $t
    return $t
  }

  # {count errors us max_us} of each statement; past the limit, "(other)"
  proc KeepSql {text us ok} {
    set max [Limit keep_sql]
    if {!$max} return
    tsv::lock trails_obs_sql {
      if {![tsv::exists trails_obs_sql $text] && [tsv::array size trails_obs_sql] >= $max} { set text (other) }
      if {![tsv::get trails_obs_sql $text v]} { set v {0 0 0 0} }
      lassign $v n e t m
      tsv::set trails_obs_sql $text [list [incr n] [expr {$e + !$ok}] [incr t $us] [expr {max($m, $us)}]]
    }
  }

  # The same error (place and message, whatever its numbers) is one, with a
  # count and its last stack. Past the limit, the one not seen for longer goes
  proc KeepError {kind where err stack trace} {
    set max [Limit keep_errors]
    if {!$max} return
    set line [string range [lindex [split $err \n] 0] 0 299]
    set key [list $kind $where [regsub -all {[0-9]+} $line N]]
    set now [clock seconds]
    tsv::lock trails_obs_err {
      if {[tsv::get trails_obs_err $key d]} {
        dict incr d count
      } else {
        if {[tsv::array size trails_obs_err] >= $max} {
          set old ""
          foreach {k v} [tsv::array get trails_obs_err] {
            if {$old eq "" || [dict get $v last] < $t} { set old $k; set t [dict get $v last] }
          }
          tsv::unset trails_obs_err $old
        }
        set d [dict create id [tsv::incr trails_obs_seq err] kind $kind where $where count 1 first $now]
      }
      set d [dict merge $d [dict create message $line last $now trace $trace stack [string range $stack 0 7999]]]
      tsv::set trails_obs_err $key $d
    }
  }

  # The last requests (a ring), with their statements of SQL
  proc KeepRequest {req route status us trace} {
    variable SqlN
    variable SqlUs
    variable Spans
    variable Failure
    variable Own
    set max [Limit keep_requests]
    if {!$max || $route in $Own || $route eq "/public/*"} return
    set id [tsv::incr trails_obs_seq req]
    # (without the query string, which can have tokens)
    tsv::set trails_obs_req [expr {$id % $max}] [dict create id $id time [clock seconds] \
      method [dict get $req method] path [string range [dict get $req path] 0 299] route $route status $status \
      us $us sql $SqlN sql_us $SqlUs trace $trace user [::tfast::req get $req user] \
      error [string range [lindex [split $Failure \n] 0] 0 299] spans $Spans]
  }

  # {requests errors us} of each of the last 60 minutes
  proc Minute {status us} {
    set m [expr {[clock seconds] / 60}]
    tsv::lock trails_obs_min {
      if {![tsv::get trails_obs_min $m v]} {
        foreach k [tsv::array names trails_obs_min] {
          if {$k <= $m - 60} { tsv::unset trails_obs_min $k }
        }
        set v {0 0 0}
      }
      lassign $v n e t
      tsv::set trails_obs_min $m [list [incr n] [expr {$e + ($status >= 500)}] [incr t $us]]
    }
  }

  # ---- numbers of the application

  # count NAME ?N? ?LABELS?: a counter (it only grows)
  proc count {name {n 1} {labels {}}} {
    if {![string is double -strict $n] || $n < 0} {
      return -code error -errorcode {TRAILS METRIC} "count $name: expected a number, 0 or more, but got \"$n\""
    }
    App counter $name $n $labels
  }

  # gauge NAME VALUE ?LABELS?: a value of now
  proc gauge {name value {labels {}}} { App gauge $name $value $labels }

  # observe NAME VALUE ?LABELS?: a measure, as seconds or bytes: its sum and count
  proc observe {name value {labels {}}} { App summary $name $value $labels }

  # describe NAME TEXT: the HELP of a number, in the file bootstrap.tcl
  variable Help {}
  proc describe {name text} {
    variable Help
    dict set Help $name $text
    return
  }

  # A label with many values (an id, an e-mail) would fill the memory
  variable MaxSeries 1000

  proc App {type name value labels} {
    variable MaxSeries
    variable log
    if {![regexp {^[a-zA-Z_:][a-zA-Z0-9_:]*$} $name] || [string match trails_* $name]} {
      return -code error -errorcode {TRAILS METRIC} "invalid name of metric \"$name\""
    }
    if {![string is double -strict $value] || $value != $value || abs($value) == Inf} {
      return -code error -errorcode {TRAILS METRIC} "$name: expected a number but got \"$value\""
    }
    # (0x10 is a number for Tcl, not for Prometheus)
    set value [expr {$value + 0}]
    if {[catch {dict size $labels}]} {
      return -code error -errorcode {TRAILS METRIC} "$name: labels must be a dict"
    }
    set text {}
    foreach k [lsort [dict keys $labels]] {
      if {![regexp {^[a-zA-Z_][a-zA-Z0-9_]*$} $k]} {
        return -code error -errorcode {TRAILS METRIC} "$name: invalid label \"$k\""
      }
      lappend text "$k=\"[Label [dict get $labels $k]]\""
    }
    set key [list $name [join $text ,]]
    set full 0
    tsv::lock trails_obs_app {
      if {[tsv::get trails_obs_seq type,$name was] && $was ne $type} {
        return -code error -errorcode {TRAILS METRIC} "$name is a $was, not a $type"
      }
      tsv::set trails_obs_seq type,$name $type
      if {![tsv::get trails_obs_app $key v]} {
        set v {0 0}
        if {[tsv::array size trails_obs_app] >= $MaxSeries} { set full 1 }
      }
      if {!$full} {
        lassign $v sum n
        tsv::set trails_obs_app $key [list [expr {$type eq "gauge" ? $value : $sum + $value}] [incr n]]
      }
    }
    if {$full && [tsv::incr trails_obs_seq full] == 1} {
      ${log}::warn "$MaxSeries series of the application: $name{[join $text ,]} and other new ones are not kept"
    }
    return
  }

  proc AppMetrics {} {
    variable Help
    set out {}
    set last ""
    foreach key [lsort [tsv::array names trails_obs_app]] {
      if {![tsv::get trails_obs_app $key v]} continue
      lassign $key name labels
      lassign $v sum n
      set type [tsv::get trails_obs_seq type,$name]
      if {$name ne $last} {
        if {[dict exists $Help $name]} {
          lappend out "# HELP $name [string map [list \\ \\\\ \n \\n] [dict get $Help $name]]"
        }
        lappend out "# TYPE $name $type"
        set last $name
      }
      set l [expr {$labels eq "" ? "" : "{$labels}"}]
      if {$type eq "summary"} {
        lappend out "${name}_sum$l $sum" "${name}_count$l $n"
      } else {
        lappend out "$name$l $sum"
      }
    }
    return $out
  }

  # The table of the jobs: {pending N running N failed N late SECONDS}, or
  # {} without jobs or without the table
  proc Queue {} {
    variable Quiet
    if {![::trails::database::active?] || ![llength [::trails::jobs::classes]]
        || [::trails::jobs::mode] eq "inline"} { return {} }
    set q {pending 0 running 0 failed 0 late 0}
    set Quiet 1
    try {
      set now [clock seconds]
      foreach row [$::tcldb::ds select {select status_, count(*), min(run_at_) from trails_jobs group by status_}] {
        lassign $row status n at
        dict set q $status $n
        if {$status eq "pending"} { dict set q late [expr {max(0, $now - $at)}] }
      }
    } on error {} {
      return {}
    } finally {
      set Quiet 0
    }
    return $q
  }

  proc Bucket {ms} {
    variable Buckets
    set i 0
    foreach b $Buckets {
      if {$ms <= $b} { return $i }
      incr i
    }
    return $i
  }

  proc Hex {n} {
    set s ""
    for {set i 0} {$i < $n} {incr i} { append s [format %02x [expr {int(rand() * 256)}]] }
    return $s
  }

  # The traceparent header for a call this request makes (another service)
  proc traceparent {req} {
    set trace [::tfast::req get $req trace_id]
    if {$trace eq ""} { set trace [Hex 16] }
    return "00-$trace-[Hex 8]-01"
  }

  # ---- the routes

  proc routes {} {
    variable Buckets
    set Buckets [lsort -real [opt buckets]]
    ::tfast::tfast register filter proc {enter ::trails::plugins::observability::Enter}
    ::tfast::tfast register filter proc {leave ::trails::plugins::observability::Leave}
    if {[llength [info commands ::tfast::http::on_error]]} {
      ::tfast::http::on_error ::trails::plugins::observability::OnError
    } else {
      variable log
      ${log}::warn "this tfast has no on_error: the errors of the requests are counted, not kept"
    }
    variable Own {}
    foreach k {health_path ready_path metrics_path} { lappend Own [opt $k] }
    ::tfast::tfast use * [dict create enter {req { ::trails::plugins::observability::RouteEnter $req }}]
    set routes {}
    if {[set p [opt health_path]] ne ""} {
      ::tfast::tfast get $p {req { ::tfast::render -json {{"status":"ok"}} }}
      lappend routes [dict create methods get path $p action health controller {} roles {}]
    }
    if {[set p [opt ready_path]] ne ""} {
      ::tfast::tfast get $p {req { ::trails::plugins::observability::ready }}
      lappend routes [dict create methods get path $p action ready controller {} roles {}]
    }
    if {[set p [opt metrics_path]] ne ""} {
      ::tfast::tfast get $p {req { ::trails::plugins::observability::metrics_action $req }}
      lappend routes [dict create methods get path $p action metrics controller {} roles {}]
    }
    if {[set p [string trimright [opt path] /]] ne ""} {
      set enter {}
      set roles {}
      if {[::trails::auth::enabled]} {
        set roles [::trails::auth::parse_roles [opt roles]]
        lappend enter [::trails::auth::require_middleware $roles]
      } else {
        lappend enter {req { ::trails::plugins::observability::Local $req }}
      }
      ::tfast::tfast get $p {*}$enter {req { ::trails::plugins::observability::page $req }}
      ::tfast::tfast get $p/data {*}$enter {req { ::tfast::render -json [::trails::plugins::observability::data] }}
      # one error (its stack) or request (its SQL): kind is error or request
      ::tfast::tfast get "$p/:kind/:id(\[0-9\]+)" {*}$enter {req { ::trails::plugins::observability::detail_action $req }}
      lappend Own $p $p/data "$p/:kind/:id(\[0-9\]+)"
      lappend routes [dict create methods get path $p/:kind/:id action observability.detail controller {} roles $roles]
      lappend routes [dict create methods get path $p action observability controller {} roles $roles] \
                     [dict create methods get path $p/data action observability.data controller {} roles $roles]
    }
    return $routes
  }

  proc Local {req} {
    if {[dict get $req remote] in {127.0.0.1 ::1 localhost}} { return $req }
    ::tfast::render -status 403 -text Forbidden
  }

  proc metrics_action {req} {
    set token [opt metrics_token]
    if {$token ne ""} {
      set h [::tfast::req header $req authorization]
      if {![regexp {^Bearer\s+(\S+)$} $h -> t] || ![::tfast::middleware::SecureEq $t $token]} {
        return [::tfast::render -status 401 -text Unauthorized -headers {WWW-Authenticate Bearer}]
      }
    } elseif {[dict get $req remote] ni {127.0.0.1 ::1 localhost}} {
      return [::tfast::render -status 403 -text "Forbidden: set metrics_token"]
    }
    ::tfast::render -status 200 -text [metrics] -headers {Content-Type {text/plain; version=0.0.4; charset=utf-8}}
  }

  # /ready: the database and the checks; 503 when one fails
  proc ready {} {
    variable Checks
    set checks {}
    if {[::trails::database::active?]} {
      dict set checks database {::trails::plugins::observability::DbUp}
    }
    set checks [dict merge $checks $Checks]
    set ok 1
    set parts {}
    dict for {name cmd} $checks {
      set t [clock microseconds]
      set good [expr {![catch {{*}$cmd} r] && [string is true -strict $r]}]
      set ms [format %.2f [expr {([clock microseconds] - $t) / 1000.0}]]
      if {!$good} { set ok 0 }
      lappend parts "[Str $name]:{\"status\":\"[expr {$good ? "ok" : "fail"}]\",\"ms\":$ms}"
    }
    ::tfast::render -status [expr {$ok ? 200 : 503}] \
      -json "{\"status\":\"[expr {$ok ? "ok" : "fail"}]\",\"checks\":{[join $parts ,]}}"
  }

  proc DbUp {} {
    $::tcldb::ds select_one {select 1}
    return 1
  }

  # ---- reading the counters

  proc Counters {} {
    set d {}
    foreach k [tsv::array names trails_obs] {
      dict set d $k [tsv::get trails_obs $k]
    }
    return $d
  }

  proc RssBytes {} {
    if {[catch {
      set fd [open /proc/self/status r]
      set text [read $fd]
      close $fd
    }]} { return "" }
    if {[regexp {VmRSS:\s+([0-9]+)\s+kB} $text -> kb]} { return [expr {$kb * 1024}] }
    return ""
  }

  proc Label {v} {
    string map [list \\ \\\\ \" \\\" \n \\n] $v
  }

  # The text format of Prometheus
  proc metrics {} {
    variable Buckets
    set c [Counters]
    set out {}
    set by {}
    set dur {}
    dict for {k v} $c {
      set parts $k
      switch -- [lindex $parts 0] {
        http { dict set by [lrange $parts 1 2] [lindex $parts 3] $v }
        http_b { dict set dur [lrange $parts 1 2] b[lindex $parts 3] $v }
        http_us { dict set dur [lrange $parts 1 2] us $v }
      }
    }
    lappend out "# HELP trails_http_requests_total HTTP requests answered" "# TYPE trails_http_requests_total counter"
    dict for {mr statuses} $by {
      lassign $mr m r
      dict for {s n} $statuses {
        lappend out "trails_http_requests_total{method=\"$m\",route=\"[Label $r]\",status=\"$s\"} $n"
      }
    }
    lappend out "# HELP trails_http_request_duration_seconds Time to answer" "# TYPE trails_http_request_duration_seconds histogram"
    dict for {mr d} $dur {
      lassign $mr m r
      set labels "method=\"$m\",route=\"[Label $r]\""
      set cum 0
      set i 0
      foreach b $Buckets {
        incr cum [dict getdef $d b$i 0]
        lappend out "trails_http_request_duration_seconds_bucket{$labels,le=\"[expr {$b / 1000.0}]\"} $cum"
        incr i
      }
      incr cum [dict getdef $d b$i 0]
      lappend out "trails_http_request_duration_seconds_bucket{$labels,le=\"+Inf\"} $cum"
      lappend out "trails_http_request_duration_seconds_sum{$labels} [expr {[dict getdef $d us 0] / 1e6}]"
      lappend out "trails_http_request_duration_seconds_count{$labels} $cum"
    }
    lappend out "# HELP trails_http_requests_in_flight Requests being answered" "# TYPE trails_http_requests_in_flight gauge" \
      "trails_http_requests_in_flight [expr {max(0, [dict getdef $c inflight 0])}]"
    lappend out "# HELP trails_sql_queries_total SQL statements" "# TYPE trails_sql_queries_total counter" \
      "trails_sql_queries_total{result=\"ok\"} [dict getdef $c {sql ok} 0]" \
      "trails_sql_queries_total{result=\"error\"} [dict getdef $c {sql error} 0]" \
      "# HELP trails_sql_duration_seconds_total Time in SQL" "# TYPE trails_sql_duration_seconds_total counter" \
      "trails_sql_duration_seconds_total [expr {[dict getdef $c sql_us 0] / 1e6}]"
    lappend out "# HELP trails_jobs_total Jobs run" "# TYPE trails_jobs_total counter"
    dict for {k v} $c {
      lassign $k kind j r
      if {$kind eq "job"} {
        lappend out "trails_jobs_total{job=\"[Label $j]\",result=\"$r\"} $v"
      }
    }
    set sum {}
    dict for {k v} $c {
      lassign $k kind j
      if {$kind eq "job_us"} {
        set n [expr {[dict getdef $c [list job $j done] 0] + [dict getdef $c [list job $j failed] 0]}]
        lappend sum "trails_job_duration_seconds_sum{job=\"[Label $j]\"} [expr {$v / 1e6}]" \
          "trails_job_duration_seconds_count{job=\"[Label $j]\"} $n"
      }
    }
    if {[llength $sum]} {
      lappend out "# HELP trails_job_duration_seconds Time of the jobs" "# TYPE trails_job_duration_seconds summary" {*}$sum
    }
    if {[llength [set q [Queue]]]} {
      lappend out "# HELP trails_jobs_queue Jobs in the table, by status" "# TYPE trails_jobs_queue gauge"
      foreach k {pending running failed} { lappend out "trails_jobs_queue{status=\"$k\"} [dict get $q $k]" }
      lappend out "# HELP trails_jobs_late_seconds How late the oldest due job is" "# TYPE trails_jobs_late_seconds gauge" \
        "trails_jobs_late_seconds [dict get $q late]"
    }
    lappend out "# HELP trails_mails_total Mails" "# TYPE trails_mails_total counter" \
      "trails_mails_total{result=\"sent\"} [dict getdef $c {mail sent} 0]" \
      "trails_mails_total{result=\"failed\"} [dict getdef $c {mail failed} 0]"
    lappend out "# HELP trails_ai_requests_total Requests to Claude" "# TYPE trails_ai_requests_total counter" \
      "# HELP trails_ai_tokens_total Tokens of Claude" "# TYPE trails_ai_tokens_total counter"
    dict for {k v} $c {
      lassign $k kind m r
      if {$kind ne "ai"} continue
      if {$r in {requests failed}} {
        lappend out "trails_ai_requests_total{model=\"[Label $m]\",result=\"[expr {$r eq "requests" ? "ok" : "failed"}]\"} $v"
      } elseif {[regexp {^(.*)_tokens$} $r -> kind]} {
        lappend out "trails_ai_tokens_total{model=\"[Label $m]\",kind=\"$kind\"} $v"
      }
    }
    lappend out "# HELP trails_process_start_time_seconds Start of the process" "# TYPE trails_process_start_time_seconds gauge" \
      "trails_process_start_time_seconds [dict getdef $c start 0]"
    if {[set rss [RssBytes]] ne ""} {
      lappend out "# HELP trails_process_resident_memory_bytes Resident memory" "# TYPE trails_process_resident_memory_bytes gauge" \
        "trails_process_resident_memory_bytes $rss"
    }
    lappend out "# HELP trails_info The application" "# TYPE trails_info gauge" \
      "trails_info{version=\"$::trails::version\",env=\"[::trails::configs::getenv]\",tcl=\"[info patchlevel]\"} 1"
    lappend out {*}[AppMetrics]
    return "[join $out \n]\n"
  }

  # ---- the page

  proc Str {s} {
    set s [string map [list \\ \\\\ \" \\\" \n \\n \r \\r \t \\t] $s]
    return "\"[regsub -all {[\x00-\x1f]} $s {}]\""
  }

  # JSON of a flat dict: the keys of nums are numbers
  proc Json {d {nums {}}} {
    set parts {}
    dict for {k v} $d {
      lappend parts "[Str $k]:[expr {$k in $nums && [string is double -strict $v] ? $v : [Str $v]}]"
    }
    return "{[join $parts ,]}"
  }

  # The upper bound of the bucket where a fraction of the counts falls
  proc Quantile {d q n} {
    variable Buckets
    if {$n == 0} { return 0 }
    set cum 0
    set i 0
    foreach b $Buckets {
      incr cum [dict getdef $d b$i 0]
      if {$cum >= $q * $n} { return $b }
      incr i
    }
    return [lindex $Buckets end]
  }

  # The numbers of the page, JSON
  proc data {} {
    set c [Counters]
    set routes {}
    set dur {}
    dict for {k v} $c {
      set parts $k
      switch -- [lindex $parts 0] {
        http {
          set key [lrange $parts 1 2]
          dict set routes $key count [expr {[dict getdef [dict getdef $routes $key {}] count 0] + $v}]
          if {[lindex $parts 3] >= 500} {
            dict set routes $key errors [expr {[dict getdef [dict getdef $routes $key {}] errors 0] + $v}]
          }
        }
        http_b { dict set dur [lrange $parts 1 2] b[lindex $parts 3] $v }
        http_us { dict set dur [lrange $parts 1 2] us $v }
      }
    }
    set rows {}
    set total 0
    set errors 0
    dict for {key r} $routes {
      lassign $key m route
      set n [dict get $r count]
      set e [dict getdef $r errors 0]
      incr total $n
      incr errors $e
      set d [dict getdef $dur $key {}]
      lappend rows [Json [dict create method $m route $route count $n errors $e \
        avg_ms [format %.2f [expr {$n ? [dict getdef $d us 0] / 1000.0 / $n : 0}]] \
        p50_ms [Quantile $d 0.5 $n] p95_ms [Quantile $d 0.95 $n] p99_ms [Quantile $d 0.99 $n]] \
        {count errors avg_ms p50_ms p95_ms p99_ms}]
    }
    set jobs {}
    dict for {k v} $c {
      lassign $k kind j r
      if {$kind ne "job"} continue
      if {$r eq "done"} {
        set failed [dict getdef $c [list job $j failed] 0]
        set n [expr {$v + $failed}]
        lappend jobs [Json [dict create job $j done $v failed $failed \
          avg_ms [format %.2f [expr {$n ? [dict getdef $c [list job_us $j] 0] / 1000.0 / $n : 0}]]] {done failed avg_ms}]
      } elseif {![dict exists $c [list job $j done]]} {
        lappend jobs [Json [dict create job $j done 0 failed $v \
          avg_ms [format %.2f [expr {[dict getdef $c [list job_us $j] 0] / 1000.0 / $v}]]] {done failed avg_ms}]
      }
    }
    set sqln [expr {[dict getdef $c {sql ok} 0] + [dict getdef $c {sql error} 0]}]
    set rss [RssBytes]
    set head [Json [dict create now [clock seconds] uptime [expr {[clock seconds] - [dict getdef $c start [clock seconds]]}] \
      env [::trails::configs::getenv] version $::trails::version tcl [info patchlevel] \
      rss [expr {$rss eq "" ? 0 : $rss}] inflight [expr {max(0, [dict getdef $c inflight 0])}] \
      requests $total errors $errors sql $sqln sql_errors [dict getdef $c {sql error} 0] \
      sql_ms [format %.2f [expr {[dict getdef $c sql_us 0] / 1000.0}]] \
      mails_sent [dict getdef $c {mail sent} 0] mails_failed [dict getdef $c {mail failed} 0]] \
      {now uptime rss inflight requests errors sql sql_errors sql_ms mails_sent mails_failed}]
    set q [Queue]
    set rest [format {,"routes":[%s],"jobs":[%s],"queue":%s,"minutes":[%s],"sql_top":[%s],"error_list":[%s],"last":[%s],"app":[%s]} \
      [join $rows ,] [join $jobs ,] [expr {[llength $q] ? [Json $q [dict keys $q]] : "null"}] \
      [Minutes] [SqlTop] [Errors] [Last] [AppRows]]
    return "[string range $head 0 end-1]$rest\x7d"
  }

  # The 60 minutes, those without requests too: [minute, requests, errors, avg_ms]
  proc Minutes {} {
    set now [expr {[clock seconds] / 60}]
    set out {}
    for {set m [expr {$now - 59}]} {$m <= $now} {incr m} {
      if {![tsv::get trails_obs_min $m v]} { set v {0 0 0} }
      lassign $v n e t
      lappend out "\[[expr {$m * 60}],$n,$e,[format %.2f [expr {$n ? $t / 1000.0 / $n : 0}]]\]"
    }
    join $out ,
  }

  # The 20 statements with the most time in all
  proc SqlTop {} {
    set rows {}
    foreach {sql v} [tsv::array get trails_obs_sql] { lappend rows [list $sql {*}$v] }
    join [lmap r [lrange [lsort -integer -decreasing -index 3 $rows] 0 19] {
      lassign $r sql n e us max
      Json [dict create sql $sql count $n errors $e total_ms [format %.2f [expr {$us / 1000.0}]] \
        avg_ms [format %.2f [expr {$us / 1000.0 / $n}]] max_ms [format %.2f [expr {$max / 1000.0}]]] \
        {count errors total_ms avg_ms max_ms}
    }] ,
  }

  # The errors, the last first (the stack is in the detail)
  proc Errors {} {
    set rows [lmap {k d} [tsv::array get trails_obs_err] { set d }]
    set rows [lsort -integer -decreasing -command {apply {{a b} {
      expr {[dict get $a last] != [dict get $b last] ? [dict get $a last] - [dict get $b last] : [dict get $a id] - [dict get $b id]}
    }}} $rows]
    join [lmap d [lrange $rows 0 49] { Json [dict remove $d stack] {id count first last} }] ,
  }

  proc RequestJson {d} {
    Json [dict create id [dict get $d id] time [dict get $d time] method [dict get $d method] path [dict get $d path] \
      route [dict get $d route] status [dict get $d status] ms [format %.2f [expr {[dict get $d us] / 1000.0}]] \
      sql [dict get $d sql] sql_ms [format %.2f [expr {[dict get $d sql_us] / 1000.0}]] trace [dict get $d trace] \
      user [dict get $d user] error [dict get $d error]] {id time status ms sql sql_ms}
  }

  proc Last {} {
    set rows [lmap {k d} [tsv::array get trails_obs_req] { list [dict get $d id] $d }]
    join [lmap r [lsort -integer -decreasing -index 0 $rows] { RequestJson [lindex $r 1] }] ,
  }

  proc AppRows {} {
    join [lmap key [lsort [tsv::array names trails_obs_app]] {
      lassign $key name labels
      lassign [tsv::get trails_obs_app $key] sum n
      Json [dict create name $name labels $labels type [tsv::get trails_obs_seq type,$name] value $sum count $n] {value count}
    }] ,
  }

  # GET PATH/error/ID and PATH/request/ID: what the lists leave out
  proc detail_action {req} {
    set id [::tfast::req params $req id]
    set ary [dict getdef {error trails_obs_err request trails_obs_req} [::tfast::req params $req kind] ""]
    if {$ary ne ""} {
      foreach {k d} [tsv::array get $ary] {
        if {[dict get $d id] != $id} continue
        if {$ary eq "trails_obs_err"} {
          return [::tfast::render -json [Json $d {id count first last}]]
        }
        set spans [lmap s [dict get $d spans] {
          lassign $s at us ok sql
          Json [dict create at_ms [format %.2f [expr {$at / 1000.0}]] ms [format %.2f [expr {$us / 1000.0}]] \
            ok $ok sql $sql] {at_ms ms ok}
        }]
        return [::tfast::render -json "[string range [RequestJson $d] 0 end-1],\"spans\":\[[join $spans ,]\]\x7d"]
      }
    }
    ::tfast::render -status 404 -json {{"error":"not found"}}
  }

  proc page {req} {
    set ctx [dict create path [string trimright [opt path] /] t [::trails::i18n::tree] \
               locale [::trails::i18n::current] env [::trails::configs::getenv] \
               user [::tfast::req get $req user] metrics [opt metrics_path]]
    ::tfast::render -html [::trails::views::render_file [::trails::views::find /trails-observability/index.html] $ctx]
  }

  # Tests: the counters back to zero
  proc reset {} {
    tsv::lock trails_obs {
      set start [tsv::get trails_obs start]
      tsv::unset trails_obs
      tsv::set trails_obs start $start
    }
    foreach a {seq sql err req min app} { catch {tsv::unset trails_obs_$a} }
  }
}
