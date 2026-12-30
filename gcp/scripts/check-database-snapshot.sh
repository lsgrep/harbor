#!/bin/bash
# Restore rehearsal for the explicitly named post-migration snapshot disk only.
set -euo pipefail
device=/dev/disk/by-id/google-overlay-db-restore-check-20260912
mount_dir=/mnt/overlay-db-restore-check-20260912
container=overlay-db-snapshot-check
image=pgvector/pgvector@sha256:00ba258a66dac104fd5171074a0084462a64a1369d8513f3d0a634e2f24d15bc

test "$(id -u)" = 0
test -b "$device"
test "$(readlink -f "$device")" != "$(readlink -f /dev/disk/by-id/google-overlay-db-data)"
test "$(blkid -s TYPE -o value "$device")" = ext4
if mountpoint -q "$mount_dir"; then exit 1; fi
if docker container inspect "$container" >/dev/null 2>&1; then exit 1; fi
install -d -m 0700 "$mount_dir"
mount -o nodev,nosuid "$device" "$mount_dir"
test "$(cat "$mount_dir/data/PG_VERSION")" = 16

# Never publish a port or share production networking. Recovery writes only to
# this disposable snapshot clone; production's original disk is not mounted.
docker run -d --name "$container" --network none --user 999:999 \
  --memory 1g --cpus 0.5 --shm-size 256m \
  --mount "type=bind,src=$mount_dir/data,dst=/var/lib/postgresql/data" \
  "$image" postgres -c listen_addresses='' -c ssl=off \
  -c shared_buffers=128MB -c max_connections=10 -c autovacuum=off \
  -c shared_preload_libraries=pg_stat_statements >/dev/null
for attempt in $(seq 1 60); do
  if docker exec -u postgres "$container" pg_isready -U postgres -d overlay >/dev/null; then
    docker exec -u postgres "$container" psql -XAt -v ON_ERROR_STOP=1 -d overlay -c "
      SELECT json_build_object(
        'database', current_database(),
        'recovery_complete', NOT pg_is_in_recovery(),
        'checksums', current_setting('data_checksums'),
        'tables', (SELECT count(*) FROM pg_tables WHERE schemaname='public'),
        'brain_nodes', (SELECT count(*) FROM brain_nodes),
        'messages', (SELECT count(*) FROM messages),
        'checkpoints', (SELECT count(*) FROM checkpoints),
        'invalid_indexes', (SELECT count(*) FROM pg_index WHERE NOT indisvalid OR NOT indisready),
        'vector_version', (SELECT extversion FROM pg_extension WHERE extname='vector')
      );"
    docker stop --timeout 60 "$container" >/dev/null
    # Offline full page-checksum verification, still using only the clone.
    docker run --rm --network none --user 999:999 --memory 256m --cpus 0.5 \
      --mount "type=bind,src=$mount_dir/data,dst=/var/lib/postgresql/data,readonly" \
      --entrypoint pg_checksums "$image" --check -D /var/lib/postgresql/data
    docker rm "$container" >/dev/null
    umount "$mount_dir"
    echo 'Snapshot restoration and offline data-page checksums passed; clone unmounted.'
    exit 0
  fi
  sleep 1
done
echo 'Snapshot check failed; preserve the clone and inspect its isolated container.' >&2
exit 1
