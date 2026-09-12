# AWS source audit for the GCP database migration

Inspected 2026-09-12 UTC with read-only AWS APIs, host inspection, and PostgreSQL
catalog queries. No source configuration or production DSNs were changed.
This is a point-in-time inventory, not a restored-data validation report.

## Source deployment

- AWS Lightsail `db`, `ap-northeast-1a`, bundle `large_3_0`, 8 GiB RAM.
- Compose stack: `/opt/stack/docker-compose.yml`; enabled `stack.service`.
- PostgreSQL container: `stack-postgresql-1`, restart `unless-stopped`.
- Data: Docker volume `stack_pgdata`, at
  `/var/lib/docker/volumes/stack_pgdata/_data` on the 160 GB OS disk.
- Bootstrap directory: `/opt/stack/init`; its only file initializes the Temporal
  role/databases. Copying this directory would NOT recreate Overlay's schema.
- Temporal and Temporal UI share the host. Its PostgreSQL cluster also contains
  `app`, `postgres`, `temporal`, and `temporal_visibility`.
- Web and agent currently connect to `overlay` through WireGuard at `10.88.0.1`,
  from the GCP app peer `10.88.0.2`; they use the `postgres` role.

## Compatibility inventory

| Item | AWS source | GCP target |
| --- | --- | --- |
| PostgreSQL | 16.14, Debian package `16.14-1.pgdg12+1` | Same immutable image |
| pgvector | 0.8.2 | 0.8.2 |
| Other extensions | pg_trgm 1.6, pgcrypto 1.3, uuid-ossp 1.1, plpgsql 1.0 | Same versions; adds pg_stat_statements 1.10 |
| Encoding/collation | UTF8; libc `en_US.utf8`, version 2.36 | Matches |
| Text-search default | `pg_catalog.english` | Explicitly retained in bootstrap config |
| Locale/time | `en_US.utf8`; `Etc/UTC`; `ISO, MDY` | Explicitly retained in bootstrap config |
| Shared buffers / work memory | 128 MiB / 4 MiB | 2 GiB / 8 MiB |
| Docker shared memory | 64 MiB | 2 GiB |
| Client limit | 100 | 100 |
| Transport | PostgreSQL TLS off; app uses WireGuard | TLS + SCRAM, only the app VM allowed |
| Integrity / monitoring | Checksums off; query statistics not preloaded | Checksums on; pg_stat_statements and I/O timing enabled |

Pinned source/target image:

    pgvector/pgvector@sha256:00ba258a66dac104fd5171074a0084462a64a1369d8513f3d0a634e2f24d15bc

The detailed comparison found that replacing initdb's generated PostgreSQL
config had initially changed the new target's search default to `simple` and
locale formatting to `C`. The bootstrap now carries the source settings
explicitly. Do not assume an identical container image guarantees identical
runtime configuration.

After applying the metadata-only update and reloading the new target, all 12
audited semantic settings matched AWS, the default English-stemming check
passed, and PostgreSQL reported no config errors or pending restarts. The
container was healthy and Terraform reported no drift. The target still had
zero public application tables: production data has not been restored.

### Overlay schema that must travel with the data

- Approximately 1.30 GiB, 35 ordinary tables, all owned by `postgres`.
- `brain_nodes.embedding` and `brain_chunks.embedding`: `vector(1536)`.
- Two valid IVFFlat indexes: `idx_brain_nodes_vector` and
  `idx_brain_chunks_vector`. Preserve their operator classes/definitions during
  restore; this migration is not an index-algorithm redesign.
  A temporary-data test on GCP passed `vector(1536)` IVFFlat cosine index creation,
  verified the query used the index, and returned the expected nearest neighbor.
  The test transaction was rolled back; this is compatibility testing, not a
  validation of restored production embeddings. HNSW and the other extensions
  were also functionally tested on the new target.
- 18 non-extension functions and 18 non-internal triggers, including cognition
  updates, authority/retirement guards, and updated-at maintenance.
- Four sequences. Every ordinary public table has a primary key; no invalid
  indexes found.
- RLS is enabled on five tables (`brain_authority_state`,
  `brain_cognition_sources`, `brain_pursuit_state`, `brain_retirement_policy`,
  `brain_source_scopes`), with no explicit policies at inspection. Preserve these
  flags, ownership, and security-definer function semantics. Changing runtime
  roles is separate work: the current app uses the superuser `postgres`.
- No foreign servers, logical publications/subscriptions, large objects, or
  non-postgres public-table grants found. The only other non-built-in role is
  `temporal`; it is not needed to restore the Overlay-owned objects above.

## What to carry over

Use a consistent, full `overlay` database dump/restore, including schema, data,
indexes, constraints, functions, triggers, sequences, extension declarations,
ownership and access settings. Verify the restored catalog and snapshot-matched
table counts before cutover. Keep the exact pgvector image and source query
semantics, but use the new VM's private TLS endpoint and new credentials.

Do not copy a live `PGDATA` directory, the whole shared Docker volume, the
Temporal bootstrap SQL, or old public-ingress/trust settings. A whole-cluster
copy would also bring databases and services outside Overlay's migration scope.
No production data has been copied by this infrastructure setup/audit.

## Backup and security findings

- Lightsail allows TCP 5432 from `0.0.0.0/0`; Docker publishes it on all host
  addresses. UFW is inactive and DOCKER-USER has no filtering rules. Remote
  PostgreSQL authentication uses SCRAM; local/loopback rules use `trust`.
  GCP intentionally does not reproduce this exposure. AWS was not modified.
- No automatic or manual Lightsail instance snapshots were returned for `db`.
  No PostgreSQL backup jobs were found in systemd timers/services or system/user
  cron inventories. `archive_mode` is off and there are no replication slots.
  Backups initiated elsewhere were not ruled out.
- GCP has a separate retained SSD and daily crash-consistent snapshots with
  14-day retention. This is not PITR, HA, or evidence of a successful restore;
  a restore test remains a migration gate.

## Performance observations

The AWS host was not CPU- or memory-saturated during inspection: load was near
zero and approximately 6.6 GiB RAM was available. This does not rule out spikes,
slow queries, or I/O issues at other times.

Small probes from the actual GCP agent container measured median reused
`SELECT 1` latency of about 3.27 ms to AWS versus 0.64 ms to GCP. Fresh connection
plus query was about 35.03 ms versus 25.15 ms (GCP with verified TLS). These are
connectivity probes, not an end-to-end product benchmark. Ordinary agent DB
helpers currently open fresh connections; pooling is a separate follow-up.

Follow the write-pause, rehearsal, validation, and rollback gates in
[DATABASE.md](DATABASE.md#migration-gates-not-performed-by-terraform).
