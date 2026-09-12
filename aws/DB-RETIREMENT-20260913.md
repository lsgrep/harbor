# AWS database / Temporal retirement — 2026-09-13 (Singapore)

Status: complete. The source instance and dedicated static IP are deleted;
the manual recovery snapshot is available and retained.
This follows the separately verified [GCP production cutover](../gcp/DATABASE-MIGRATION-20260912.md).
The user explicitly requested retirement after confirming Temporal is unused.

## Scope

Account `247523262326`, region `ap-northeast-1`:

- Lightsail instance `db`, 8 GB / 2 vCPU / 160 GB system disk.
- Its public-port configuration, static-IP attachment, and static IP
  `yusup-lab-dev-db-ip` (`18.179.148.35`).
- PostgreSQL, Temporal server, and Temporal UI on that machine.
- The GCP app's obsolete `wg-quick@wg0` tunnel, whose sole peer was the old DB.

Not in scope: AWS `overlay`, `Ubuntu-1`, their static IPs, ECR repositories,
IAM, or other account resources. Overlay still deploys images from AWS ECR.
No application source cleanup or unrelated infrastructure changes are included.

## Pre-deletion evidence

- Current production web and agent use `overlay-db` / `10.10.2.2` with TLS.
  Both containers are healthy; public website health returns HTTP 200.
- After stopping the old services and disabling the tunnel, the live agent
  still connects to GCP PostgreSQL over TLS; pgvector is 0.8.2 and Brain health,
  notes, and threads endpoints all return HTTP 200.
- Source PostgreSQL had no remote application connections; only Temporal's
  own connections remained. Temporal's `default` namespace had no retained or
  running workflows and no schedules. Its one-day history retention means
  this does not claim that workflows never existed historically.
- Brain v3 removed the Temporal modules in Overlay commit `8d85616f` (June 12).
  No Temporal worker or configuration exists in the live app deployment.
- Stopped Temporal/UI, then PostgreSQL. `pg_controldata` confirmed the database
  cluster state was `shut down`, before stopping the Lightsail instance.
- No attached extra Lightsail disks, load balancers, DB alarms, or pre-existing
  instance snapshots.
- No Lightsail DNS zones. Route 53 inventory is unavailable to the current
  IAM identity; no Route 53 resources were modified.

## Recovery

Manual Lightsail snapshot: **`db-retired-20260913`**, from the cleanly stopped
160 GB instance. It preserves all databases (`overlay`, `app`, `temporal`,
`temporal_visibility`), Docker volumes/config, and source migration archives.
Created at 16:26 UTC on September 12; verified `available` before deletion at
approximately 16:47 UTC (September 13 in Singapore). AWS snapshot ARN:
`arn:aws:lightsail:ap-northeast-1:247523262326:InstanceSnapshot/05613bc7-6f4c-4579-b1a3-e3e1ffe2e051`.
The AWS snapshot was not itself restore-tested; the GCP snapshot was, as below.

The snapshot is tagged `ReviewAfter=2026-09-27`. This is a review date, NOT
automatic expiration; deletion needs a separate decision. Manual snapshots
[survive instance deletion](https://docs.aws.amazon.com/lightsail/latest/userguide/understanding-snapshots-in-amazon-lightsail.html)
and [continue to incur storage charges](https://docs.aws.amazon.com/lightsail/latest/userguide/delete-an-amazon-lightsail-instance.html).
The old static IP cannot be relied on after release.

The GCP data snapshot `overlay-db-postmigration-20260912` is independently
READY and was restored/tested during migration (zero bad checksums). The
final logical dump and verification manifest are on the GCP data disk at
`/srv/overlay-db/backups/overlay-gcp-20260912-final`.

The app tunnel is disabled, not erased. Its root-only backup is
`/var/backups/overlay-aws-retirement-20260913/wg0.conf` on the GCP app VM.
Do not re-enable it: its old endpoint will no longer belong to this stack.

Any AWS snapshot restore must start with no public database/Temporal ingress.
Retain the old Overlay HBA write fence. This is historical recovery data, not
a production rollback target: new GCP writes must be reconciled before any
switch. Snapshots/configs contain credentials and private data; restore access
is privileged and nothing from them belongs in Git.

## Terraform operation

Removed only the `db` entry from `aws/terraform.tfvars`, preventing recreation.
The saved targeted plan changes exactly these four resources, all deletions:

```
aws_lightsail_instance.this["db"]
aws_lightsail_instance_public_ports.this["db"]
aws_lightsail_static_ip_attachment.this["db"]
aws_lightsail_static_ip.this["db"]
```

The scope guard checks region, instance ARN/account, names, IP, and actions:

```sh
node --test aws/scripts/verify-db-retirement-plan.test.mjs
node aws/scripts/verify-db-retirement-plan.mjs aws/retire-db-20260913.tfplan
```

The baseline full plan already proposed public-port replacements for
`overlay` and `ubuntu-1`. Those were deliberately excluded, not fixed or
applied. Review that pre-existing drift separately before a full AWS apply.
Saved plans/state contain sensitive values and remain ignored by Git.

## Final verification

- Applied the saved, scope-checked plan: **0 added, 0 changed, 4 destroyed**.
- AWS instance inventory now contains only `overlay` and `Ubuntu-1`; both
  remain running at their original public IPs.
- Static-IP inventory contains only `overlay-ip` and `ceramic`; the old DB's
  `18.179.148.35` was released. Its address is no longer ours to use.
- The complete original AWS root disk is gone; recovery is from the retained
  snapshot, not the deleted host. No extra data disks were present.
- Post-deletion agent checks passed again: GCP PostgreSQL TLS, pgvector 0.8.2,
  Brain health, notes, and threads. The website also remains healthy.
- A reviewed refresh-only Terraform apply updated cached outputs without
  changing infrastructure; `make ssh` no longer offers the released DB IP.
- The full post-retirement plan still contains only the two pre-existing,
  unrelated public-port replacements noted above. No DB recreation is planned.
- The retired bundle's AWS-reported base price was USD 44/month. That compute
  charge ends with deletion; retained snapshot storage and other AWS resources
  still incur their own charges. This is not an account-wide AWS shutdown.
