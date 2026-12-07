
# Local Nomad development configuration

consul {
  address = "127.0.0.1:8500"
}

plugin "docker" {
  config {
    endpoint = "unix:///var/run/docker.sock"
  }
}
