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

# Keys namespaced so they don't clash with the AWS ssh_commands map
# (both clouds have an instance named "overlay").
output "ssh_commands" {
  description = "SSH commands for GCP instances, merged with AWS by `make ssh`"
  value = {
    "gcp-overlay" = "ssh ubuntu@${google_compute_address.overlay.address}"
    "sandbox"     = try("ssh ubuntu@${google_compute_instance.sandbox.network_interface[0].access_config[0].nat_ip}", "no public IP (egress-locked)")
  }
}
