# Harbor: Multi-Cloud Terraform for AWS Lightsail and Google Cloud (GCP)

Harbor is a working Terraform example for a small multi-cloud setup. It manages
AWS Lightsail instances and Google Compute Engine VMs, including a self-hosted
PostgreSQL 16 server with pgvector. Each cloud has its own directory and its own
Terraform state.

This repository holds personal infrastructure. It is not a reusable Terraform
module, and it is not related to the Harbor container registry. Replace the
project IDs, SSH keys, and firewall rules before you use the code.

**Contents:** [What it manages](#what-it-manages) ·
[Prerequisites](#prerequisites) · [Project structure](#project-structure) ·
[Quick start](#quick-start) · [Common operations](#common-operations) ·
[Guides](#guides) ·
[Add Lightsail instances](#add-aws-lightsail-instances-with-terraform) ·
[Add GCP resources](#add-or-import-gcp-resources) ·
[Firewall rules](#per-instance-firewall-rules) ·
[Remote state](#terraform-remote-state-on-s3)

## What It Manages

| Area | Resources | Code |
| --- | --- | --- |
| AWS Lightsail | Instances in two regions, static IPs, firewall ports, SSH keys, optional managed PostgreSQL and DNS | [`aws/main.tf`](aws/main.tf) |
| GCP network and web VM | VPC, subnets, firewall rules, static IP, Docker host on Compute Engine | [`gcp/main.tf`](gcp/main.tf) |
| GCP sandbox VM | Nested virtualization host for Firecracker microVMs, with an egress lock | [`gcp/main.tf`](gcp/main.tf) |
| PostgreSQL and pgvector on GCP | VM with no public ingress, separate SSD, TLS, SCRAM, daily snapshots | [`gcp/database.tf`](gcp/database.tf) |

## Prerequisites

- [Terraform](https://developer.hashicorp.com/terraform/install) >= 1.5
- [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/install-cliv2.html) configured (`aws configure`)
- [gcloud CLI](https://cloud.google.com/sdk/docs/install) authenticated (`gcloud auth application-default login`)
- `jq` (for the SSH shortcut in the Makefile)
- Node.js, Python 3, and ShellCheck (only for `make test` and `make lint`)

## Project Structure

```text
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
│   ├── main.tf          # Network, web VM, sandbox VM
│   ├── database.tf      # Private PostgreSQL VM, data disk, snapshots
│   ├── outputs.tf       # Instance details, SSH commands
│   └── scripts/         # Database bootstrap, migration, and checks
├── .github/workflows/   # CI: format, validate, lint, tests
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
make ssh          # lists the instance names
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

# Run the offline tests and linters (no cloud credentials needed)
make test
make lint

# Tear down one cloud
make aws-destroy
make gcp-destroy
```

## Guides

- [Run PostgreSQL 16 and pgvector on a private GCP VM](gcp/DATABASE.md)
- [Migrate PostgreSQL from AWS Lightsail to GCP: cutover record](gcp/DATABASE-MIGRATION-20260912.md)
- [Audit a source PostgreSQL server before migration](gcp/DATABASE-SOURCE-AUDIT.md)
- [Retire an AWS Lightsail database host safely](aws/DB-RETIREMENT-20260913.md)

## Add AWS Lightsail Instances with Terraform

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

## Add or Import GCP Resources

Declare the resource in `gcp/main.tf`, then either apply (new resources) or
import (existing ones):

```bash
terraform -chdir=gcp import google_storage_bucket.foo <project>/<bucket-name>
```

The default provider uses the `project` variable in `gcp/variables.tf`. The
`google.abiding_sunset` alias in `gcp/provider.tf` targets a second project.

The dedicated Overlay PostgreSQL VM is defined in `gcp/database.tf`.
See [database provisioning and migration gates](gcp/DATABASE.md). Use
`make ssh gcp-db` to reach it through the existing Overlay app VM.

The former AWS `db` / Temporal host was retired following the GCP cutover.
See the [retirement and recovery record](aws/DB-RETIREMENT-20260913.md).
Other AWS machines and the ECR deployment registries are outside that retirement.

## Per-Instance Firewall Rules

US Lightsail instances can set `firewall_rules` in their `us_instances` entry
to replace the global list. The standby relay in `us-east-1a` opens only TCP
80 and 443 for HTTP and HTTPS, and UDP 8443 for WebTransport.

For SSH on instances with custom rules, set the operator address in the
ignored file `aws/operator.auto.tfvars`. Replace the example address with
your public IPv4 address before planning.

```hcl
us_ssh_cidrs = { rodeo-relay-us = ["192.0.2.1/32"] }
```

Without this entry the relay has no SSH ingress. Use `make ssh rodeo-relay-us`
to connect after applying the rule. The relay's DNS-only A record should
match the address in `terraform -chdir=aws output -json static_ips`.

## Terraform Remote State on S3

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
