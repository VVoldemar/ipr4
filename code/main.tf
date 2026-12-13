variable "folder_id" { type = string }
variable "admin_cidr" {
  type = string
  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && endswith(var.admin_cidr, "/32")
    error_message = "Use your public IPv4 with /32."
  }
}
variable "zone" { default = "ru-central1-a" }
provider "yandex" {
  folder_id = var.folder_id
  zone      = var.zone
}
data "yandex_compute_image" "ubuntu" { family = "ubuntu-2404-lts" }
resource "yandex_vpc_network" "net" { name = "ipr-net" }
resource "yandex_vpc_gateway" "nat" {
  name = "ipr-nat"
  shared_egress_gateway {}
}
resource "yandex_vpc_route_table" "out" {
  network_id = yandex_vpc_network.net.id
  static_route {
    destination_prefix = "0.0.0.0/0"
    gateway_id         = yandex_vpc_gateway.nat.id
  }
}
resource "yandex_vpc_subnet" "private" {
  name           = "ipr-private"
  zone           = var.zone
  network_id     = yandex_vpc_network.net.id
  v4_cidr_blocks = ["10.40.0.0/24"]
  route_table_id = yandex_vpc_route_table.out.id
}
resource "yandex_vpc_subnet" "edge" {
  name           = "ipr-edge"
  zone           = var.zone
  network_id     = yandex_vpc_network.net.id
  v4_cidr_blocks = ["10.40.1.0/24"]
}
resource "yandex_vpc_security_group" "edge" {
  for_each   = { jump = 22, alb = 80 }
  name       = "ipr-${each.key}"
  network_id = yandex_vpc_network.net.id
  ingress {
    protocol       = "TCP"
    port           = each.value
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
  dynamic "ingress" {
    for_each = each.key == "alb" ? [1] : []
    content {
      protocol          = "TCP"
      port              = 30080
      predefined_target = "loadbalancer_healthchecks"
    }
  }
  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}
resource "yandex_vpc_security_group" "private" {
  for_each   = toset(["web", "worker"])
  name       = "ipr-${each.key}"
  network_id = yandex_vpc_network.net.id
  ingress {
    protocol          = "TCP"
    port              = 22
    security_group_id = yandex_vpc_security_group.edge["jump"].id
  }
  dynamic "ingress" {
    for_each = each.key == "web" ? [1] : []
    content {
      protocol          = "TCP"
      port              = 8080
      security_group_id = yandex_vpc_security_group.edge["alb"].id
    }
  }
  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}
locals {
  key   = trimspace(file(pathexpand("~/.ssh/ipr4.pub")))
  users = [{ name = "ubuntu", shell = "/bin/bash", sudo = "ALL=(ALL) NOPASSWD:ALL", ssh_authorized_keys = [local.key] }]
}
resource "yandex_compute_instance" "host" {
  for_each           = toset(["jump", "web1", "web2"])
  name               = "ipr-${each.key}"
  hostname           = "ipr-${each.key}"
  platform_id        = "standard-v3"
  service_account_id = each.key == "jump" ? null : yandex_iam_service_account.sa["proxy"].id
  resources {
    cores         = 2
    core_fraction = 20
    memory        = 1
  }
  boot_disk {
    initialize_params {
      type     = "network-hdd"
      image_id = data.yandex_compute_image.ubuntu.id
      size     = 10
    }
  }
  network_interface {
    subnet_id          = each.key == "jump" ? yandex_vpc_subnet.edge.id : yandex_vpc_subnet.private.id
    nat                = each.key == "jump"
    security_group_ids = [each.key == "jump" ? yandex_vpc_security_group.edge["jump"].id : yandex_vpc_security_group.private["web"].id]
  }
  metadata = {
    user-data = "#cloud-config\n${yamlencode({
      users = local.users
      write_files = each.key == "jump" ? [] : [
        { path = "/opt/web.py", content = file("web.py") },
      { path = "/etc/systemd/system/web.service", content = templatefile("web.service.tftpl", { fid = yandex_function.api.id }) }]
      runcmd = each.key == "jump" ? [] : ["systemctl daemon-reload", "systemctl enable --now web"]
    })}"
  }
}
output "jump" { value = yandex_compute_instance.host["jump"].network_interface[0].nat_ip_address }
output "ips" { value = { for k, v in yandex_compute_instance.host : k => v.network_interface[0].ip_address } }
