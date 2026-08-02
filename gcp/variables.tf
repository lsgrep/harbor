variable "project" {
  description = "Default GCP project ID"
  type        = string
  default     = "nodal-formula-457017-p9"
}

variable "region" {
  description = "Default GCP region"
  type        = string
  default     = "us-central1"
}

variable "environment" {
  description = "Environment label applied to all resources"
  type        = string
  default     = "dev"
}

variable "overlay_region" {
  description = "Region for the overlay stack (near the Lightsail db box)"
  type        = string
  default     = "asia-northeast1"
}

variable "sandbox_egress_locked" {
  description = "Deny all egress from sandbox hosts (flip on after the host is baked)"
  type        = bool
  default     = false
}

variable "ssh_public_key" {
  description = "SSH public key installed for the ubuntu user"
  type        = string
  default     = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDwHnlhaPns/CfvjPAOq4VIdkpkPtbOT2qlcWGlPZ9KF yusup@lsgrep.com"
}
