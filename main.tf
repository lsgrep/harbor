# -----------------------------------------------------------------------------
# SSH Key Pair
# -----------------------------------------------------------------------------
resource "tls_private_key" "this" {
  count     = var.create_key_pair ? 1 : 0
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "aws_lightsail_key_pair" "this" {
  count      = var.create_key_pair ? 1 : 0
  name       = "${var.project}-${var.environment}-key"
  public_key = tls_private_key.this[0].public_key_openssh
}

resource "local_file" "private_key" {
  count           = var.create_key_pair ? 1 : 0
  content         = tls_private_key.this[0].private_key_pem
  filename        = "${path.module}/keys/${var.project}-${var.environment}.pem"
  file_permission = "0600"
}

# -----------------------------------------------------------------------------
# Lightsail Instances
# -----------------------------------------------------------------------------
locals {
  instance_names = {
    for k, v in var.instances : k => v.name != "" ? v.name : "${var.project}-${var.environment}-${k}"
  }
  static_ip_names = {
    for k, v in var.instances : k => v.static_ip_name != "" ? v.static_ip_name : "${var.project}-${var.environment}-${k}-ip"
    if v.static_ip
  }
}

resource "aws_lightsail_instance" "this" {
  for_each = var.instances

  name              = local.instance_names[each.key]
  availability_zone = "${var.region}${each.value.availability_zone}"
  blueprint_id      = each.value.blueprint_id
  bundle_id         = each.value.bundle_id
  key_pair_name     = var.create_key_pair ? aws_lightsail_key_pair.this[0].name : var.existing_key_pair_name
  user_data         = each.value.user_data != "" ? each.value.user_data : null
  ip_address_type   = "dualstack"

  tags = merge(
    {
      Name     = local.instance_names[each.key]
      Instance = each.key
    },
    each.value.tags
  )
}

# -----------------------------------------------------------------------------
# Firewall Rules (public ports)
# -----------------------------------------------------------------------------
resource "aws_lightsail_instance_public_ports" "this" {
  for_each      = var.instances
  instance_name = aws_lightsail_instance.this[each.key].name

  dynamic "port_info" {
    for_each = var.firewall_rules
    content {
      from_port = port_info.value.from_port
      to_port   = port_info.value.to_port
      protocol  = port_info.value.protocol
      cidrs     = port_info.value.cidrs
    }
  }
}

# -----------------------------------------------------------------------------
# Static IPs
# -----------------------------------------------------------------------------
resource "aws_lightsail_static_ip" "this" {
  for_each = { for k, v in var.instances : k => v if v.static_ip }
  name     = local.static_ip_names[each.key]
}

resource "aws_lightsail_static_ip_attachment" "this" {
  for_each       = { for k, v in var.instances : k => v if v.static_ip }
  static_ip_name = aws_lightsail_static_ip.this[each.key].name
  instance_name  = aws_lightsail_instance.this[each.key].name
}

# -----------------------------------------------------------------------------
# DNS Zone (optional)
# -----------------------------------------------------------------------------
resource "aws_lightsail_domain" "this" {
  count       = var.domain_name != "" ? 1 : 0
  domain_name = var.domain_name
}

resource "aws_lightsail_domain_entry" "this" {
  for_each = var.domain_name != "" ? var.dns_records : {}

  domain_name = aws_lightsail_domain.this[0].domain_name
  name        = each.value.name
  type        = each.value.type

  # If target starts with "static_ip:", resolve to the actual IP
  target = (
    startswith(each.value.target, "static_ip:")
    ? aws_lightsail_static_ip.this[trimprefix(each.value.target, "static_ip:")].ip_address
    : each.value.target
  )
}
