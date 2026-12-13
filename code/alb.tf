resource "yandex_alb_target_group" "web" {
  name = "ipr-targets"
  dynamic "target" {
    for_each = toset(["web1", "web2"])
    content {
      subnet_id  = yandex_vpc_subnet.private.id
      ip_address = yandex_compute_instance.host[target.key].network_interface[0].ip_address
    }
  }
}
resource "yandex_alb_backend_group" "web" {
  name = "ipr-backends"
  http_backend {
    name             = "ipr-http"
    port             = 8080
    weight           = 1
    target_group_ids = [yandex_alb_target_group.web.id]
    load_balancing_config { panic_threshold = 0 }
    healthcheck {
      timeout             = "2s"
      interval            = "5s"
      healthy_threshold   = 2
      unhealthy_threshold = 2
      http_healthcheck { path = "/health" }
    }
  }
}
resource "yandex_alb_http_router" "router" { name = "ipr-router" }
resource "yandex_alb_virtual_host" "host" {
  name           = "ipr-host"
  http_router_id = yandex_alb_http_router.router.id
  route {
    name = "ipr-route"
    http_route {
      http_route_action {
        backend_group_id = yandex_alb_backend_group.web.id
        timeout          = "30s"
      }
    }
  }
}
resource "yandex_alb_load_balancer" "lb" {
  name               = "ipr-lb"
  network_id         = yandex_vpc_network.net.id
  security_group_ids = [yandex_vpc_security_group.edge["alb"].id]
  allocation_policy {
    location {
      zone_id   = var.zone
      subnet_id = yandex_vpc_subnet.edge.id
    }
  }
  listener {
    name = "ipr-listener"
    endpoint {
      address {
        external_ipv4_address {}
      }
      ports = [80]
    }
    http {
      handler { http_router_id = yandex_alb_http_router.router.id }
    }
  }
  depends_on = [yandex_alb_virtual_host.host]
}
output "lb" { value = yandex_alb_load_balancer.lb.listener[0].endpoint[0].address[0].external_ipv4_address[0].address }
