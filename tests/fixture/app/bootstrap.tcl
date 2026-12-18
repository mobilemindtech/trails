set ::hooks {}
trails::on boot { lappend ::hooks boot }
trails::on start { lappend ::hooks start }
trails::on stop { lappend ::hooks stop }
