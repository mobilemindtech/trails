package require tjit
package require base64
package require base32

# Cryptography for authentication, from OpenSSL's libcrypto through the
# FFI of tjit: random bytes, HMAC and PBKDF2.
namespace eval ::trails::auth::crypto {

  variable loaded 0

  namespace export random_bytes hmac pbkdf2 equal b64url b64url_decode random_token

  proc Load {} {
    variable loaded
    if {$loaded} { return }
    try {
      tjit::ffi::lib trails_crypto {libcrypto.so.3 libcrypto.so libcrypto.3.dylib libcrypto.dylib libcrypto-3-x64.dll}
      tjit::ffi::func trails_crypto EVP_sha256 {} pointer
      tjit::ffi::func trails_crypto EVP_sha1 {} pointer
      tjit::ffi::func trails_crypto RAND_bytes {buf:bytes[num]:out num:int} int
      tjit::ffi::func trails_crypto HMAC \
        {md:pointer key:bytes keylen:int data:bytes n:ulong out:bytes[64]:out outlen:uint:out} pointer
      tjit::ffi::func trails_crypto PKCS5_PBKDF2_HMAC \
        {pass:bytes passlen:int salt:bytes saltlen:int iter:int md:pointer keylen:int out:bytes[keylen]:out} int
    } on error {err} {
      return -code error -errorcode {TRAILS CRYPTO} "authentication needs OpenSSL's libcrypto: $err"
    }
    set loaded 1
  }

  proc Bytes {s} {
    # text as UTF-8; a byte array stays as it is
    encoding convertto utf-8 $s
  }

  # n random bytes from the system's generator
  proc random_bytes {n} {
    Load
    if {[RAND_bytes buf $n] != 1} {
      return -code error -errorcode {TRAILS CRYPTO} "RAND_bytes failed"
    }
    return $buf
  }

  # A random token: n bytes in base64url
  proc random_token {{n 32}} {
    b64url [random_bytes $n]
  }

  # HMAC of data with key: algo sha256 or sha1. Bytes
  proc hmac {algo key data} {
    Load
    set md [switch -- $algo {
      sha256 { EVP_sha256 }
      sha1 { EVP_sha1 }
      default { return -code error -errorcode {TRAILS CRYPTO} "unknown algorithm $algo" }
    }]
    set key [binary_or_utf8 $key]
    set data [binary_or_utf8 $data]
    if {[HMAC $md $key [string length $key] $data [string length $data] out len] eq ""} {
      return -code error -errorcode {TRAILS CRYPTO} "HMAC failed"
    }
    string range $out 0 [expr {$len - 1}]
  }

  # PBKDF2-HMAC-SHA256 of a password (text) with a salt (bytes)
  proc pbkdf2 {password salt iterations {len 32}} {
    Load
    set pass [Bytes $password]
    if {[PKCS5_PBKDF2_HMAC $pass [string length $pass] $salt [string length $salt] \
           $iterations [EVP_sha256] $len out] != 1} {
      return -code error -errorcode {TRAILS CRYPTO} "PBKDF2 failed"
    }
    return $out
  }

  # Bytes are kept; text with characters above 255 is written in UTF-8
  proc binary_or_utf8 {s} {
    if {[regexp {[^\x00-\xff]} $s]} {
      return [Bytes $s]
    }
    return $s
  }

  # Compare in constant time (for the same length)
  proc equal {a b} {
    if {[string length $a] != [string length $b]} {
      return 0
    }
    set diff 0
    foreach x [split $a ""] y [split $b ""] {
      set diff [expr {$diff | ([scan $x %c] ^ [scan $y %c])}]
    }
    expr {$diff == 0}
  }

  proc b64url {bytes} {
    string map {+ - / _ = ""} [base64::encode -maxlen 0 $bytes]
  }

  proc b64url_decode {text} {
    set s [string map {- + _ /} $text]
    append s [string repeat = [expr {(4 - [string length $s] % 4) % 4}]]
    base64::decode $s
  }
}

# Passwords: pbkdf2_sha256$ITERATIONS$SALT$HASH (base64url)
namespace eval ::trails::auth::password {

  variable iterations 600000

  namespace export hash verify

  proc hash {password {iterations ""}} {
    if {$iterations eq ""} {
      set iterations $::trails::auth::password::iterations
    }
    set salt [::trails::auth::crypto::random_bytes 16]
    set h [::trails::auth::crypto::pbkdf2 $password $salt $iterations]
    format {pbkdf2_sha256$%d$%s$%s} $iterations \
      [::trails::auth::crypto::b64url $salt] [::trails::auth::crypto::b64url $h]
  }

  proc verify {password stored} {
    set parts [split $stored $]
    if {[llength $parts] != 4 || [lindex $parts 0] ne "pbkdf2_sha256"} {
      return 0
    }
    lassign $parts - iterations salt h
    if {![string is integer -strict $iterations] || $iterations < 1} {
      return 0
    }
    if {[catch {
      set salt [::trails::auth::crypto::b64url_decode $salt]
      set h [::trails::auth::crypto::b64url_decode $h]
    }]} {
      return 0
    }
    set got [::trails::auth::crypto::pbkdf2 $password $salt $iterations [string length $h]]
    ::trails::auth::crypto::equal $got $h
  }

  # Does the hash use fewer iterations than now? (rehash on login)
  proc outdated {stored} {
    variable iterations
    set n [lindex [split $stored $] 1]
    expr {![string is integer -strict $n] || $n < $iterations}
  }
}

# TOTP (RFC 6238), as Google Authenticator and others: 6 digits, 30 s,
# HMAC-SHA1, the secret in base32
namespace eval ::trails::auth::totp {

  namespace export secret code verify step_of uri

  # A new secret: 20 random bytes in base32
  proc secret {} {
    string trimright [base32::encode [::trails::auth::crypto::random_bytes 20]] =
  }

  proc Key {secret} {
    set s [string toupper [string map {" " "" - ""} $secret]]
    append s [string repeat = [expr {(8 - [string length $s] % 8) % 8}]]
    base32::decode $s
  }

  # The code of a moment (seconds, now by default)
  proc code {secret {time ""} {digits 6} {step 30}} {
    if {$time eq ""} { set time [clock seconds] }
    set counter [expr {$time / $step}]
    set msg [binary format W $counter]
    set mac [::trails::auth::crypto::hmac sha1 [Key $secret] $msg]
    set offset [expr {[scan [string index $mac end] %c] & 0x0f}]
    binary scan [string range $mac $offset [expr {$offset + 3}]] Iu n
    format %0${digits}d [expr {($n & 0x7fffffff) % (10 ** $digits)}]
  }

  # Is the code right now, or window steps before or after?
  proc verify {secret code {window 1} {time ""}} {
    expr {[step_of $secret $code $window $time] ne ""}
  }

  # The step (time / 30) of the code, or "" when it is not right now or
  # window steps before or after. Keeping the last step used refuses a
  # code used twice
  proc step_of {secret code {window 1} {time ""}} {
    set code [string map {" " ""} $code]
    if {![regexp {^[0-9]{6}$} $code] || $secret eq ""} {
      return ""
    }
    if {$time eq ""} { set time [clock seconds] }
    set found ""
    for {set i -$window} {$i <= $window} {incr i} {
      set t [expr {$time + 30 * $i}]
      if {[::trails::auth::crypto::equal [code $secret $t] $code]} {
        set found [expr {$t / 30}]
      }
    }
    return $found
  }

  # otpauth:// URI for the QR code of the authenticator apps
  proc uri {secret account issuer} {
    set label [Enc "$issuer:$account"]
    return "otpauth://totp/$label?secret=$secret&issuer=[Enc $issuer]&algorithm=SHA1&digits=6&period=30"
  }

  proc Enc {s} {
    set out ""
    foreach b [split [encoding convertto utf-8 $s] ""] {
      if {[string is alnum -strict $b] && [scan $b %c] < 128 || $b in {. _ ~ -}} {
        append out $b
      } else {
        append out [format %%%02X [scan $b %c]]
      }
    }
    return $out
  }
}
