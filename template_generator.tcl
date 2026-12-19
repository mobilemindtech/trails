# Code generator: ./app.tcl generate <what> <Name> ?field:type ...? ?-force? ?-driver D?
#
#   scaffold   domain, migration, service, controller, views and tests
#   domain     app/domain/<name>.tcl and its test
#   migration  app/migrations/NNN_create_<table>.sql
#   service    app/services/<Name>Service.tcl and its test
#   controller app/controllers/<Name>Controller.tcl and its test
#   views      app/views/<name>/{index,show,create,edit,form}.html
#
#   job        app/jobs/<Name>.tcl
#   mailer     app/mailers/<Name>Mailer.tcl and its templates
#   auth       app/domain/user.tcl and the migration of app_user (users of auth)
#
# Types: string text int double bool date datetime (default string).
# Existing files are kept, unless -force.
namespace eval ::trails::template::generator {

  namespace export generate

  variable types {
    string   {tcl string sql {varchar(255)}  json str    input text}
    text     {tcl string sql text            json str    input textarea}
    int      {tcl int    sql integer         json int    input number}
    double   {tcl double sql {double precision} json double input decimal}
    bool     {tcl bool   sql boolean         json bool   input checkbox}
    date     {tcl string sql date            json str    input date}
    datetime {tcl string sql datetime        json str    input datetime-local}
  }
  variable aliases {integer int long int float double number double boolean bool str string}

  proc templates_dir {} {
    file join $::trails::home templates
  }

  proc generate {what args} {
    set force 0
    set driver ""
    set rest {}
    for {set i 0} {$i < [llength $args]} {incr i} {
      set a [lindex $args $i]
      switch -- $a {
        -force { set force 1 }
        -driver { set driver [lindex $args [incr i]] }
        default { lappend rest $a }
      }
    }
    if {$what eq "auth"} {
      return [gen_auth [dict create force $force driver $driver]]
    }
    set name [lindex $rest 0]
    if {$name eq ""} {
      return -code error "the name is required: generate $what <Name> ?field:type ...?"
    }
    if {![regexp {^[A-Za-z][A-Za-z0-9_]*$} $name]} {
      return -code error "invalid name $name"
    }
    set m [model $name [lrange $rest 1 end] $driver]
    dict set m force $force

    switch -- $what {
      scaffold - all {
        gen_domain $m
        gen_migration $m
        gen_service $m
        gen_controller $m
        gen_views $m
      }
      domain { gen_domain $m }
      migration { gen_migration $m }
      service { gen_service $m }
      controller { gen_controller $m }
      views { gen_views $m }
      job { write $m ./app/jobs/[dict get $m Name].tcl [template job.tcl $m] }
      mailer {
        set n [regsub {Mailer$} [dict get $m Name] ""]
        dict set m Name $n
        dict set m var [string tolower [string index $n 0]][string range $n 1 end]
        write $m ./app/mailers/${n}Mailer.tcl [template mailer.tcl $m]
        set dir ./app/views/mailers/[dict get $m var]Mailer
        write $m $dir/welcome.html "<p>Welcome, {{email}}!</p>\n"
        write $m $dir/welcome.txt "Welcome, {{email}}!\n"
      }
      default {
        return -code error "invalid option $what: use scaffold, domain, migration, service, controller, views, job or mailer"
      }
    }
  }

  # What the templates need: names, fields and the SQL dialect
  proc model {name specs driver} {
    variable types
    variable aliases
    set Name [string toupper [string index $name 0]][string range $name 1 end]
    set var [string tolower [string index $name 0]][string range $name 1 end]
    set table [string tolower [regsub -all {([a-z0-9])([A-Z])} $var {\1_\2}]]

    if {$driver eq ""} {
      set driver sqlite3
      catch {set driver [dict get [::trails::database::settings dev] driver]}
    }

    set fields {}
    foreach spec $specs {
      lassign [split $spec :] f t
      if {$t eq ""} { set t string }
      set t [string tolower $t]
      if {[dict exists $aliases $t]} { set t [dict get $aliases $t] }
      if {![dict exists $types $t]} {
        return -code error "unknown type $t of $f: use [join [dict keys $types] {, }]"
      }
      if {![regexp {^[a-z][a-z0-9_]*$} $f] || $f eq "id"} {
        return -code error "invalid field name $f"
      }
      dict set fields $f $t
    }
    dict create Name $Name var $var table $table fields $fields driver $driver
  }

  proc type_info {t key} {
    variable types
    dict get $types $t $key
  }

  # ---- files

  proc write {m dst contents} {
    if {[file exists $dst] && ![dict get $m force]} {
      puts "::> skip $dst: it exists (use -force to replace)"
      return
    }
    file mkdir [file dirname $dst]
    set fd [open $dst w]
    fconfigure $fd -encoding utf-8
    puts -nonewline $fd $contents
    close $fd
    puts "::> create $dst"
  }

  proc template {file m {extra {}}} {
    set fd [open [file join [templates_dir] $file] r]
    fconfigure $fd -encoding utf-8
    set text [read $fd]
    close $fd
    string map [concat [list \
      __NAME__ [dict get $m Name] \
      __VAR__ [dict get $m var] \
      __TABLE__ [dict get $m table] \
      __PERMIT__ [dict keys [dict getdef $m fields {}]]] $extra] $text
  }

  # tests/helper.tcl and tests/all.tcl, when the application has none
  proc ensure_test_support {m} {
    foreach {tpl dst} {test-helper.tcl ./tests/helper.tcl test-all.tcl ./tests/all.tcl} {
      if {![file exists $dst] || ($dst eq "./tests/all.tcl" && ![string match *run_all* [read_file $dst]])} {
        write [dict replace $m force 1] $dst [template $tpl $m]
      }
    }
  }

  proc read_file {f} {
    set fd [open $f r]
    set t [read $fd]
    close $fd
    return $t
  }

  proc gen_domain {m} {
    set lines [list "        id {{id_ int key} {json id int}}"]
    dict for {f t} [dict get $m fields] {
      lappend lines "        $f {{${f}_ [type_info $t tcl]} {json $f [type_info $t json]}}"
    }
    set rules {}
    dict for {f t} [dict get $m fields] {
      switch -- $t {
        string { lappend rules "        $f {{max_length 255}}" }
        date { lappend rules "        $f {date}" }
        datetime { lappend rules "        $f {datetime}" }
      }
    }
    write $m ./app/domain/[dict get $m var].tcl \
      [template domain.tcl $m [list __FIELDS__ [join $lines \n] __RULES__ [join $rules \n]]]
    ensure_test_support $m
    write $m ./tests/domain/[dict get $m Name].test \
      [template domain-test.tcl $m [list __SAMPLE__ [sample $m]]]
  }

  proc gen_service {m} {
    write $m ./app/services/[dict get $m Name]Service.tcl [template service.tcl $m]
    ensure_test_support $m
    write $m ./tests/services/[dict get $m Name]Service.test \
      [template service-test.tcl $m [list __SAMPLE__ [sample $m]]]
  }

  proc gen_controller {m} {
    write $m ./app/controllers/[dict get $m Name]Controller.tcl [template controller.tcl $m]
    ensure_test_support $m
    write $m ./tests/controllers/[dict get $m Name]Controller.test \
      [template controller-test.tcl $m [list __SAMPLE__ [sample $m]]]
  }

  proc gen_migration {m} {
    set dir [config_migrations_dir]
    set table [dict get $m table]
    foreach f [glob -nocomplain -directory $dir *.sql] {
      if {[string match *_create_${table}.sql [file tail $f]] && ![dict get $m force]} {
        puts "::> skip migration of $table: $f exists"
        return
      }
    }
    set n 0
    foreach f [glob -nocomplain -directory $dir *.sql] {
      if {[regexp {^0*([0-9]+)} [file tail $f] -> v] && $v > $n} { set n $v }
    }
    set file [format %s/%03d_create_%s.sql $dir [incr n] $table]

    set cols [list "  [key_column [dict get $m driver]]"]
    dict for {f t} [dict get $m fields] {
      set sql [type_info $t sql]
      if {$t eq "double" && [dict get $m driver] eq "mysql"} { set sql double }
      if {$t eq "datetime" && [dict get $m driver] eq "postgres"} { set sql timestamp }
      lappend cols "  ${f}_ $sql"
    }
    write $m $file "-- [dict get $m Name]\ncreate table $table (\n[join $cols ,\n]\n);\n\n-- down\ndrop table $table;\n"
  }

  # The model of the users of auth (::domain::User) and its migration
  proc gen_auth {m} {
    set driver [dict get $m driver]
    if {$driver eq ""} {
      set driver sqlite3
      catch {set driver [dict get [::trails::database::settings dev] driver]}
    }
    dict set m Name User
    dict set m var user
    dict set m table app_user
    write $m ./app/domain/user.tcl [template user.tcl $m]

    set dir [config_migrations_dir]
    foreach f [glob -nocomplain -directory $dir *_create_app_user.sql] {
      puts "::> skip migration of app_user: $f exists"
      return
    }
    set n 0
    foreach f [glob -nocomplain -directory $dir *.sql] {
      if {[regexp {^0*([0-9]+)} [file tail $f] -> v] && $v > $n} { set n $v }
    }
    set active [expr {$driver eq "mysql" ? "tinyint(1) not null default 1" : "boolean not null default 1"}]
    if {$driver eq "postgres"} { set active "boolean not null default true" }
    write $m [format %s/%03d_create_app_user.sql $dir [incr n]] [join [list \
      "-- users of auth" \
      "create table app_user (" \
      "  [key_column $driver]," \
      "  username_ varchar(100) not null," \
      "  password_ varchar(255) not null," \
      "  roles_ varchar(255)," \
      "  active_ $active," \
      "  totp_secret_ varchar(64)," \
      "  totp_step_ bigint," \
      "  session_version_ integer not null default 0" \
      ");" \
      "create unique index app_user_username on app_user (username_);" "" \
      "-- down" "drop table app_user;" ""] \n]
    puts "::> add to app/conf/application.yaml:\n\nauth:\n  enabled: true\n  secret: \${AUTH_SECRET}\n\n::> then: ./app.tcl migrate; ./app.tcl user add NAME -roles admin"
  }

  proc config_migrations_dir {} {
    if {[catch {::trails::database::migrations_dir} dir]} {
      set dir ./app/migrations
    }
    return $dir
  }

  proc key_column {driver} {
    switch -- $driver {
      mysql { return "id_ int primary key auto_increment" }
      postgres { return "id_ serial primary key" }
      default { return "id_ integer primary key autoincrement" }
    }
  }

  # A dict of sample values of the fields, for the tests
  proc sample {m} {
    set d {}
    dict for {f t} [dict get $m fields] {
      switch -- $t {
        int { dict set d $f 1 }
        double { dict set d $f 1.5 }
        bool { dict set d $f 1 }
        date { dict set d $f 2026-01-01 }
        datetime { dict set d $f {2026-01-01 10:00:00} }
        default { dict set d $f "$f 1" }
      }
    }
    return [list $d]
  }

  proc gen_views {m} {
    set dir ./app/views/[dict get $m var]
    set var [dict get $m var]
    set fields [dict keys [dict get $m fields]]

    set ths [lmap f $fields { set _ "          <th>$f</th>" }]
    set tds [lmap f $fields { set _ "          <td>{{it.$f}}</td>" }]
    set rows [lmap f $fields { set _ "    <dt class=\"col-sm-3\">$f</dt><dd class=\"col-sm-9\">{{item.$f}}</dd>" }]
    set inputs {}
    dict for {f t} [dict get $m fields] {
      lappend inputs [input $f $t]
    }

    write $m $dir/index.html [template index.html $m [list \
      __HEADERS__ [join $ths \n] __CELLS__ [join $tds \n] __COLSPAN__ [expr {[llength $fields] + 2}]]]
    write $m $dir/show.html [template show.html $m [list __ROWS__ [join $rows \n]]]
    write $m $dir/create.html [template create.html $m]
    write $m $dir/edit.html [template edit.html $m]
    write $m $dir/form.html [template form.html $m [list __INPUTS__ [join $inputs \n]]]

    # the layout the views extend
    if {![file exists ./app/views/templates/main.html]} {
      write $m ./app/views/templates/main.html [template main.html $m]
    }
  }

  proc input {f t} {
    set label "    <label for=\"$f\" class=\"form-label\">$f</label>"
    switch -- [type_info $t input] {
      textarea {
        set field "    <textarea id=\"$f\" name=\"$f\" class=\"form-control\" rows=\"4\">{{item.$f}}</textarea>"
      }
      checkbox {
        return [join [list \
          "  <div class=\"form-check mb-3\">" \
          "    <input type=\"hidden\" name=\"$f\" value=\"0\">" \
          "    <input type=\"checkbox\" id=\"$f\" name=\"$f\" value=\"1\" class=\"form-check-input\"" \
          "{% if item.$f %}" \
          "      checked" \
          "{% endif %}" \
          "    >" \
          "    <label for=\"$f\" class=\"form-check-label\">$f</label>" \
          "  </div>"] \n]
      }
      decimal {
        set field "    <input type=\"number\" step=\"any\" id=\"$f\" name=\"$f\" value=\"{{item.$f}}\" class=\"form-control\">"
      }
      default {
        set field "    <input type=\"[type_info $t input]\" id=\"$f\" name=\"$f\" value=\"{{item.$f}}\" class=\"form-control\">"
      }
    }
    join [list "  <div class=\"mb-3\">" $label $field "  </div>"] \n
  }
}
