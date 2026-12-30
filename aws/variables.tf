# -----------------------------------------------------------------------------
# General
# -----------------------------------------------------------------------------
variable "project" {
  description = "Project name used for resource naming and tagging"
  type        = string
  default     = "lightsail-lab"
}

variable "environment" {
  description = "Environment name (e.g. dev, staging, prod)"
  type        = string
  default     = "dev"
}

variable "region" {
  description = "AWS region (primary)"
  type        = string
  default     = "ap-southeast-1"
}

variable "us_region" {
  description = "US AWS region"
  type        = string
  default     = "us-east-1"
}

# -----------------------------------------------------------------------------
# Instances
# -----------------------------------------------------------------------------
variable "instances" {
  description = <<-EOT
    Map of Lightsail instances to create.
    Each key is the instance name. Values:
      - blueprint_id:    OS or app image (e.g. "ubuntu_22_04", "amazon_linux_2023")
      - bundle_id:       Plan size (e.g. "nano_3_0", "micro_3_0", "small_3_0", "medium_3_0")
      - availability_zone: AZ suffix (e.g. "a", "b", "c") — appended to region
      - static_ip:       Whether to allocate and attach a static IP
      - name:            Custom instance name (optional, defaults to generated name)
      - static_ip_name:  Custom static IP name (optional, defaults to generated name)
      - user_data:       Cloud-init script to run on first boot (optional)
      - tags:            Additional tags for this instance (optional)
  EOT

  type = map(object({
    blueprint_id       = string
    bundle_id          = string
    availability_zone  = optional(string, "a")
    static_ip          = optional(bool, true)
    name               = optional(string, "")
    static_ip_name     = optional(string, "")
    user_data          = optional(string, "")
    user_data_template = optional(string, "")
    tags               = optional(map(string), {})
  }))
}

variable "us_instances" {
  description = "Map of Lightsail instances to create in the US region (optional per-instance firewall rules)"

  type = map(object({
    blueprint_id       = string
    bundle_id          = string
    availability_zone  = optional(string, "a")
    static_ip          = optional(bool, true)
    name               = optional(string, "")
    static_ip_name     = optional(string, "")
    user_data          = optional(string, "")
    user_data_template = optional(string, "")
    tags               = optional(map(string), {})
    firewall_rules = optional(list(object({
      from_port = number
      to_port   = number
      protocol  = string
      cidrs     = list(string)
    })))
  }))

  default = {}
}

# -----------------------------------------------------------------------------
# Firewall / Ports
# -----------------------------------------------------------------------------
variable "us_ssh_cidrs" {
  description = "Operator IPv4 CIDRs for SSH, keyed by US instance with custom firewall rules"
  type        = map(list(string))
  default     = {}
}

variable "firewall_rules" {
  description = <<-EOT
    Default firewall rules. US instances may override this list.
    Each rule:
      - from_port: Start port
      - to_port:   End port
      - protocol:  "tcp" | "udp" | "all"
      - cidrs:     List of CIDR blocks (use ["0.0.0.0/0"] for open)
  EOT

  type = list(object({
    from_port = number
    to_port   = number
    protocol  = string
    cidrs     = list(string)
  }))

  default = [
    {
      from_port = 22
      to_port   = 22
      protocol  = "tcp"
      cidrs     = ["0.0.0.0/0"] # TODO: restrict to your IP
    },
    {
      from_port = 80
      to_port   = 80
      protocol  = "tcp"
      cidrs     = ["0.0.0.0/0"]
    },
    {
      from_port = 443
      to_port   = 443
      protocol  = "tcp"
      cidrs     = ["0.0.0.0/0"]
    }
  ]
}

# -----------------------------------------------------------------------------
# SSH Key
# -----------------------------------------------------------------------------
variable "create_key_pair" {
  description = "Whether to generate a new SSH key pair via Terraform"
  type        = bool
  default     = true
}

variable "existing_key_pair_name" {
  description = "Name of an existing Lightsail key pair to use (if create_key_pair = false)"
  type        = string
  default     = ""
}

variable "us_key_pair_public_key" {
  description = "Public key to create a Lightsail key pair in the US region (required when us_instances is non-empty and create_key_pair = false)"
  type        = string
  default     = ""
}

# -----------------------------------------------------------------------------
# DNS (optional)
# -----------------------------------------------------------------------------
# -----------------------------------------------------------------------------
# Database (optional)
# -----------------------------------------------------------------------------
variable "database" {
  description = <<-EOT
    Lightsail managed PostgreSQL database configuration.
      - create:               Set to true to provision the database
      - name:                 Custom resource name (defaults to <project>-<env>-db)
      - master_database_name: Name of the initial database
      - master_username:      Master username
      - availability_zone:    AZ suffix (e.g. "a") — appended to region
      - publicly_accessible:  Expose the database endpoint publicly
      - skip_final_snapshot:  Skip snapshot on destroy (safe for dev)
      - apply_immediately:    Apply changes immediately instead of next window
  EOT

  type = object({
    create               = optional(bool, false)
    name                 = optional(string, "")
    master_database_name = optional(string, "app")
    master_username      = optional(string, "postgres")
    availability_zone    = optional(string, "a")
    publicly_accessible  = optional(bool, false)
    skip_final_snapshot  = optional(bool, true)
    apply_immediately    = optional(bool, true)
  })

  default = {}
}

variable "database_password" {
  description = "Master password for the Lightsail database. Set via TF_VAR_database_password env var."
  type        = string
  sensitive   = true
  default     = ""
}

variable "temporal_password" {
  description = "Password for the temporal PostgreSQL user. Set via TF_VAR_temporal_password env var."
  type        = string
  sensitive   = true
  default     = ""
}

variable "domain_name" {
  description = "Domain name to create a Lightsail DNS zone for (leave empty to skip)"
  type        = string
  default     = ""
}

variable "dns_records" {
  description = <<-EOT
    DNS records to create in the Lightsail DNS zone.
    Each key is a friendly name. Values:
      - name:   Record name (e.g. "app", "www", "@")
      - type:   Record type ("A", "CNAME", "TXT", etc.)
      - target: Record value — use "static_ip:<instance_key>" to auto-resolve
  EOT

  type = map(object({
    name   = string
    type   = string
    target = string
  }))
  default = {}
}
