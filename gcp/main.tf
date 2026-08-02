# GCP resources
#
# To bring an existing resource under Terraform, add its block here and
# import it, e.g.:
#
#   terraform import google_storage_bucket.foo <project>/<bucket-name>

# -----------------------------------------------------------------------------
# Network (Tokyo)
# -----------------------------------------------------------------------------
resource "google_compute_network" "overlay" {
  name                    = "overlay"
  auto_create_subnetworks = false
}

resource "google_compute_subnetwork" "overlay_tokyo" {
  name          = "overlay-tokyo"
  region        = var.overlay_region
  network       = google_compute_network.overlay.id
  ip_cidr_range = "10.10.0.0/24"
}

# -----------------------------------------------------------------------------
# Firewall (public ports; WireGuard needs no ingress — this side initiates)
# -----------------------------------------------------------------------------
resource "google_compute_firewall" "overlay_web_ingress" {
  name    = "overlay-allow-ssh-web"
  network = google_compute_network.overlay.name

  allow {
    protocol = "tcp"
    ports    = ["22", "80", "443"]
  }

  # HTTP/3
  allow {
    protocol = "udp"
    ports    = ["443"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["overlay-web"]
}

# -----------------------------------------------------------------------------
# Static IP
# -----------------------------------------------------------------------------
resource "google_compute_address" "overlay" {
  name   = "overlay-ip"
  region = var.overlay_region
}

# -----------------------------------------------------------------------------
# Overlay VM (web + agent + redis + traefik compose stack)
# -----------------------------------------------------------------------------
resource "google_compute_instance" "overlay" {
  name         = "overlay"
  machine_type = "e2-medium" # 2 vCPU, 4 GB — parity with Lightsail medium_3_0
  zone         = "${var.overlay_region}-a"
  tags         = ["overlay-web"]

  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"
      size  = 80
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.overlay_tokyo.id
    access_config {
      nat_ip = google_compute_address.overlay.address
    }
  }

  metadata = {
    ssh-keys = "ubuntu:${var.ssh_public_key}"
  }

  # Runs on every boot; guarded so it only provisions once.
  metadata_startup_script = <<-EOT
    #!/bin/bash
    set -e
    [ -f /var/lib/overlay-provisioned ] && exit 0
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
      docker.io docker-compose-v2 wireguard rsync
    usermod -aG docker ubuntu
    systemctl enable --now docker
    touch /var/lib/overlay-provisioned
  EOT
}

# -----------------------------------------------------------------------------
# Sandbox pool (BIP-0030) — nested-virt Firecracker host
# Guest microVMs have no NIC, so user-code isolation never depends on these
# firewall rules; the egress lock is host-level defense in depth, flipped on
# after the host is baked (it blocks apt/downloads during provisioning).
# -----------------------------------------------------------------------------
resource "google_compute_subnetwork" "sandbox_tokyo" {
  name          = "sandbox-tokyo"
  region        = var.overlay_region
  network       = google_compute_network.overlay.id
  ip_cidr_range = "10.10.1.0/24"
}

resource "google_compute_firewall" "sandbox_manager_ingress" {
  name    = "sandbox-allow-manager"
  network = google_compute_network.overlay.name

  allow {
    protocol = "tcp"
    ports    = ["8000"]
  }

  source_ranges = [google_compute_subnetwork.overlay_tokyo.ip_cidr_range]
  target_tags   = ["sandbox-host"]
}

resource "google_compute_firewall" "sandbox_ssh_ingress" {
  name    = "sandbox-allow-ssh"
  network = google_compute_network.overlay.name

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["sandbox-host"]
}

# GCP firewalls are stateful: with egress denied the host still answers
# inbound manager/SSH connections; it just cannot initiate anything.
resource "google_compute_firewall" "sandbox_egress_lock" {
  count = var.sandbox_egress_locked ? 1 : 0

  name      = "sandbox-deny-egress"
  network   = google_compute_network.overlay.name
  direction = "EGRESS"
  priority  = 900

  deny {
    protocol = "all"
  }

  destination_ranges = ["0.0.0.0/0"]
  target_tags        = ["sandbox-host"]
}

resource "google_compute_instance" "sandbox" {
  name         = "sandbox-1"
  machine_type = "n2-standard-2" # nested virt requires N-series Intel; E2 cannot
  zone         = "${var.overlay_region}-a"
  tags         = ["sandbox-host"]

  advanced_machine_features {
    enable_nested_virtualization = true
  }

  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"
      size  = 50
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.sandbox_tokyo.id
    # Ephemeral public IP retained for administration; the post-bake firewall
    # blocks host-initiated egress without disrupting stateful SSH responses.
    access_config {}
  }

  metadata = {
    ssh-keys = "ubuntu:${var.ssh_public_key}"
  }

  metadata_startup_script = <<-EOT
    #!/bin/bash
    set -e
    [ -f /var/lib/sandbox-provisioned ] && exit 0
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
      docker.io python3-venv rsync e2fsprogs
    usermod -aG docker ubuntu
    usermod -aG kvm ubuntu
    systemctl enable --now docker
    touch /var/lib/sandbox-provisioned
  EOT
}
