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
  default     = true
}

variable "ssh_public_key" {
  description = "SSH public key installed for the ubuntu user"
  type        = string
  default     = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDwHnlhaPns/CfvjPAOq4VIdkpkPtbOT2qlcWGlPZ9KF yusup@lsgrep.com"
}

variable "database_machine_type" {
  description = "Dedicated database VM; tuning assumes at least 8 GB RAM"
  type        = string
  default     = "e2-standard-2"
}

variable "database_disk_gb" {
  description = "Separate retained SSD for all PostgreSQL data, WAL, and host credentials"
  type        = number
  default     = 100
  validation {
    condition     = var.database_disk_gb >= 100
    error_message = "Keep at least 100 GB for SSD performance, WAL, and restore headroom."
  }
}

variable "database_postgres_image" {
  description = "Immutable image matching the AWS PostgreSQL 16.14 / pgvector 0.8.2 source"
  type        = string
  default     = "pgvector/pgvector@sha256:00ba258a66dac104fd5171074a0084462a64a1369d8513f3d0a634e2f24d15bc"
  validation {
    condition     = can(regex("^pgvector/pgvector@sha256:[0-9a-f]{64}$", var.database_postgres_image))
    error_message = "Pin an audited pgvector image digest; do not use a floating tag."
  }
}
