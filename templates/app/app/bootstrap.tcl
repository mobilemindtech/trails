# Hooks of the application (see trails::on)

# every interpreter (each worker), after the application is loaded
trails::on boot {
}

# once, before serving
trails::on start {
}

# once, when the server stops
trails::on stop {
}
