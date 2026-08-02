# =============================================================================
# terraform.tfvars — configured for existing resources
# =============================================================================

project     = "yusup-lab"
environment = "dev"
region      = "ap-northeast-1"
us_region   = "us-east-1"

# -----------------------------------------------------------------------------
# Instances (imported from existing AWS resources)
# -----------------------------------------------------------------------------
instances = {
  overlay = {
    name              = "overlay"
    blueprint_id      = "ubuntu_24_04"
    bundle_id         = "medium_3_0"
    availability_zone = "a"
    static_ip         = false # Already configured in AWS, not managed by Terraform
    tags              = {}
  }

  ubuntu-1 = {
    name              = "Ubuntu-1"
    blueprint_id      = "ubuntu_24_04"
    bundle_id         = "nano_3_0"
    availability_zone = "a"
    static_ip         = false # Already configured in AWS, not managed by Terraform
    tags              = {}
  }

  db = {
    name               = "db"
    blueprint_id       = "ubuntu_24_04"
    bundle_id          = "large_3_0" # 8 GB RAM, 2 vCPU, 160 GB SSD
    availability_zone  = "a"
    static_ip          = true
    tags               = { purpose = "database" }
    user_data_template = "scripts/db-init.sh.tpl"
  }

}

# -----------------------------------------------------------------------------
# Firewall Rules
# -----------------------------------------------------------------------------
firewall_rules = [
  {
    from_port = 22
    to_port   = 22
    protocol  = "tcp"
    cidrs     = ["0.0.0.0/0"]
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
  },
  {
    from_port = 443
    to_port   = 443
    protocol  = "udp"
    cidrs     = ["0.0.0.0/0"]
  },
  {
    from_port = 5432
    to_port   = 5432
    protocol  = "tcp"
    cidrs     = ["0.0.0.0/0"] # TODO: restrict to your IPs
  },
  {
    from_port = 51820
    to_port   = 51820
    protocol  = "udp"
    cidrs     = ["34.146.143.82/32"] # WireGuard from the GCP overlay VM only
  },
]

# -----------------------------------------------------------------------------
# US Region Instances
# -----------------------------------------------------------------------------
us_instances = {}

# -----------------------------------------------------------------------------
# Database
# -----------------------------------------------------------------------------
database = {
  create = false
}
# Set password via: export TF_VAR_database_password="your-password"

# -----------------------------------------------------------------------------
# SSH Key (using existing key pair)
# -----------------------------------------------------------------------------
create_key_pair        = false
existing_key_pair_name = "id_ed25519"
us_key_pair_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDwHnlhaPns/CfvjPAOq4VIdkpkPtbOT2qlcWGlPZ9KF yusup@lsgrep.com"
