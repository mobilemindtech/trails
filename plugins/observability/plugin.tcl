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
#
# The numbers are of the process: the workers (threads) add to the same
# counters. A check of the application, for /ready:
#   ::trails::plugins::observability::check smtp {::shop::smtp_up}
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
  variable Buckets {}
  # name -> cmd, for /ready
  variable Checks {}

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

  proc Incr {key {n 1}} { tsv::incr trails_obs $key $n }

  # SQL of this interpreter
  proc OnQuery {sql us ok} {
    variable SqlN
    variable SqlUs
    incr SqlN
    incr SqlUs $us
    Incr sql|[expr {$ok ? "ok" : "error"}]
    Incr sql_us $us
  }
  ::tcldb::db::on_query ::trails::plugins::observability::OnQuery

  proc OnJob {result data} {
    set j [dict get $data job]
    Incr job|$j|$result
    Incr job_us|$j [expr {int([dict get $data ms] * 1000)}]
  }
  ::trails::events::on job.done {::trails::plugins::observability::OnJob done}
  ::trails::events::on job.failed {::trails::plugins::observability::OnJob failed}
  # Claude (the plugin ai): requests and tokens by model
  proc OnAi {data} {
    set m [dict get $data model]
    Incr ai|$m|requests
    foreach k {input_tokens output_tokens cache_read_input_tokens cache_creation_input_tokens} {
      Incr ai|$m|$k [dict getdef $data $k 0]
    }
  }
  ::trails::events::on ai.request ::trails::plugins::observability::OnAi
  ::trails::events::on ai.failed {apply {{d} { ::trails::plugins::observability::Incr ai|[dict get $d model]|failed }}}
  ::trails::events::on mail.sent {apply {{d} { ::trails::plugins::observability::Incr mail|sent }}}
  ::trails::events::on mail.failed {apply {{d} { ::trails::plugins::observability::Incr mail|failed }}}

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
      Incr ws|$Route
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
    Incr http|$method|$route|$status
    Incr http_us|$method|$route $us
    Incr http_b|$method|$route|[Bucket [expr {$us / 1000.0}]]
    set ms [format %.2f [expr {$us / 1000.0}]]
    set trace [::tfast::req get $req trace_id]
    if {[string is true -strict [opt log_requests]]} {
      ${log}::info [Json [dict create time [clock format [clock seconds] -format %Y-%m-%dT%H:%M:%SZ -gmt 1] \
        method $method path $path route $route status $status ms $ms sql $SqlN sql_ms [format %.2f [expr {$SqlUs / 1000.0}]] \
        trace_id $trace user [::tfast::req get $req user] ip [dict get $req remote]] {status ms sql sql_ms}]
    }
    set slow [opt slow_ms]
    if {[string is double -strict $slow] && $slow > 0 && $ms > $slow} {
      ${log}::warn "slow: $method $path ${ms} ms ($SqlN queries, [format %.1f [expr {$SqlUs / 1000.0}]] ms of SQL) trace $trace"
    }
    if {$trace ne ""} {
      set resp [::tfast::resp header $resp X-Trace-Id $trace]
    }
    return $resp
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
      set parts [split $k |]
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
      "trails_sql_queries_total{result=\"ok\"} [dict getdef $c sql|ok 0]" \
      "trails_sql_queries_total{result=\"error\"} [dict getdef $c sql|error 0]" \
      "# HELP trails_sql_duration_seconds_total Time in SQL" "# TYPE trails_sql_duration_seconds_total counter" \
      "trails_sql_duration_seconds_total [expr {[dict getdef $c sql_us 0] / 1e6}]"
    lappend out "# HELP trails_jobs_total Jobs run" "# TYPE trails_jobs_total counter"
    dict for {k v} $c {
      if {[regexp {^job\|(.*)\|(done|failed)$} $k -> j r]} {
        lappend out "trails_jobs_total{job=\"[Label $j]\",result=\"$r\"} $v"
      }
    }
    lappend out "# HELP trails_mails_total Mails" "# TYPE trails_mails_total counter" \
      "trails_mails_total{result=\"sent\"} [dict getdef $c mail|sent 0]" \
      "trails_mails_total{result=\"failed\"} [dict getdef $c mail|failed 0]"
    lappend out "# HELP trails_ai_requests_total Requests to Claude" "# TYPE trails_ai_requests_total counter" \
      "# HELP trails_ai_tokens_total Tokens of Claude" "# TYPE trails_ai_tokens_total counter"
    dict for {k v} $c {
      if {[regexp {^ai\|(.*)\|(requests|failed)$} $k -> m r]} {
        lappend out "trails_ai_requests_total{model=\"[Label $m]\",result=\"[expr {$r eq "requests" ? "ok" : "failed"}]\"} $v"
      } elseif {[regexp {^ai\|(.*)\|(.*)_tokens$} $k -> m kind]} {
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
      set parts [split $k |]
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
      if {[regexp {^job\|(.*)\|done$} $k -> j]} {
        set failed [dict getdef $c job|$j|failed 0]
        set n [expr {$v + $failed}]
        lappend jobs [Json [dict create job $j done $v failed $failed \
          avg_ms [format %.2f [expr {$n ? [dict getdef $c job_us|$j 0] / 1000.0 / $n : 0}]]] {done failed avg_ms}]
      } elseif {[regexp {^job\|(.*)\|failed$} $k -> j] && ![dict exists $c job|$j|done]} {
        lappend jobs [Json [dict create job $j done 0 failed $v avg_ms 0] {done failed avg_ms}]
      }
    }
    set sqln [expr {[dict getdef $c sql|ok 0] + [dict getdef $c sql|error 0]}]
    set rss [RssBytes]
    set head [Json [dict create now [clock seconds] uptime [expr {[clock seconds] - [dict getdef $c start [clock seconds]]}] \
      env [::trails::configs::getenv] version $::trails::version tcl [info patchlevel] \
      rss [expr {$rss eq "" ? 0 : $rss}] inflight [expr {max(0, [dict getdef $c inflight 0])}] \
      requests $total errors $errors sql $sqln sql_errors [dict getdef $c sql|error 0] \
      sql_ms [format %.2f [expr {[dict getdef $c sql_us 0] / 1000.0}]] \
      mails_sent [dict getdef $c mail|sent 0] mails_failed [dict getdef $c mail|failed 0]] \
      {now uptime rss inflight requests errors sql sql_errors sql_ms mails_sent mails_failed}]
    set rest [format {,"routes":[%s],"jobs":[%s]} [join $rows ,] [join $jobs ,]]
    return "[string range $head 0 end-1]$rest\x7d"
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
  }
}
