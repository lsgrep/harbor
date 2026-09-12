# Dedicated PostgreSQL host. This is additive: no changes to the web, sandbox,
# AWS database, or production connection strings.
resource "google_compute_subnetwork" "database_tokyo" {
  name                     = "overlay-database-tokyo"
  region                   = var.overlay_region
  network                  = google_compute_network.overlay.id
  ip_cidr_range            = "10.10.2.0/28"
  private_ip_google_access = true
}

resource "google_compute_address" "database_private" {
  name         = "overlay-db-private"
  region       = var.overlay_region
  subnetwork   = google_compute_subnetwork.database_tokyo.id
  address_type = "INTERNAL"
  address      = "10.10.2.2"
}

resource "google_compute_firewall" "database_postgres" {
  name    = "overlay-db-from-app"
  network = google_compute_network.overlay.name
  allow {
    protocol = "tcp"
    ports    = ["5432"]
  }
  source_ranges = ["${google_compute_instance.overlay.network_interface[0].network_ip}/32"]
  target_tags   = ["overlay-db"]
}

resource "google_compute_firewall" "database_ssh" {
  name    = "overlay-db-ssh-from-app"
  network = google_compute_network.overlay.name
  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
  # Admin access is through the existing app VM; no public SSH ingress.
  source_ranges = ["${google_compute_instance.overlay.network_interface[0].network_ip}/32"]
  target_tags   = ["overlay-db"]
}

resource "google_compute_disk" "database_data" {
  name = "overlay-db-data"
  zone = "${var.overlay_region}-a"
  type = "pd-ssd"
  size = var.database_disk_gb
  labels = {
    role        = "database"
    environment = "production"
  }
  lifecycle {
    prevent_destroy = true
  }
}

resource "google_compute_resource_policy" "database_snapshots" {
  name   = "overlay-db-daily"
  region = var.overlay_region
  snapshot_schedule_policy {
    schedule {
      daily_schedule {
        days_in_cycle = 1
        start_time    = "18:00"
      }
    }
    retention_policy {
      max_retention_days    = 14
      on_source_disk_delete = "KEEP_AUTO_SNAPSHOTS"
    }
    snapshot_properties {
      storage_locations = [var.overlay_region]
      # Data and WAL share one disk: crash-consistent snapshots, not PITR.
      guest_flush = false
      labels = {
        role = "database-backup"
      }
    }
  }
}

resource "google_compute_disk_resource_policy_attachment" "database_snapshots" {
  name = google_compute_resource_policy.database_snapshots.name
  disk = google_compute_disk.database_data.name
  zone = google_compute_disk.database_data.zone
}

resource "google_compute_instance" "database" {
  name                = "overlay-db"
  machine_type        = var.database_machine_type
  zone                = "${var.overlay_region}-a"
  tags                = ["overlay-db"]
  deletion_protection = true
  labels = {
    role        = "database"
    environment = "production"
  }
  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2404-lts-amd64"
      size  = 20
      type  = "pd-balanced"
    }
  }
  attached_disk {
    source      = google_compute_disk.database_data.id
    device_name = "overlay-db-data"
    mode        = "READ_WRITE"
  }
  network_interface {
    subnetwork = google_compute_subnetwork.database_tokyo.id
    network_ip = google_compute_address.database_private.address
    # Outbound apt/image downloads without a dedicated Cloud NAT gateway.
    # No ingress from the internet is allowed, and Postgres only binds privately.
    access_config {}
  }
  # No service account / cloud API privileges are granted to the database VM.
  metadata = {
    ssh-keys               = "ubuntu:${var.ssh_public_key}"
    block-project-ssh-keys = "true"
    startup-script = templatefile("${path.module}/scripts/database-init.sh.tpl", {
      db_ip          = google_compute_address.database_private.address
      app_ip         = google_compute_instance.overlay.network_interface[0].network_ip
      postgres_image = var.database_postgres_image
    })
  }
  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }
  depends_on = [
    google_compute_firewall.database_postgres,
    google_compute_firewall.database_ssh,
    google_compute_disk_resource_policy_attachment.database_snapshots,
  ]
}
