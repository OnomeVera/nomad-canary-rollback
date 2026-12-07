variable "image" {
  type        = string
  description = "Full image reference, pinned by commit SHA (never :latest)"
}

variable "app_version" {
  type    = string
  default = "1.0.0"
}

variable "health_status" {
  type    = string
  default = "healthy"
}

variable "auto_revert" {
  type    = bool
  default = true
}

job "nomad-canary-demo" {

  datacenters = ["dc1"]
  type        = "service"

  group "web" {

    count = 2

    network {
      port "http" {
        to = 5000
      }
    }

    update {
      max_parallel      = 1
      canary            = 1
      auto_promote      = true
      auto_revert       = var.auto_revert

      health_check      = "checks"
      min_healthy_time  = "15s"
      healthy_deadline  = "2m"
      progress_deadline = "3m"
    }

    task "api" {
   shutdown_delay = "5s"

      driver = "docker"

      config {
        image = var.image
        ports = ["http"]
      }

      env {
        APP_VERSION   = var.app_version
        HEALTH_STATUS = var.health_status
      }

      service {
        name     = "nomad-canary-demo"
        provider = "consul"
        port     = "http"

        check {
          name     = "application-health"
          type     = "http"
          path     = "/health"
          interval = "5s"
          timeout  = "2s"
        }
      }

      resources {
        cpu    = 200
        memory = 128
      }
    }
  }
}
