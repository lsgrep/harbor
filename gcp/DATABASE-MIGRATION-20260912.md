# Overlay database cutover — 2026-09-12

Production moved from the AWS Lightsail `db` host to the GCP `overlay-db` VM
at `10.10.2.2` in Tokyo. Both web and agent use `overlay-db` with verified TLS.
At cutover, the source `overlay` database was retained, fenced against remote
clients, and read-only by default. Other AWS databases and Temporal were not
changed during migration.

**Subsequent retirement (September 13, Singapore):** the user then authorized
retiring the old AWS DB / Temporal resources. The complete, cleanly stopped
source was snapshotted before deleting the VM and releasing its static IP.
See the [retirement and recovery record](../aws/DB-RETIREMENT-20260913.md).
AWS paths below are now historical paths inside that retained snapshot, not
an accessible host. Production remains on GCP.

## Integrity and cutover evidence

- Live rehearsal used an exported PostgreSQL snapshot, shared by `pg_dump` and
  the per-table verification queries. The site stayed online during rehearsal.
- Final capture followed app shutdown initiation and an AWS HBA write fence;
  an app-network probe confirmed old connections were rejected. Both services
  were fully stopped before installing the new config.
- Final restore: **35 tables, 438,990 rows**. Every table's exact row count and
  SHA-256 content digest matched. Schema definitions, extensions, index validity,
  and all four sequence states matched before promotion.
- One pg_dump/restore reparse difference distributed a constant `varchar[]` to
  `text[]` cast over the locale CHECK's literal elements. Only those two audited,
  equivalent expressions were normalized; regression tests reject changed
  locales/conditions. No schema rule was removed or relaxed.
- Final archive: 612,697,351 bytes, SHA-256
  `af281ae666f943b9e1717239c674a56adba0fb9936571c12254e7a3dfe99069b`.
- Write pause initiated at 15:48:04 UTC; public website health was confirmed
  at 15:54:15 UTC (about six minutes). Existing app image IDs were preserved for
  the manual cutover; no unrelated local code changes were deployed.
- Live web client: verified TLS, note insert/update inside a rolled-back
  transaction, and confirmation that the probe note did not persist.
- Live agent: verified TLS, working vector search, and HTTP 200 for the
  database-backed Brain health, note listing, and thread listing endpoints.
- Representative restored counts: 40,655 brain nodes, 2,467 chunks, 843 threads,
  7,595 messages, 13,179 checkpoints, and 15,060 checkpoint blobs.

## Recovery evidence

- GCP snapshot `overlay-db-postmigration-20260912` reached READY.
- Restored it to disposable disk `overlay-db-restore-check-20260912` and started
  the copied PostgreSQL cluster in a resource-limited, network-isolated container.
- Recovery completed; all 35 tables were present, pgvector was 0.8.2, and no
  invalid indexes were found.
- After cleanly stopping the copied cluster, offline `pg_checksums` scanned
  **2,396 files / 311,115 blocks with zero bad checksums**.
- The temporary container was removed and the clone unmounted, detached, and
  deleted. The original snapshot is retained, and Terraform reports no drift.
- A daily snapshot schedule with 14-day retention is also configured. This
  remains a single VM with crash-consistent backups, not HA or continuous PITR.

## Retained artifacts and operational notes

- AWS final archive/manifest: `/var/backups/overlay-gcp-20260912-final`.
- GCP final archive/manifest/verification:
  `/srv/overlay-db/backups/overlay-gcp-20260912-final`.
- App config backups: `/var/backups/overlay-gcp-20260912-app`.
- Original AWS authentication config:
  `/var/lib/docker/volumes/stack_pgdata/_data/pg_hba.conf.before-gcp-20260912`.
- The rehearsal DB and empty bootstrap DB are retained on GCP; neither is used
  by production. The archive/manifest directories are root-only and contain
  private data. Config backups contain secrets: never copy them into Git.
- The temporary SSH authentication agent used for direct server-to-server
  transfer was terminated. No SSH private key was copied to either server.
- Deployment changes are in Overlay commits `5514db1e` and `27a73f47`: certificate
  mounts, private hostname mappings, legacy DB settings, migration-job TLS,
  config examples, and regression checks. User's unrelated work was preserved.
- The final automated [web deployment](https://github.com/lsgrep/overlay.one/actions/runs/34703833933)
  and [agent deployment](https://github.com/lsgrep/overlay.one/actions/runs/34704009463)
  both passed. The agent's one-off migration runner successfully used the new
  TLS mount/hostname configuration, and its live database-backed HTTP checks
  passed again after restart.
- AWS is stale after new GCP writes. Roll back only after draining GCP writers
  and reconciling/copying those writes; never simply switch old DSNs back.
- Old local AWS DSNs are fenced too. Development requires explicit private
  connectivity/tunneling and trusted TLS configuration; public DB ingress is
  intentionally unavailable.
