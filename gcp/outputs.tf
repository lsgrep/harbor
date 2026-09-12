# -----------------------------------------------------------------------------
# Instance Details
# -----------------------------------------------------------------------------
output "sandbox_instance" {
  description = "Sandbox host details"
  value = {
    name       = google_compute_instance.sandbox.name
    zone       = google_compute_instance.sandbox.zone
    public_ip  = google_compute_instance.sandbox.network_interface[0].access_config[0].nat_ip
    private_ip = google_compute_instance.sandbox.network_interface[0].network_ip
  }
}

output "overlay_instance" {
  description = "Overlay VM details"
  value = {
    name       = google_compute_instance.overlay.name
    zone       = google_compute_instance.overlay.zone
    public_ip  = google_compute_address.overlay.address
    private_ip = google_compute_instance.overlay.network_interface[0].network_ip
    ssh        = "ssh ubuntu@${google_compute_address.overlay.address}"
  }
}

output "database_instance" {
  description = "Private database VM (no passwords or DSNs in Terraform)"
  value = {
    name         = google_compute_instance.database.name
    zone         = google_compute_instance.database.zone
    private_ip   = google_compute_address.database_private.address
    machine_type = google_compute_instance.database.machine_type
    data_disk    = google_compute_disk.database_data.name
    snapshots    = google_compute_resource_policy.database_snapshots.name
    ssh          = "ssh -J ubuntu@${google_compute_address.overlay.address} ubuntu@${google_compute_address.database_private.address}"
  }
}

# Keys namespaced so they don't clash with the AWS ssh_commands map
# (both clouds have an instance named "overlay").
output "ssh_commands" {
  description = "SSH commands for GCP instances, merged with AWS by `make ssh`"
  value = {
    "gcp-overlay" = "ssh ubuntu@${google_compute_address.overlay.address}"
    "gcp-db"      = "ssh -J ubuntu@${google_compute_address.overlay.address} ubuntu@${google_compute_address.database_private.address}"
    "sandbox"     = try("ssh ubuntu@${google_compute_instance.sandbox.network_interface[0].access_config[0].nat_ip}", "no public IP (egress-locked)")
  }
}
