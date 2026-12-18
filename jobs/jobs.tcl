package require TclOO
package require logger
package require Thread

# Background jobs, kept in the table trails_jobs of the database.
#
#   app/jobs/SendReceipt.tcl:
#
#   namespace eval ::jobs {
#     oo::class create SendReceipt {
#       Job { queue mail retries 5 inject {OrderService} }
#       method perform {order_id} { ... }
#     }
#     oo::class create CleanCarts {
#       Job { every 3600 }                  ;# every hour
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
#
# A job that fails is tried again after 15 s, 60 s, 135 s... (attempts² ×
# 15 s), up to retries times (default 3), then it is failed. The arguments
# are values: pass ids, not objects.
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
    uplevel 1 {superclass ::trails::jobs::AppJob}
    dict set Configs [uplevel 1 self] $cfg
  }

  proc config_of {cls} {
    variable Configs
    dict getdef $Configs $cls {}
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

  # Add a job. Options after the arguments of perform: -in SECONDS,
  # -at EPOCH, -queue NAME. Returns its id (in mode inline, after running it)
  proc enqueue {name args} {
    set cls [resolve $name]
    set opts {}
    set jargs {}
    while {[llength $args]} {
      set args [lassign $args a]
      if {$a in {-in -at -queue} && [llength $args]} {
        set args [lassign $args v]
        dict set opts $a $v
      } else {
        lappend jargs $a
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
    set job [$cls new]
    try {
      ::trails::di::inject $job [dict getdef [config_of $cls] inject {}]
      $job perform {*}$jargs
    } finally {
      $job destroy
    }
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
      Run $ds $id $cls $jargs $attempts $max
      return 1
    }
    return 0
  }

  proc Run {ds id cls jargs attempts max} {
    variable log
    set now [clock seconds]
    if {[catch {perform [resolve $cls] $jargs} err opts]} {
      set info [dict get $opts -errorinfo]
      if {$attempts < $max} {
        set at [expr {$now + $attempts * $attempts * 15}]
        ${log}::warn "job $id $cls failed (attempt $attempts of $max), again at [clock format $at -format %T]: $err"
        $ds exec {update trails_jobs set status_ = 'pending', run_at_ = :at, last_error_ = :e, locked_by_ = NULL, updated_at_ = :now where id_ = :id} \
          [dict create at $at e $info now $now id $id]
      } else {
        ${log}::error "job $id $cls failed: $info"
        $ds exec {update trails_jobs set status_ = 'failed', last_error_ = :e, locked_by_ = NULL, updated_at_ = :now where id_ = :id} \
          [dict create e $info now $now id $id]
      }
      return
    }
    set every [dict getdef [config_of [resolve $cls]] every ""]
    if {$every ne ""} {
      $ds exec {update trails_jobs set status_ = 'pending', run_at_ = :at, attempts_ = 0, last_error_ = NULL, locked_by_ = NULL, updated_at_ = :now where id_ = :id} \
        [dict create at [expr {$now + $every}] now $now id $id]
    } elseif {[string is true -strict [config getdef jobs keep_done false]]} {
      $ds exec {update trails_jobs set status_ = 'done', locked_by_ = NULL, updated_at_ = :now where id_ = :id} [dict create now $now id $id]
    } else {
      $ds exec {delete from trails_jobs where id_ = :id} [dict create id $id]
    }
  }

  # The jobs with every: one row each, pending or running. Running rows
  # older than 10 minutes (a worker that died) go back to pending
  proc prepare {} {
    ensure_table
    set ds [ds]
    set now [clock seconds]
    $ds exec {update trails_jobs set status_ = 'pending', locked_by_ = NULL, updated_at_ = :now
              where status_ = 'running' and updated_at_ < :old} [dict create now $now old [expr {$now - 600}]]
    foreach cls [classes] {
      set every [dict getdef [config_of $cls] every ""]
      if {$every eq ""} { continue }
      if {[$ds select_one {select count(*) from trails_jobs where job_ = :j and status_ in ('pending', 'running')} [dict create j $cls]] == 0} {
        enqueue $cls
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
    while {![Stopping]} {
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
