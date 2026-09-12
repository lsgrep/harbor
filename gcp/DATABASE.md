# Overlay database VM

Dedicated self-managed PostgreSQL in the existing Tokyo Overlay VPC.
Defined in `database.tf`; this stack never changes application DSNs or the
AWS database. Provisioning and production cutover are separate operations.

**Production cutover completed 2026-09-12.** See the
[migration and recovery verification](DATABASE-MIGRATION-20260912.md). The
provisioning instructions below remain the bootstrap/migration runbook.

The old AWS host was subsequently retired with separate user authorization.
Its full disk is retained as a manual recovery snapshot; the old VM/IP and
app-to-AWS WireGuard tunnel are no longer operational. See the
[AWS retirement record](../aws/DB-RETIREMENT-20260913.md).

## Topology

- Project: `nodal-formula-457017-p9`, zone: `asia-northeast1-a`.
- VM: `overlay-db`, `e2-standard-2` (2 vCPU / 8 GB RAM).
- Reserved private address: `10.10.2.2`; dedicated subnet: `10.10.2.0/28`.
- PostgreSQL and SSH ingress: only the app VM, `10.10.0.2/32`.
- Ephemeral external IP provides outbound package/image downloads without
  Cloud NAT; no public ingress is allowed. No VM service account is attached.
- 20 GB disposable OS disk; separate 100 GB `pd-ssd` data disk, not auto-deleted.
- VM deletion protection and Terraform `prevent_destroy` on the data disk.
- Daily data-disk snapshots at 18:00 UTC, retained 14 days and preserved if the
  source disk is deleted. These are crash-consistent, NOT continuous PITR or HA.

## Bootstrap and access

The image digest matches the audited AWS source: PostgreSQL 16.14 and pgvector
0.8.2. The initial empty `overlay` database also enables pg_trgm, pgcrypto,
uuid-ossp, and pg_stat_statements. Data checksums are enabled.
The explicit PostgreSQL config also preserves AWS's English full-text-search
default, `en_US.utf8` locale settings, `Etc/UTC` timezone, and `ISO, MDY` dates.
See [the source audit](DATABASE-SOURCE-AUDIT.md) for compatibility checks and
intentional differences; matching the image alone is not sufficient.

All durable files live on `/srv/overlay-db`: `data/`, `secrets/`, `tls/`,
`config/`, and `compose.yml`. Bootstrap only formats the explicitly named
blank data disk; it refuses unknown filesystems, partitioned disks, missing
credentials on an existing cluster, or a non-16 PostgreSQL data directory.
Docker and the DB service require the data mount before starting.

    make ssh gcp-db
    sudo systemctl status overlay-db
    sudo docker exec -u postgres overlay-postgres psql -X -d overlay

Admin credentials are generated on the VM, never passed through Terraform.
Do not print the password or copy it into source control. Retrieve it only
through an authenticated, non-logged secret transfer for cutover.

Remote PostgreSQL connections require TLS and SCRAM authentication. Pin
`/srv/overlay-db/tls/server.crt` on each client and use `sslmode=verify-full`;
the certificate includes the private IP. It expires after one year: renew
and distribute its trust anchor before expiry. Do not disable verification.
Snapshots contain credentials/private data: treat restore access as privileged.

The production clients use the certificate's `overlay-db` DNS name, mapped to
`10.10.2.2` with Docker `extra_hosts` (also `--add-host` for one-off migration
jobs), and mount `/etc/overlay-db/server.crt` read-only. Their DSNs carry
`sslmode=verify-full&sslrootcert=/etc/overlay-db/server.crt`. Using the raw IP
exposes a node-postgres TLS hostname-handling issue in the deployed client;
do not work around it by disabling certificate verification.

## Initial provisioning

    terraform -chdir=gcp validate
    bash -n gcp/scripts/database-init.sh.tpl
    node --test gcp/scripts/database.test.mjs
    terraform -chdir=gcp plan -out=database-create.tfplan
    node gcp/scripts/verify-database-plan.mjs gcp/database-create.tfplan
    terraform -chdir=gcp apply database-create.tfplan

The initial guard permits exactly eight creates, no changes or deletions.
Do not use it for subsequent updates: review those separately. Terraform
completion alone does not prove bootstrap success; check the service,
container health, extensions, private TLS connectivity, and reboot persistence.

## Historical migration gates (not performed by Terraform)

The source was the AWS `overlay` database (~1.3 GiB / 35 tables at inspection).
The same AWS host also had `app`, `temporal`, and `temporal_visibility`; these
were not copied, stopped, or deleted during the migration itself. Their later
retirement and snapshot retention are documented separately above. Supabase
authentication/billing and R2 blobs remain where they are. These gates record
the original migration procedure; do not try to reconnect to the retired IP.

1. Capture a consistent `pg_dump` using the pinned PostgreSQL 16 image;
   encrypt transfers and store the archive with restrictive permissions.
2. Restore to a separately named rehearsal database. Validate extensions,
   indexes, constraints, sequence values, and complete table counts against
   the dump's snapshot (not against a changing live database).
3. Test app/agent queries and TLS from the actual app container network.
   Re-measure reused and fresh connections. Investigate connection pooling
   independently: moving the database does not fix synchronous/unpooled calls.
4. Arrange a bounded write pause. Drain all app, agent, background, CLI, and
   deployment writers; fence the old Overlay database against new writes.
5. Capture/restore the final consistent dump, validate again, install the
   certificate trust and new credentials, and switch both `DATABASE_URL`
   and `APP_DATABASE_URL` together. Update legacy DB_* settings consistently.
6. Verify notes, threads, checkpoints, vector search, and writes; take a
   snapshot and test restoration before considering the migration complete.
7. Keep the AWS copy fenced and retained. Rollback before new-target writes
   is straightforward; after new writes, reconcile/transfer those writes first.
   Never simply point clients back to a stale AWS copy.

Production cutover must not be inferred from successful VM provisioning.

References: [PostgreSQL pg_dump](https://www.postgresql.org/docs/16/app-pgdump.html),
[GCP disk snapshots](https://docs.cloud.google.com/compute/docs/disks/scheduled-snapshots).
