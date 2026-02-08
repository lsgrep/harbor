# =============================================================================
# terraform.tfvars — configured for existing resources
# =============================================================================

project     = "yusup-lab"
environment = "dev"
region      = "ap-northeast-1"

# -----------------------------------------------------------------------------
# Instances (imported from existing AWS resources)
# -----------------------------------------------------------------------------
instances = {
  overlay = {
    name              = "overlay"
    blueprint_id      = "ubuntu_24_04"
    bundle_id         = "medium_3_0"
    availability_zone = "a"
    static_ip         = false  # Already configured in AWS, not managed by Terraform
    tags              = {}
  }

  ubuntu-1 = {
    name              = "Ubuntu-1"
    blueprint_id      = "ubuntu_24_04"
    bundle_id         = "nano_3_0"
    availability_zone = "a"
    static_ip         = false  # Already configured in AWS, not managed by Terraform
    tags              = {}
  }

  openclaw = {
    name              = "openclaw"
    blueprint_id      = "ubuntu_24_04"
    bundle_id         = "small_3_0"
    availability_zone = "a"
    static_ip         = true
    tags              = { Role = "openclaw" }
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
  }
]

# -----------------------------------------------------------------------------
# SSH Key (using existing key pair)
# -----------------------------------------------------------------------------
create_key_pair        = false
existing_key_pair_name = "id_ed25519"
