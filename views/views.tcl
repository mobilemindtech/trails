package require SimpleTemplater

# Templates of the application, by default in ./app/views, rendered with
# SimpleTemplater (or the commands of web.template.render).
namespace eval ::trails::views {

  namespace import ::trails::configs::config

  proc root {} {
    file normalize [config getdef web template views ./app/views]
  }

  # The file of a template, or "" when there is none.
  #   /name        from the root of the views
  #   name         in the folder (of the controller), else in the root
  # The extension .html is added when the name has none
  proc find {name {folder ""}} {
    if {[file extension $name] eq ""} {
      append name .html
    }
    # the views of the application, then those of the plugins
    set candidates {}
    foreach root [list [root] {*}[::trails::plugins::dirs views]] {
      if {[string match /* $name]} {
        lappend candidates $root$name
      } elseif {$folder ne ""} {
        lappend candidates $root/$folder/$name $root/$name
      } else {
        lappend candidates $root/$name
      }
    }
    foreach f $candidates {
      if {[file isfile $f]} {
        return $f
      }
    }
    return ""
  }

  proc render_file {file ctx} {
    set cmd [config getdef web template render file ::SimpleTemplater::render]
    {*}$cmd $file $ctx
  }

  proc render_text {text ctx} {
    set cmd [config getdef web template render text ::SimpleTemplater::renderString]
    {*}$cmd $text $ctx
  }

  # Render the template name of the folder
  proc render {name ctx {folder ""}} {
    set file [find $name $folder]
    if {$file eq ""} {
      set where [expr {$folder eq "" ? [root] : "[root]/$folder"}]
      return -code error -errorcode {TRAILS VIEW} "template $name not found in $where"
    }
    render_file $file $ctx
  }
}
