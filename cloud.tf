resource "hcloud_ssh_key" "ssh_key_for_hetzner" {
  name       = "ssh-key-for-hetzner"
  public_key = split("\n", trimspace(data.http.github_ssh_keys.response_body))[0]
}

resource "hcloud_network" "network" {
  name     = "private-network"
  ip_range = "10.0.0.0/16"
}

resource "hcloud_network_subnet" "network_subnet" {
  type         = "cloud"
  network_id   = hcloud_network.network.id
  network_zone = "eu-central"
  ip_range     = "10.0.0.0/16"
}

resource "hcloud_server" "web_server" {
  count       = var.web_servers_count
  name        = local.web_server_names[count.index]
  image       = var.operating_system
  server_type = var.server_type
  location    = var.region
  labels = {
    "ssh"  = "yes",
    "http" = "yes"
  }

  user_data = data.cloudinit_config.web_server_config[count.index].rendered

  network {
    network_id = hcloud_network.network.id
    alias_ips  = []
  }

  ssh_keys = [
    hcloud_ssh_key.ssh_key_for_hetzner.id
  ]

  public_net {
    ipv4_enabled = var.enable_ipv4
    ipv6_enabled = var.enable_ipv6
  }

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [user_data]
  }
}

resource "hcloud_server" "accessory_server" {
  count       = var.accessories_count
  name        = local.accessories_server_names[count.index]
  image       = var.operating_system
  server_type = var.server_type
  location    = var.region
  labels = {
    "http" = "no"
    "ssh"  = "no"
    "type" = "server"
  }

  user_data = data.cloudinit_config.accessories_config[count.index].rendered

  network {
    network_id = hcloud_network.network.id
    alias_ips  = []
  }

  ssh_keys = [
    hcloud_ssh_key.ssh_key_for_hetzner.id
  ]

  public_net {
    ipv4_enabled = var.enable_ipv4
    ipv6_enabled = var.enable_ipv6
  }

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [user_data]
  }
}

resource "hcloud_load_balancer" "web_load_balancer" {
  count              = local.enable_load_balancer ? 1 : 0
  name               = "web-load-balancer"
  load_balancer_type = "lb11"
  location           = var.region
}

resource "hcloud_load_balancer_target" "load_balancer_target" {
  count            = local.enable_load_balancer ? 1 : 0
  type             = "label_selector"
  load_balancer_id = hcloud_load_balancer.web_load_balancer[count.index].id
  label_selector   = "http=yes"
}

resource "hcloud_load_balancer_service" "load_balancer_service" {
  count            = local.enable_load_balancer ? 1 : 0
  load_balancer_id = hcloud_load_balancer.web_load_balancer[count.index].id
  protocol         = "http"

  http {
    sticky_sessions = true
  }

  health_check {
    protocol = "http"
    port     = 80
    interval = 10
    timeout  = 5
    retries  = 5

    http {
      path         = "/up"
      response     = "OK"
      tls          = false
      status_codes = ["200"]
    }
  }
}

resource "hcloud_load_balancer_network" "load_balancer_network" {
  count            = local.enable_load_balancer ? 1 : 0
  load_balancer_id = hcloud_load_balancer.web_load_balancer[count.index].id
  network_id       = hcloud_network.network.id
}

resource "hcloud_firewall" "block_all_except_ssh" {
  name = "allow-ssh"
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "22"
    source_ips = var.allowed_ssh_ips
  }

  apply_to {
    label_selector = "ssh=yes"
  }
}

resource "hcloud_firewall" "allow_http_https" {
  name = "allow-http-https"
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "80"
    source_ips = concat(local.cloudflare_ip_cidrs, var.allowed_http_ips)
  }

  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "443"
    source_ips = concat(local.cloudflare_ip_cidrs, var.allowed_https_ips)
  }

  apply_to {
    label_selector = "http=yes"
  }
}

resource "hcloud_firewall" "block_all_inbound_traffic" {
  name = "block-inbound_traffic"
  # Empty rule blocks all inbound traffic
  apply_to {
    label_selector = "ssh=no"
  }
}
