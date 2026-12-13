locals {
  roles = {
    admin   = ["admin", "ymq.admin"]
    storage = ["admin", "storage.admin"]
    writer  = ["api", "ymq.writer"]
    reader  = ["worker", "ymq.reader"]
    upload  = ["worker", "storage.uploader"]
    manager = ["ig", "editor"]
  }
}
resource "yandex_iam_service_account" "sa" {
  for_each = toset(["admin", "api", "worker", "ig", "proxy"])
  name     = "ipr-${each.key}"
}
resource "yandex_resourcemanager_folder_iam_member" "access" {
  for_each  = local.roles
  folder_id = var.folder_id
  role      = each.value[1]
  member    = "serviceAccount:${yandex_iam_service_account.sa[each.value[0]].id}"
}
resource "yandex_iam_service_account_static_access_key" "key" {
  for_each           = toset(["admin", "worker", "api"])
  service_account_id = yandex_iam_service_account.sa[each.key].id
  depends_on         = [yandex_resourcemanager_folder_iam_member.access]
}
resource "yandex_message_queue" "jobs" {
  name                       = "ipr-jobs"
  access_key                 = yandex_iam_service_account_static_access_key.key["admin"].access_key
  secret_key                 = yandex_iam_service_account_static_access_key.key["admin"].secret_key
  visibility_timeout_seconds = 150
  receive_wait_time_seconds  = 10
}
resource "yandex_storage_bucket" "results" {
  bucket        = "ipr4-${var.folder_id}"
  access_key    = yandex_iam_service_account_static_access_key.key["admin"].access_key
  secret_key    = yandex_iam_service_account_static_access_key.key["admin"].secret_key
  force_destroy = true
}
resource "yandex_function" "api" {
  name              = "ipr-submit"
  runtime           = "python312"
  entrypoint        = "api.handler"
  memory            = 256
  execution_timeout = 20
  user_hash         = filebase64sha256("api.zip")
  content { zip_filename = "api.zip" }
  environment = {
    QUEUE  = yandex_message_queue.jobs.id
    KEY_ID = yandex_iam_service_account_static_access_key.key["api"].access_key
    SECRET = yandex_iam_service_account_static_access_key.key["api"].secret_key
  }
}
resource "yandex_function_iam_binding" "invoke" {
  function_id = yandex_function.api.id
  role        = "serverless.functions.invoker"
  members     = ["serviceAccount:${yandex_iam_service_account.sa["proxy"].id}"]
}
resource "yandex_compute_instance_group" "pool" {
  name               = "ipr-pool"
  folder_id          = var.folder_id
  service_account_id = yandex_iam_service_account.sa["ig"].id
  instance_template {
    platform_id = "standard-v3"
    resources {
      cores         = 2
      core_fraction = 20
      memory        = 1
    }
    scheduling_policy { preemptible = true }
    boot_disk {
      initialize_params {
        image_id = data.yandex_compute_image.ubuntu.id
        size     = 10
      }
    }
    network_interface {
      network_id         = yandex_vpc_network.net.id
      subnet_ids         = [yandex_vpc_subnet.private.id]
      security_group_ids = [yandex_vpc_security_group.private["worker"].id]
      nat                = false
    }
    metadata = {
      user-data = "#cloud-config\n${yamlencode({
        users = local.users
        write_files = [
          { path = "/opt/worker.py", content = file("worker.py") },
          { path = "/etc/ipr.json", permissions = "0600", content = jsonencode({
            queue = yandex_message_queue.jobs.id, bucket = yandex_storage_bucket.results.bucket,
            key   = yandex_iam_service_account_static_access_key.key["worker"].access_key,
          secret = yandex_iam_service_account_static_access_key.key["worker"].secret_key }) },
          { path = "/etc/systemd/system/worker.service", content = file("worker.service") },
        { path = "/opt/start.sh", content = file("start.sh") }]
        runcmd = ["systemctl daemon-reload", "systemctl enable --now worker"]
      })}"
    }
  }
  allocation_policy { zones = [var.zone] }
  deploy_policy {
    max_unavailable = 1
    max_creating    = 3
    max_expansion   = 0
    max_deleting    = 2
  }
  scale_policy {
    auto_scale {
      auto_scale_type        = "REGIONAL"
      initial_size           = 1
      min_zone_size          = 1
      max_size               = 3
      measurement_duration   = 60
      warmup_duration        = 60
      stabilization_duration = 180
      custom_rule {
        metric_name = "queue.messages.stored_count"
        service     = "message-queue"
        labels      = { queue = yandex_message_queue.jobs.name }
        metric_type = "GAUGE"
        rule_type   = "WORKLOAD"
        target      = 5
      }
    }
  }
  depends_on = [yandex_resourcemanager_folder_iam_member.access]
}
output "bucket" { value = yandex_storage_bucket.results.bucket }
