# -----------------------------------------------------------------------------
# Instance Details
# -----------------------------------------------------------------------------
output "instances" {
  description = "Map of instance details"
  value = {
    for k, v in aws_lightsail_instance.this : k => {
      name       = v.name
      public_ip  = v.public_ip_address
      private_ip = v.private_ip_address
      username   = v.username
      blueprint  = v.blueprint_id
      bundle     = v.bundle_id
      arn        = v.arn
    }
  }
}

# -----------------------------------------------------------------------------
# Static IPs
# -----------------------------------------------------------------------------
output "static_ips" {
  description = "Map of allocated static IPs"
  value = {
    for k, v in aws_lightsail_static_ip.this : k => {
      ip_address = v.ip_address
      arn        = v.arn
    }
  }
}

# -----------------------------------------------------------------------------
# SSH Connection Commands
# -----------------------------------------------------------------------------
output "ssh_commands" {
  description = "SSH commands to connect to each instance"
  value = {
    for k, v in aws_lightsail_instance.this : k => join(" ", [
      "ssh -t",
      "-i ${var.create_key_pair ? "keys/${var.project}-${var.environment}.pem" : "~/.ssh/${var.existing_key_pair_name}"}",
      "${v.username}@${try(aws_lightsail_static_ip.this[k].ip_address, v.public_ip_address)}"
    ])
  }
}

# -----------------------------------------------------------------------------
# SSH Private Key Path
# -----------------------------------------------------------------------------
output "private_key_file" {
  description = "Path to the generated SSH private key"
  value       = var.create_key_pair ? "keys/${var.project}-${var.environment}.pem" : "using existing key: ${var.existing_key_pair_name}"
}
