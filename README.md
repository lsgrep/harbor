# Terraform AWS Lightsail

Manage Lightsail VMs, static IPs, firewall rules, and DNS — all from your terminal.

## Prerequisites

- [Terraform](https://developer.hashicorp.com/terraform/install) >= 1.5
- [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/install-cliv2.html) configured (`aws configure`)
- `jq` (for the SSH shortcut in the Makefile)

## Quick Start

```bash
# 1. Edit terraform.tfvars to match your needs
vim terraform.tfvars

# 2. Initialize & apply
make init
make plan    # review what will be created
make apply   # create resources

# 3. SSH into your instance
make ssh INSTANCE=app-1
# or manually:
ssh -i keys/yusup-lab-dev.pem ubuntu@<static-ip>
```

## Project Structure

```
.
├── versions.tf          # Terraform + provider versions
├── provider.tf          # AWS provider config + default tags
├── variables.tf         # All input variable definitions
├── main.tf              # Core resources (instances, IPs, firewall, DNS)
├── outputs.tf           # Instance details, IPs, SSH commands
├── terraform.tfvars     # Your configuration (edit this)
├── Makefile             # Convenience commands
├── .gitignore
└── keys/                # Generated SSH keys (git-ignored)
```

## Common Operations

```bash
# List available OS images
make list-blueprints

# List available instance sizes + pricing
make list-bundles

# Check running instances
make list-instances

# Check static IP allocations
make list-static-ips

# Format code
make fmt

# Tear down everything
make destroy
```

## Adding Instances

Add entries to the `instances` map in `terraform.tfvars`:

```hcl
instances = {
  app-1 = {
    blueprint_id      = "ubuntu_22_04"
    bundle_id         = "small_3_0"
    availability_zone = "a"
    static_ip         = true
    tags              = { Role = "app" }
  }
  worker = {
    blueprint_id      = "amazon_linux_2023"
    bundle_id         = "medium_3_0"
    availability_zone = "b"
    static_ip         = false
    user_data         = <<-EOF
      #!/bin/bash
      yum install -y docker && systemctl enable --now docker
    EOF
    tags              = { Role = "worker" }
  }
}
```

Then run `make plan && make apply`.

## Per-Instance Firewall Rules

The current setup applies the same firewall rules to all instances. If you need
per-instance rules, change `firewall_rules` from a global variable to a field
inside each instance object in `variables.tf`.

## Remote State

For team use, uncomment the S3 backend block in `versions.tf` and create the
bucket + DynamoDB table first:

```bash
aws s3api create-bucket \
  --bucket your-terraform-state-bucket \
  --region ap-southeast-1 \
  --create-bucket-configuration LocationConstraint=ap-southeast-1

aws dynamodb create-table \
  --table-name terraform-locks \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --region ap-southeast-1
```
