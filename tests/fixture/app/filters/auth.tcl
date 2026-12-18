# a fake authentication: ?user=NAME&roles=a,b
proc ::fake_auth {req} {
  set user [req query $req user]
  if {$user ne ""} {
    set req [req set $req user $user]
    set req [req set $req roles [split [req query $req roles] ,]]
  }
  return $req
}
proc ::mark {req resp} { resp header $resp X-Mark api }
::tfast::tfast register filter proc {enter ::fake_auth}
