# Validation: rules by field, in a model or for any dict (a form).
#
# In a model, the key validate of ActiveRecord:
#
#   oo::class create Product {
#     ActiveRecord {
#       table_name product
#       fields { ... }
#       validate {
#         name        {required {max_length 120} {label nome}}
#         price_cents {required {min 0}}
#         sku         {{format {^[A-Z0-9-]+$}} unique}
#         email       {email {unique -nocase}}
#       }
#     }
#   }
#
# The services check them in create, update and save, with the types of
# the fields (an int field takes only whole numbers) and then the method
# validate of the service. Any dict:
#
#   set errors [::trails::validation::check $values {
#     email     {required email}
#     password  {required {min_length 8}}
#     password2 {{confirm password -message "as senhas não conferem"}}
#   }]
#   ::trails::validation::assert $values $rules   ;# raises TRAILS VALIDATION
#
# Rules (the empty value passes every rule but required and accepted):
#   required, accepted (a checkbox checked), int, number, bool, date
#   (YYYY-MM-DD), datetime (YYYY-MM-DD HH:MM?:SS?), email, url,
#   {min N}, {max N} (numbers), {length MIN MAX}, {min_length N},
#   {max_length N}, {format REGEX}, {in LIST}, {not_in LIST},
#   {confirm FIELD} (the same value as FIELD), {unique ?-nocase?} (in a
#   model: no other row with the value), {check CMD} (CMD value values:
#   true when valid), {label TEXT} (the name in the messages), and the
#   rules of ::trails::validation::register.
# Any rule takes -message TEXT. The messages are those of the locale
# (validation.<rule> in app/i18n/<locale>.yaml; validation.messages in
# application.yaml wins), with {label}, {0}, {1}... A label or a message
# can be a key of the messages: {label labels.price}.
namespace eval ::trails::validation {

  namespace import ::trails::configs::config

  namespace export check assert register declare rules_of check_entity

  # model class -> rules
  variable Declared {}
  # name -> {cmd message}
  variable Custom {}

  variable Messages {
    required  "{label} is required"
    accepted  "{label} must be accepted"
    int       "{label} must be a whole number"
    number    "{label} must be a number"
    bool      "{label} must be yes or no"
    date      "{label} must be a date (YYYY-MM-DD)"
    datetime  "{label} must be a date and time"
    email     "{label} is not a valid e-mail address"
    url       "{label} is not a valid URL"
    min       "{label} must be at least {0}"
    max       "{label} must be at most {0}"
    length    "{label} must have from {0} to {1} characters"
    min_length "{label} must have at least {0} characters"
    max_length "{label} must have at most {0} characters"
    format    "{label} is not valid"
    in        "{label} must be one of: {values}"
    not_in    "{label} is not allowed"
    confirm   "{label} does not match"
    unique    "{label} is already taken"
    check     "{label} is not valid"
  }

  # A rule of the application: cmd is called with the value, the rule's
  # arguments and the dict of values, and returns true when it is valid
  #   register cpf ::shop::valid_cpf "{label} não é um CPF válido"
  proc register {name cmd message} {
    variable Custom
    dict set Custom $name [list $cmd $message]
  }

  # The rules of a model (ActiveRecord does it)
  proc declare {cls rules} {
    variable Declared
    if {[llength $rules] % 2} {
      return -code error -errorcode {TRAILS CONFIG} "$cls: validate must be a dict {field rules ...}"
    }
    foreach {field list} $rules {
      foreach r $list { Parse $r }
    }
    dict set Declared $cls $rules
  }

  # The rules of a model, in the order of its fields: the rule of the
  # type of each field (the key has none), then those declared
  proc rules_of {cls} {
    variable Declared
    set declared [dict getdef $Declared $cls {}]
    set rules {}
    set key [::trails::domain::key $cls]
    foreach f [::trails::domain::fields $cls] {
      set list {}
      if {$f ne $key} {
        set t [TypeRule [::trails::domain::field_type $cls $f]]
        if {$t ne ""} { lappend list $t }
      }
      lappend list {*}[dict getdef $declared $f {}]
      if {[llength $list]} { dict set rules $f $list }
    }
    foreach f [dict keys $declared] {
      if {![dict exists $rules $f]} {
        return -code error -errorcode {TRAILS CONFIG} "$cls validate: no field $f"
      }
    }
    return $rules
  }

  proc TypeRule {type} {
    switch -- [string tolower $type] {
      int - integer - long { return int }
      double - float - number - numeric - decimal { return number }
      bool - boolean { return bool }
      date { return date }
      datetime - timestamp { return datetime }
    }
    return ""
  }

  # The errors of an entity: a dict {field message}, empty when valid
  proc check_entity {entity} {
    set cls [info object class $entity]
    check [::trails::domain::to_dict $entity] [rules_of $cls] -model $cls \
      -id [$entity prop [::trails::domain::key $cls]]
  }

  # The errors of values (a dict) by the rules (a dict {field rules}):
  # a dict {field message}, one message for each field, empty when valid.
  # -model and -id: for unique
  proc check {values rules args} {
    set opts [dict merge {-model "" -id ""} $args]
    set errors {}
    foreach {field list} $rules {
      set v [dict getdef $values $field ""]
      set label [Label $field $list]
      foreach r $list {
        lassign [Parse $r] name rargs message
        if {$name eq "label"} { continue }
        if {$v eq "" && $name ni {required accepted}} { continue }
        if {![Valid $name $v $rargs $values $field $opts]} {
          dict set errors $field [Message $name $message $label $rargs]
          break
        }
      }
    }
    return $errors
  }

  # check, and raise TRAILS VALIDATION with the errors
  proc assert {values rules args} {
    set errors [check $values $rules {*}$args]
    if {[dict size $errors]} {
      ::trails::services::invalid $errors
    }
  }

  # {name args message} of a rule
  proc Parse {rule} {
    set name [lindex $rule 0]
    set rargs [lrange $rule 1 end]
    set message ""
    if {[set i [lsearch -exact $rargs -message]] >= 0} {
      set message [lindex $rargs $i+1]
      set rargs [lreplace $rargs $i $i+1]
    }
    variable Custom
    variable Messages
    if {![dict exists $Messages $name] && ![dict exists $Custom $name] && $name ne "label"} {
      return -code error -errorcode {TRAILS CONFIG} "unknown validation rule \"$name\""
    }
    list $name $rargs $message
  }

  # The name of a field in the messages: {label TEXT} of its rules (TEXT
  # can be a key of the messages of the locale), validation.labels, the key
  # labels.<field> of the locale, else the field
  proc Label {field list} {
    foreach r $list {
      if {[lindex $r 0] eq "label"} { return [Translate [lindex $r 1]] }
    }
    set labels [config getdef validation labels {}]
    if {[dict exists $labels $field]} { return [Translate [dict get $labels $field]] }
    if {[::trails::i18n::has labels.$field]} { return [::trails::i18n::t labels.$field] }
    string map {_ " "} $field
  }

  # A key of the messages of the locale, or the text itself
  proc Translate {text} {
    if {[regexp {^[A-Za-z0-9_]+(\.[A-Za-z0-9_-]+)+$} $text] && [::trails::i18n::has $text]} {
      return [::trails::i18n::t $text]
    }
    return $text
  }

  proc Message {name message label rargs} {
    variable Custom
    variable Messages
    if {$message ne ""} {
      set message [Translate $message]
    } else {
      # validation.messages of the yaml, validation.<rule> of the locale,
      # the message of register, the default
      set custom [config getdef validation messages {}]
      if {[dict exists $custom $name]} {
        set message [dict get $custom $name]
      } elseif {[::trails::i18n::has validation.$name]} {
        set message [::trails::i18n::t validation.$name]
      } elseif {[dict exists $Custom $name]} {
        set message [Translate [lindex [dict get $Custom $name] 1]]
      } else {
        set message [dict get $Messages $name]
      }
    }
    set map [list {{label}} $label {{values}} [join [lindex $rargs 0] {, }]]
    set i 0
    foreach a $rargs { lappend map "{$i}" $a; incr i }
    string map $map $message
  }

  proc IsNumber {v} {
    regexp {^[+-]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?$} $v
  }

  proc IsDate {v} {
    expr {[regexp {^([0-9]{4})-([0-9]{2})-([0-9]{2})$} $v -> y m d]
          && ![catch {clock scan $v -format %Y-%m-%d} t]
          && [clock format $t -format %Y-%m-%d] eq $v}
  }

  proc Valid {name v rargs values field opts} {
    switch -- $name {
      required { return [expr {[string trim $v] ne ""}] }
      accepted { return [string is true -strict $v] }
      int { return [regexp {^[+-]?[0-9]+$} $v] }
      number { return [IsNumber $v] }
      bool { return [string is boolean -strict $v] }
      date { return [IsDate $v] }
      datetime {
        if {![regexp {^([0-9-]{10})[ T]([0-9]{2}):([0-9]{2})(:([0-9]{2}))?$} $v -> d h mi - s]} { return 0 }
        return [expr {[IsDate $d] && $h < 24 && $mi < 60 && ($s eq "" || $s < 60)}]
      }
      email { return [expr {[::trails::mail::addr_spec $v] eq $v && ![string match *<* $v]}] }
      url { return [regexp {^https?://[^\s/?#.][^\s/?#]*\.[^\s]+$|^https?://localhost(:[0-9]+)?(/\S*)?$} $v] }
      min { return [expr {[IsNumber $v] && $v >= [lindex $rargs 0]}] }
      max { return [expr {[IsNumber $v] && $v <= [lindex $rargs 0]}] }
      length {
        set n [string length $v]
        return [expr {$n >= [lindex $rargs 0] && $n <= [lindex $rargs 1]}]
      }
      min_length { return [expr {[string length $v] >= [lindex $rargs 0]}] }
      max_length { return [expr {[string length $v] <= [lindex $rargs 0]}] }
      format { return [regexp -- [lindex $rargs 0] $v] }
      in { return [expr {$v in [lindex $rargs 0]}] }
      not_in { return [expr {$v ni [lindex $rargs 0]}] }
      confirm { return [expr {$v eq [dict getdef $values [lindex $rargs 0] ""]}] }
      check { return [{*}[lindex $rargs 0] $v $values] }
      unique { return [Unique $v $rargs $field $opts] }
    }
    variable Custom
    {*}[lindex [dict get $Custom $name] 0] $v {*}$rargs $values
  }

  proc Unique {v rargs field opts} {
    set cls [dict get $opts -model]
    if {$cls eq ""} {
      return -code error -errorcode {TRAILS CONFIG} "unique is a rule of models"
    }
    set key [::trails::domain::key $cls]
    set cond [expr {"-nocase" in $rargs ? "lower($field) = lower(:v)" : "$field = :v"}]
    set params [dict create v $v]
    if {[dict get $opts -id] ne ""} {
      append cond " and $key <> :id"
      dict set params id [dict get $opts -id]
    }
    expr {![$cls exists $cond $params]}
  }
}
