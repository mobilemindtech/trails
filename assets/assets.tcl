# Assets with a version in the URL: the browser keeps them for a year, and
# a new file gets a new URL.
#
#   <link rel="stylesheet" href="{{"css/main.css"|asset}}">
#   -> /public/css/main.css?v=3f2a9c01d4
#   <script src="{{"js/app.js"|asset}}" integrity="{{"js/app.js"|integrity}}"></script>
#
# The version is a hash of the content of the file. An answer of /public with
# the version of the file it serves goes with Cache-Control: public,
# max-age=31536000, immutable; without it (or with an old one), as before.
#
# web:
#   assets:
#     host: ""            # a CDN in front: https://cdn.example.com
#     max_age: 31536000   # seconds, of the answers with the version
#
# In code: ::trails::assets::path css/main.css (my asset ... in a controller).
namespace eval ::trails::assets {

  namespace import ::trails::configs::config

  variable log [logger::init ::trails::assets]
  # of this thread: file -> {mtime size hex b64}
  variable Digests {}

  proc cfg {key {default ""}} {
    dict getdef [config getdef web assets {}] $key $default
  }

  # The folders of /public: web.public and the assets of the plugins
  proc dirs {} {
    concat [config getdef web public assets {}] [::trails::plugins::dirs assets]
  }

  # css/main.css, /css/main.css and /public/css/main.css name the same file
  proc Name {name} {
    set name [string trimleft $name /]
    if {[string match public/* $name]} { set name [string range $name 7 end] }
    return $name
  }

  # The file of a name in the folders of /public, or "" (the same rules as
  # the server: no dotfiles, nothing out of the folder)
  proc Find {name} {
    set parts [split [Name $name] /]
    foreach part $parts {
      if {$part eq "" || [string index $part 0] eq "." || [regexp {[\\\x00]} $part]} { return "" }
    }
    foreach dir [dirs] {
      set root [file dirname [file normalize [file join $dir __]]]
      set f [file join $root {*}[lmap p $parts { string cat ./ $p }]]
      if {![file isfile $f]} continue
      set real [file dirname [file normalize [file join $f __]]]
      if {[string first [string trimright $root /]/ $real] != 0} continue
      return $real
    }
    return ""
  }

  # {hex b64} of the SHA-256 of a file, kept while its time and size stay
  proc Digest {file} {
    variable Digests
    file stat $file st
    if {[dict exists $Digests $file]} {
      lassign [dict get $Digests $file] mtime size hex b64
      if {$mtime == $st(mtime) && $size == $st(size)} { return [list $hex $b64] }
    }
    set bytes [Sha256 $file]
    set hex [binary encode hex $bytes]
    set b64 [binary encode base64 $bytes]
    dict set Digests $file [list $st(mtime) $st(size) $hex $b64]
    return [list $hex $b64]
  }

  # SHA-256 (bytes) of a file: libcrypto (fast, and no event loop while it
  # reads); without it, tcllib's sha2 over the content read at once (never
  # sha2 -filename, which runs vwait in the middle of a request)
  proc Sha256 {file} {
    if {![catch {::trails::auth::crypto::sha256_file $file} bytes]} {
      return $bytes
    }
    package require sha256
    set fd [open $file rb]
    try { set data [read $fd] } finally { close $fd }
    binary decode hex [::sha2::sha256 -hex $data]
  }

  # The version of a name: 10 characters of the hash, or "" (no such file)
  proc version {name} {
    set f [Find $name]
    if {$f eq ""} { return "" }
    string range [lindex [Digest $f] 0] 0 9
  }

  # The URL of an asset, with its version. A URL (http:, https:, //) is
  # given back as it is; a file that is not found has no version (and a
  # warning in development)
  proc path {name} {
    if {[regexp {^([a-z][a-z0-9+.-]*:|//)} $name]} { return $name }
    set url [cfg host]/public/[Url [Name $name]]
    set v [version $name]
    if {$v eq ""} {
      if {[config is_dev]} {
        variable log
        ${log}::warn "asset not found: $name"
      }
      return $url
    }
    return $url?v=$v
  }

  # For the attribute integrity (Subresource Integrity): sha256-..., or ""
  proc integrity {name} {
    set f [Find $name]
    if {$f eq ""} { return "" }
    return sha256-[lindex [Digest $f] 1]
  }

  proc Url {name} {
    join [lmap p [split $name /] { ::tfast::http::urlencode $p }] /
  }

  # The filter of the server: the long cache for an answer with the version
  # of the file it serves
  proc Leave {req resp} {
    set path [dict get $req path]
    if {![string match /public/* $path]} { return $resp }
    set v [dict getdef [dict get $req query] v ""]
    if {$v eq "" || [dict get $resp status] ni {200 304}} { return $resp }
    if {[version [string range $path 8 end]] ne $v} { return $resp }
    set age [cfg max_age 31536000]
    ::tfast::resp header $resp Cache-Control "public, max-age=$age, immutable"
  }

  proc FilterAsset {value args} { path $value }
  proc FilterIntegrity {value args} { integrity $value }

  proc configure {} {
    variable Digests {}
    ::SimpleTemplater::registerFilter -filter asset -proc ::trails::assets::FilterAsset
    ::SimpleTemplater::registerFilter -filter integrity -proc ::trails::assets::FilterIntegrity
    ::tfast::tfast register filter proc {leave ::trails::assets::Leave}
  }
}
