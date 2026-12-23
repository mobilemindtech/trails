package require TclOO
package require logger
package require Thread

# Background jobs, kept in the table trails_jobs of the database.
#
#   app/jobs/SendReceipt.tcl:
#
#   namespace eval ::jobs {
#     oo::class create SendReceipt {
#       ::trails::jobs::Job { queue mail retries 5 inject {OrderService} }
#       method perform {order_id} { ... }
#     }
#     oo::class create CleanCarts {
#       ::trails::jobs::Job { every 3600 }  ;# every hour
#       method perform {} { ... }
#     }
#   }
#
#   ::trails::jobs::enqueue SendReceipt 42                ;# as soon as possible
#   ::trails::jobs::enqueue SendReceipt 42 -in 300        ;# in 5 minutes
#
# jobs:
#   mode: thread       # thread: workers in the server's process (default);
#                      # process: none there, run ./app.tcl jobs; inline:
#                      # enqueue runs the job at once (default in test);
#                      # off: jobs are kept, nothing runs them
#   workers: 1         # threads of mode thread
#   poll: 1            # seconds between looks at the table when it is idle
#   keep_done: false   # keep the rows of the jobs done
#   timeout: 600       # seconds: a job running longer is taken as dead (its
#                      # worker died) and is run again; keep jobs shorter
#
# A job that fails is tried again after 15 s, 60 s, 135 s... (attempts² ×
# 15 s); retries is the number of attempts in all (default 3), after which
# it is failed. A job with every is then scheduled for its next period.
# The arguments are values: pass ids, not objects.
namespace eval ::trails::jobs {

  namespace import ::trails::configs::config

  variable log [logger::init ::trails::jobs]
  variable Configs {}
  variable table_ready 0
  variable threads {}
  variable stop 0

  namespace export Job AppJob enqueue

  proc Job {{cfg {}}} {
    variable Configs
    set cls [uplevel 1 self]
    ::trails::di::declare_kind $cls ::trails::jobs::AppJob
    dict set Configs $cls $cfg
  }

  proc config_of {cls} {
    variable Configs
    ::trails::di::merged_config $Configs $cls
  }

  catch {
    oo::class create AppJob {}
  }
  oo::define AppJob {
    method perform {args} {
      return -code error -errorcode {TRAILS JOB} "[info object class [self]] has no method perform"
    }
  }

  proc mode {} {
    set m [config getdef jobs mode ""]
    if {$m ne ""} { return $m }
    expr {[config is_test] ? "inline" : "thread"}
  }

  proc resolve {name} {
    foreach c [list $name ::jobs::$name] {
      if {[string match ::* $c] && [info object isa class $c]} {
        return $c
      }
    }
    return -code error -errorcode {TRAILS JOB} "no job class $name (::jobs::$name)"
  }

  # Every job class (subclasses of AppJob)
  proc classes {} {
    set result {}
    set queue [info class subclasses ::trails::jobs::AppJob]
    while {[llength $queue]} {
      set queue [lassign $queue c]
      if {$c ni $result} {
        lappend result $c
        lappend queue {*}[info class subclasses $c]
      }
    }
    return $result
  }

  # ---- the table

  proc ds {} {
    if {$::tcldb::ds eq ""} {
      return -code error -errorcode {TRAILS JOB} "jobs need a datasource"
    }
    return $::tcldb::ds
  }

  proc ensure_table {} {
    variable table_ready
    if {$table_ready} { return }
    set ds [ds]
    switch -- [$ds driver] {
      mysql { set key "id_ bigint not null auto_increment primary key" ; set text mediumtext }
      postgres { set key "id_ bigserial primary key" ; set text text }
      default { set key "id_ integer primary key autoincrement" ; set text text }
    }
    $ds exec "create table if not exists trails_jobs (
      $key,
      job_ varchar(200) not null,
      args_ $text,
      queue_ varchar(50) not null,
      status_ varchar(10) not null,
      attempts_ int not null,
      max_attempts_ int not null,
      run_at_ bigint not null,
      locked_by_ varchar(100),
      last_error_ $text,
      created_at_ bigint not null,
      updated_at_ bigint not null)"
    catch {$ds exec "create index trails_jobs_run on trails_jobs (status_, run_at_)"}
    set table_ready 1
  }

  # Add a job. Options at the end, after the arguments of perform: -in
  # SECONDS, -at EPOCH, -queue NAME (an argument "-in" is safe before
  # them). Returns its id; in mode inline it runs at once (-in and -at do
  # not apply) and returns ""
  proc enqueue {name args} {
    set cls [resolve $name]
    set opts {}
    while {[llength $args] >= 2 && [lindex $args end-1] in {-in -at -queue}} {
      dict set opts [lindex $args end-1] [lindex $args end]
      set args [lrange $args 0 end-2]
    }
    set jargs $args
    foreach k {-in -at} {
      if {[dict exists $opts $k] && ![string is integer -strict [dict get $opts $k]]} {
        return -code error -errorcode {TRAILS JOB} "enqueue: $k needs whole seconds"
      }
    }
    set now [clock seconds]
    set run_at [expr {[dict exists $opts -at] ? [dict get $opts -at] : $now + [dict getdef $opts -in 0]}]
    set cfg [config_of $cls]
    if {[mode] eq "inline"} {
      perform $cls $jargs
      return ""
    }
    ensure_table
    [ds] insert trails_jobs [dict create \
      job_ $cls args_ $jargs queue_ [dict getdef $opts -queue [dict getdef $cfg queue default]] \
      status_ pending attempts_ 0 max_attempts_ [dict getdef $cfg retries 3] \
      run_at_ $run_at created_at_ $now updated_at_ $now]
  }

  # Run a job now, in this interpreter
  proc perform {cls jargs} {
    set t [clock microseconds]
    set job [$cls new]
    try {
      ::trails::di::inject $job [dict getdef [config_of $cls] inject {}]
      $job perform {*}$jargs
    } on error {err opts} {
      ::trails::events::emit job.failed [dict create job $cls ms [expr {([clock microseconds] - $t) / 1000.0}] error $err stack [dict get $opts -errorinfo]]
      return -options $opts $err
    } finally {
      $job destroy
    }
    ::trails::events::emit job.done [dict create job $cls ms [expr {([clock microseconds] - $t) / 1000.0}]]
  }

  # ---- the workers

  # Take one job that is due and run it. Returns 1 when there was one
  proc work_once {{worker ""} {queues {}}} {
    variable log
    ensure_table
    set ds [ds]
    if {$worker eq ""} { set worker "[info hostname]:[pid]:[thread::id]" }
    set now [clock seconds]
    set where "status_ = 'pending' and run_at_ <= :now"
    set params [dict create now $now]
    set lists {}
    if {[llength $queues]} {
      append where " and queue_ in (:queues)"
      dict set params queues $queues
      set lists {-list queues}
    }
    foreach row [$ds select "select id_ from trails_jobs where $where order by run_at_, id_ limit 5" $params {*}$lists] {
      set id [lindex $row 0]
      # whoever changes the status first takes it
      if {[$ds exec {update trails_jobs set status_ = 'running', locked_by_ = :w, attempts_ = attempts_ + 1, updated_at_ = :now
                     where id_ = :id and status_ = 'pending'} [dict create w $worker now $now id $id]] != 1} {
        continue
      }
      lassign [$ds select_one {select job_, args_, attempts_, max_attempts_ from trails_jobs where id_ = :id} [dict create id $id]] \
        cls jargs attempts max
      Run $ds $id $cls $jargs $attempts $max $worker
      return 1
    }
    return 0
  }

  # Run a job taken by worker, and record how it went. Each change of the
  # row is for the worker that holds it: a job taken as dead (timeout) and
  # taken by another worker is not changed by this one
  proc Run {ds id cls jargs attempts max {worker ""}} {
    variable log
    set mine [dict create id $id w $worker]
    set every ""
    catch {set every [dict getdef [config_of [resolve $cls]] every ""]}
    if {[catch {perform [resolve $cls] $jargs} err opts]} {
      set now [clock seconds]
      set info [dict get $opts -errorinfo]
      if {$attempts < $max} {
        set at [expr {$now + $attempts * $attempts * 15}]
        ${log}::warn "job $id $cls failed (attempt $attempts of $max), again at [clock format $at -format %T]: $err"
        $ds exec {update trails_jobs set status_ = 'pending', run_at_ = :at, last_error_ = :e, locked_by_ = NULL, updated_at_ = :now
                  where id_ = :id and locked_by_ = :w} [dict merge $mine [dict create at $at e $info now $now]]
      } elseif {$every ne ""} {
        # a periodic job goes on: the next period, with the error kept
        ${log}::error "job $id $cls failed $attempts times, next run in $every s: $info"
        $ds exec {update trails_jobs set status_ = 'pending', run_at_ = :at, attempts_ = 0, last_error_ = :e, locked_by_ = NULL, updated_at_ = :now
                  where id_ = :id and locked_by_ = :w} [dict merge $mine [dict create at [expr {$now + $every}] e $info now $now]]
      } else {
        ${log}::error "job $id $cls failed: $info"
        $ds exec {update trails_jobs set status_ = 'failed', last_error_ = :e, locked_by_ = NULL, updated_at_ = :now
                  where id_ = :id and locked_by_ = :w} [dict merge $mine [dict create e $info now $now]]
      }
      return
    }
    set now [clock seconds]
    if {$every ne ""} {
      $ds exec {update trails_jobs set status_ = 'pending', run_at_ = :at, attempts_ = 0, last_error_ = NULL, locked_by_ = NULL, updated_at_ = :now
                where id_ = :id and locked_by_ = :w} [dict merge $mine [dict create at [expr {$now + $every}] now $now]]
    } elseif {[string is true -strict [config getdef jobs keep_done false]]} {
      $ds exec {update trails_jobs set status_ = 'done', locked_by_ = NULL, updated_at_ = :now where id_ = :id and locked_by_ = :w} \
        [dict merge $mine [dict create now $now]]
    } else {
      $ds exec {delete from trails_jobs where id_ = :id and locked_by_ = :w} $mine
    }
  }

  # Running rows not changed for jobs.timeout seconds (their worker died)
  # go back to pending. Returns how many
  proc reclaim {} {
    set now [clock seconds]
    [ds] exec {update trails_jobs set status_ = 'pending', locked_by_ = NULL, updated_at_ = :now
               where status_ = 'running' and updated_at_ < :old} \
      [dict create now $now old [expr {$now - [config getdef jobs timeout 600]}]]
  }

  # The jobs with every: one row each, pending or running (failed rows of
  # before go back to pending too). Dead running rows are reclaimed
  proc prepare {} {
    ensure_table
    set ds [ds]
    reclaim
    foreach cls [classes] {
      set every [dict getdef [config_of $cls] every ""]
      if {$every eq ""} { continue }
      # in a transaction: two processes that start together (the server
      # and ./app.tcl jobs) do not both add one
      $ds with_transaction {
        set ids [lmap r [$ds select {select id_ from trails_jobs where job_ = :j and status_ in ('pending', 'running', 'failed')
                                      order by id_} [dict create j $cls]] { lindex $r 0 }]
        if {![llength $ids]} {
          enqueue $cls
        } else {
          $ds exec {update trails_jobs set status_ = 'pending', attempts_ = 0 where id_ = :id and status_ = 'failed'} \
            [dict create id [lindex $ids 0]]
          foreach extra [lrange $ids 1 end] {
            $ds exec {delete from trails_jobs where id_ = :id and status_ <> 'running'} [dict create id $extra]
          }
        }
      }
    }
  }

  # Work until stop: in a thread of the server, or in ./app.tcl jobs
  proc run_loop {{queues {}}} {
    variable log
    variable stop
    set poll [expr {int([config getdef jobs poll 1] * 1000)}]
    set worker "[info hostname]:[pid]:[thread::id]"
    ${log}::info "jobs worker $worker"
    set next_reclaim 0
    while {![Stopping]} {
      # dead rows of a worker that died while this one runs
      if {[clock seconds] >= $next_reclaim} {
        catch {reclaim}
        set next_reclaim [expr {[clock seconds] + 60}]
      }
      if {[catch {work_once $worker $queues} found]} {
        ${log}::error "jobs: $::errorInfo"
        set found 0
      }
      if {!$found} {
        after $poll [list set ::trails::jobs::tick 1]
        vwait ::trails::jobs::tick
      }
    }
    ${log}::info "jobs worker $worker stopped"
  }

  proc Stopping {} {
    variable stop
    expr {$stop || ([tsv::exists trails jobs_stop] && [tsv::get trails jobs_stop])}
  }

  # Mode thread: worker threads that read the application's script again
  proc start_threads {app} {
    variable threads
    variable log
    if {[mode] ne "thread"} { return }
    set n [config getdef jobs workers 1]
    if {$n < 1} { return }
    prepare
    tsv::set trails jobs_stop 0
    set script [string map [list \
        @AUTO@ [list $::auto_path] @TM@ [list [lreverse [::tcl::tm::path list]]] \
        @ARGV0@ [list $::argv0] @APP@ [list $app] @ENV@ [list [config getenv]] @CFG@ [list [config file]]] {
          set ::auto_path @AUTO@
          foreach p @TM@ { if {$p ni [::tcl::tm::path list]} { ::tcl::tm::path add $p } }
          set ::argv0 @ARGV0@
          set ::env(TRAILS_ENV) @ENV@
          set ::argv [list jobs-thread -config @CFG@]
          set ::argc 3
          set ::tcl_interactive 0
          source @APP@
        }]
    for {set i 0} {$i < $n} {incr i} {
      lappend threads [thread::create -joinable $script]
    }
    ${log}::info "$n jobs worker thread[expr {$n > 1 ? "s" : ""}]"
  }

  proc stop_threads {} {
    variable threads
    variable stop
    set stop 1
    if {![llength $threads]} { return }
    tsv::set trails jobs_stop 1
    foreach t $threads {
      catch {thread::send -async $t {set ::trails::jobs::tick 1}}
    }
    foreach t $threads {
      catch {thread::join $t}
    }
    set threads {}
  }

  # ---- ./app.tcl jobs ...

  proc cli {args} {
    set cmd [lindex $args 0]
    switch -- $cmd {
      "" - work {
        prepare
        ::trails::lifecycle::watch_signals {set ::trails::jobs::stop 1; set ::trails::jobs::tick 1}
        run_loop [lrange $args 1 end]
      }
      list {
        ensure_table
        set rows [[ds] select {select id_, job_, queue_, status_, attempts_, max_attempts_, run_at_, args_ from trails_jobs order by run_at_, id_}]
        foreach r $rows {
          lassign $r id job queue status attempts max at jargs
          puts [format "%-6s %-28s %-10s %-8s %s/%s  %s  %s" $id [namespace tail $job] $queue $status \
                  $attempts $max [clock format $at -format {%Y-%m-%d %H:%M:%S}] $jargs]
        }
        if {![llength $rows]} { puts "::> no jobs" }
      }
      failed {
        ensure_table
        foreach r [[ds] select {select id_, job_, args_, last_error_ from trails_jobs where status_ = 'failed' order by id_}] {
          lassign $r id job jargs err
          puts "::> $id [namespace tail $job] $jargs\n[string trim $err]\n"
        }
      }
      retry {
        ensure_table
        set id [lindex $args 1]
        set now [clock seconds]
        if {$id eq "" || $id eq "all"} {
          set n [[ds] exec {update trails_jobs set status_ = 'pending', attempts_ = 0, run_at_ = :now, updated_at_ = :now where status_ = 'failed'} [dict create now $now]]
        } else {
          set n [[ds] exec {update trails_jobs set status_ = 'pending', attempts_ = 0, run_at_ = :now, updated_at_ = :now where id_ = :id and status_ = 'failed'} [dict create now $now id $id]]
        }
        puts "::> $n job(s) pending again"
      }
      clear {
        ensure_table
        set n [[ds] exec {delete from trails_jobs where status_ in ('failed', 'done')}]
        puts "::> $n job(s) removed"
      }
      default {
        return -code error "usage: jobs ?work ?queue ...?? | list | failed | retry ?ID|all? | clear"
      }
    }
  }
}
