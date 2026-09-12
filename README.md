# Babylon — Multi-Cloud Terraform

Personal infrastructure across AWS (Lightsail) and GCP, one directory per cloud
with independent state.

## Prerequisites

- [Terraform](https://developer.hashicorp.com/terraform/install) >= 1.5
- [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/install-cliv2.html) configured (`aws configure`)
- [gcloud CLI](https://cloud.google.com/sdk/docs/install) authenticated (`gcloud auth application-default login`)
- `jq` (for the SSH shortcut in the Makefile)

## Project Structure

```
.
├── aws/                 # AWS Lightsail stack (own state)
│   ├── versions.tf      # Terraform + provider versions
│   ├── provider.tf      # AWS provider config + default tags
│   ├── variables.tf     # All input variable definitions
│   ├── main.tf          # Core resources (instances, IPs, firewall, DNS)
│   ├── outputs.tf       # Instance details, IPs, SSH commands
│   ├── terraform.tfvars # Your configuration (edit this)
│   ├── scripts/         # user_data templates and helpers
│   └── keys/            # Generated SSH keys (git-ignored)
├── gcp/                 # GCP stack (own state)
│   ├── versions.tf
│   ├── provider.tf      # google provider, one alias per project
│   ├── variables.tf
│   └── main.tf          # Resources (empty until imported/created)
└── Makefile             # aws-* / gcp-* commands
```

## Quick Start

```bash
# AWS
vim aws/terraform.tfvars
make aws-init
make aws-plan     # review what will change
make aws-apply

# GCP
make gcp-init
make gcp-plan
make gcp-apply

# SSH into any instance, either cloud (run bare to list names)
make ssh          # lists: overlay, ubuntu-1, gcp-overlay, gcp-db, sandbox
make ssh gcp-db
make ssh gcp-overlay
```

## Common Operations

```bash
# List available OS images / instance sizes (Lightsail)
make list-blueprints
make list-bundles

# Check running instances and static IPs
make list-instances
make list-static-ips

# Format and validate both stacks
make fmt
make validate

# Tear down one cloud
make aws-destroy
make gcp-destroy
```

## Adding Lightsail Instances

Add entries to the `instances` map in `aws/terraform.tfvars`:

```hcl
instances = {
  app-1 = {
    blueprint_id      = "ubuntu_24_04"
    bundle_id         = "small_3_0"
    availability_zone = "a"
    static_ip         = true
    tags              = { Role = "app" }
  }
}
```

Then run `make aws-plan && make aws-apply`.

Note: `user_data` only runs at instance creation. The instance resources use
`ignore_changes = [user_data]`, so editing user_data later will not force a
replacement of a live instance.

## Adding GCP Resources

Declare the resource in `gcp/main.tf`, then either apply (new resources) or
import (existing ones):

```bash
terraform -chdir=gcp import google_storage_bucket.foo <project>/<bucket-name>
```

The default provider targets `nodal-formula-457017-p9`; the
`google.abiding_sunset` alias targets `abiding-sunset-457809-q0`.

The dedicated Overlay PostgreSQL VM is defined in `gcp/database.tf`.
See [database provisioning and migration gates](gcp/DATABASE.md). Use
`make ssh gcp-db` to reach it through the existing Overlay app VM.

The former AWS `db` / Temporal host was retired following the GCP cutover.
See the [retirement and recovery record](aws/DB-RETIREMENT-20260913.md).
Other AWS machines and the ECR deployment registries are outside that retirement.

## Per-Instance Firewall Rules

The current setup applies the same firewall rules to all Lightsail instances.
If you need per-instance rules, change `firewall_rules` from a global variable
to a field inside each instance object in `aws/variables.tf`.

## Remote State

For team use, uncomment the S3 backend block in `aws/versions.tf` and create
the bucket + DynamoDB table first:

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
