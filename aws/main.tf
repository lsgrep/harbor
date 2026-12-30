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
  user_data = (
    each.value.user_data_template != ""
    ? templatefile("${path.module}/${each.value.user_data_template}", { db_password = var.database_password, temporal_password = var.temporal_password })
    : each.value.user_data != "" ? each.value.user_data : null
  )
  ip_address_type = "dualstack"

  # user_data only applies at creation; changing it would force replacement
  lifecycle {
    ignore_changes = [user_data]
  }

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
# US Region Key Pair
# -----------------------------------------------------------------------------
resource "aws_lightsail_key_pair" "us" {
  count      = length(var.us_instances) > 0 && var.us_key_pair_public_key != "" ? 1 : 0
  provider   = aws.us_east_1
  name       = var.existing_key_pair_name
  public_key = var.us_key_pair_public_key
}

# -----------------------------------------------------------------------------
# US Region Instances
# -----------------------------------------------------------------------------
locals {
  us_instance_names = {
    for k, v in var.us_instances : k => v.name != "" ? v.name : "${var.project}-${var.environment}-${k}"
  }
  us_static_ip_names = {
    for k, v in var.us_instances : k => v.static_ip_name != "" ? v.static_ip_name : "${var.project}-${var.environment}-${k}-ip"
    if v.static_ip
  }
}

resource "aws_lightsail_instance" "us" {
  for_each = var.us_instances
  provider = aws.us_east_1

  name              = local.us_instance_names[each.key]
  availability_zone = "${var.us_region}${each.value.availability_zone}"
  blueprint_id      = each.value.blueprint_id
  bundle_id         = each.value.bundle_id
  key_pair_name     = var.create_key_pair ? aws_lightsail_key_pair.this[0].name : (length(aws_lightsail_key_pair.us) > 0 ? aws_lightsail_key_pair.us[0].name : var.existing_key_pair_name)
  user_data = (
    each.value.user_data_template != ""
    ? templatefile("${path.module}/${each.value.user_data_template}", { db_password = var.database_password, temporal_password = var.temporal_password })
    : each.value.user_data != "" ? each.value.user_data : null
  )
  ip_address_type = "dualstack"

  # user_data only applies at creation; changing it would force replacement
  lifecycle {
    ignore_changes = [user_data]
  }

  tags = merge(
    {
      Name     = local.us_instance_names[each.key]
      Instance = each.key
    },
    each.value.tags
  )
}

resource "aws_lightsail_instance_public_ports" "us" {
  for_each      = var.us_instances
  provider      = aws.us_east_1
  instance_name = aws_lightsail_instance.us[each.key].name

  dynamic "port_info" {
    for_each = [
      for name, cidrs in var.us_ssh_cidrs : cidrs
      if name == each.key && each.value.firewall_rules != null && length(cidrs) > 0
    ]
    content {
      from_port = 22
      to_port   = 22
      protocol  = "tcp"
      cidrs     = port_info.value
    }
  }

  dynamic "port_info" {
    for_each = coalesce(each.value.firewall_rules, var.firewall_rules)
    content {
      from_port = port_info.value.from_port
      to_port   = port_info.value.to_port
      protocol  = port_info.value.protocol
      cidrs     = port_info.value.cidrs
    }
  }
}

resource "aws_lightsail_static_ip" "us" {
  for_each = { for k, v in var.us_instances : k => v if v.static_ip }
  provider = aws.us_east_1
  name     = local.us_static_ip_names[each.key]
}

resource "aws_lightsail_static_ip_attachment" "us" {
  for_each       = { for k, v in var.us_instances : k => v if v.static_ip }
  provider       = aws.us_east_1
  static_ip_name = aws_lightsail_static_ip.us[each.key].name
  instance_name  = aws_lightsail_instance.us[each.key].name
}

# -----------------------------------------------------------------------------
# Managed Database (optional)
# -----------------------------------------------------------------------------
locals {
  db_name = var.database.name != "" ? var.database.name : "${var.project}-${var.environment}-db"
}

resource "aws_lightsail_database" "this" {
  count = var.database.create ? 1 : 0

  relational_database_name = local.db_name
  availability_zone        = "${var.region}${var.database.availability_zone}"
  master_database_name     = var.database.master_database_name
  master_username          = var.database.master_username
  master_password          = var.database_password
  blueprint_id             = "postgres_16"
  bundle_id                = "micro_2_0"
  publicly_accessible      = var.database.publicly_accessible
  skip_final_snapshot      = var.database.skip_final_snapshot
  apply_immediately        = var.database.apply_immediately

  tags = {
    Name = local.db_name
  }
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
