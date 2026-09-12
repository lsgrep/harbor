#!/bin/bash
# Idempotent bootstrap. Never store credentials in Terraform, metadata, or logs.
set -euo pipefail
umask 077
export DEBIAN_FRONTEND=noninteractive

disk=/dev/disk/by-id/google-overlay-db-data
db_root=/srv/overlay-db
db_ip='${db_ip}'
app_ip='${app_ip}'
postgres_image='${postgres_image}'

for attempt in $(seq 1 30); do
  [ -b "$disk" ] && break
  sleep 1
done
[ -b "$disk" ] || { echo "Expected dedicated database disk is missing"; exit 1; }
# Refuse to format a partitioned disk or any disk with an existing signature.
fs_type=$(blkid -p -s TYPE -o value "$disk" || true)
if [ -z "$fs_type" ]; then
  [ "$(lsblk -nr -o TYPE "$disk" | wc -l)" -eq 1 ] || exit 1
  [ -z "$(wipefs --noheadings --output TYPE "$disk")" ] || exit 1
  mkfs.ext4 -m 0 -L overlay-db-data "$disk"
elif [ "$fs_type" != ext4 ]; then
  echo "Refusing unexpected filesystem on database disk: $fs_type"
  exit 1
fi
disk_uuid=$(blkid -s UUID -o value "$disk")
mkdir -p "$db_root"
if mountpoint -q "$db_root"; then
  [ "$(findmnt -n -o UUID --target "$db_root")" = "$disk_uuid" ] || exit 1
else
  mount "$disk" "$db_root"
fi
if ! grep -q "UUID=$disk_uuid " /etc/fstab; then
  printf 'UUID=%s /srv/overlay-db ext4 defaults 0 2\n' "$disk_uuid" >> /etc/fstab
fi

# Docker must not restart a DB container on an unmounted/empty boot-disk path.
mkdir -p /etc/systemd/system/docker.service.d
cat > /etc/systemd/system/docker.service.d/database-mount.conf <<'UNIT'
[Unit]
RequiresMountsFor=/srv/overlay-db
UNIT

apt-get update
apt-get install -y docker.io docker-compose-v2 openssl rsync ca-certificates
systemctl daemon-reload
systemctl enable --now docker

install -d -m 0700 "$db_root/secrets" "$db_root/tls"
install -d -m 0755 "$db_root/config" "$db_root/init"
install -d -m 0700 -o 999 -g 999 "$db_root/data"
if [ -f "$db_root/data/PG_VERSION" ]; then
  [ "$(cat "$db_root/data/PG_VERSION")" = 16 ] || {
    echo "Existing data is not PostgreSQL 16; refusing to start"; exit 1;
  }
fi
if [ ! -s "$db_root/secrets/postgres-password" ]; then
  [ ! -f "$db_root/data/PG_VERSION" ] || {
    echo "Existing cluster has no credential file; refusing to reset it"; exit 1;
  }
  openssl rand -hex 32 > "$db_root/secrets/postgres-password"
fi
chown 999:999 "$db_root/secrets/postgres-password"
chmod 0600 "$db_root/secrets/postgres-password"

# Self-signed trust anchor: clients must pin server.crt with sslmode=verify-full.
# The private key and password survive VM replacement on the retained data disk.
if [ ! -s "$db_root/tls/server.crt" ] && [ ! -s "$db_root/tls/server.key" ]; then
  openssl req -x509 -newkey rsa:3072 -nodes -days 365 \
    -subj "/CN=overlay-db" \
    -addext "subjectAltName=DNS:overlay-db,IP:$db_ip" \
    -keyout "$db_root/tls/server.key" -out "$db_root/tls/server.crt"
fi
[ -s "$db_root/tls/server.key" ] && [ -s "$db_root/tls/server.crt" ]
openssl x509 -checkend 0 -noout -in "$db_root/tls/server.crt"
chown -R 999:999 "$db_root/tls"
chmod 0700 "$db_root/tls"
chmod 0600 "$db_root/tls/server.key"
chmod 0644 "$db_root/tls/server.crt"

cat > "$db_root/config/postgresql.conf" <<CONF
listen_addresses = '127.0.0.1,$db_ip'
port = 5432
hba_file = '/etc/postgresql/pg_hba.conf'
password_encryption = 'scram-sha-256'
# Preserve AWS query/text semantics: this file replaces initdb's generated config.
datestyle = 'iso, mdy'
timezone = 'Etc/UTC'
log_timezone = 'Etc/UTC'
lc_messages = 'en_US.utf8'
lc_monetary = 'en_US.utf8'
lc_numeric = 'en_US.utf8'
lc_time = 'en_US.utf8'
default_text_search_config = 'pg_catalog.english'
ssl = on
ssl_cert_file = '/etc/overlay-db-tls/server.crt'
ssl_key_file = '/etc/overlay-db-tls/server.key'
ssl_min_protocol_version = 'TLSv1.2'
shared_buffers = '2GB'
effective_cache_size = '6GB'
work_mem = '8MB'
maintenance_work_mem = '512MB'
max_connections = 100
max_parallel_workers_per_gather = 2
shared_preload_libraries = 'pg_stat_statements'
track_io_timing = on
wal_level = replica
max_wal_size = '2GB'
min_wal_size = '256MB'
checkpoint_completion_target = 0.9
random_page_cost = 1.1
effective_io_concurrency = 200
log_statement = 'none'
# Avoid recording bound parameters / private note contents in error logs.
log_parameter_max_length = 0
log_parameter_max_length_on_error = 0
log_min_error_statement = panic
CONF
cat > "$db_root/config/pg_hba.conf" <<CONF
local all postgres peer
local all all reject
host all all 127.0.0.1/32 scram-sha-256
hostssl all all $app_ip/32 scram-sha-256
host all all 0.0.0.0/0 reject
host all all ::/0 reject
CONF
cat > "$db_root/init/01-extensions.sql" <<'SQL'
CREATE EXTENSION IF NOT EXISTS vector;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
SQL
chmod 0644 "$db_root/config/"* "$db_root/init/"*

cat > "$db_root/compose.yml" <<COMPOSE
services:
  postgres:
    container_name: overlay-postgres
    image: $postgres_image
    restart: unless-stopped
    network_mode: host
    shm_size: 2gb
    stop_grace_period: 120s
    environment:
      POSTGRES_USER: postgres
      POSTGRES_DB: overlay
      POSTGRES_PASSWORD_FILE: /run/secrets/postgres-password
      POSTGRES_INITDB_ARGS: "--data-checksums --auth-host=scram-sha-256"
    volumes:
      - $db_root/data:/var/lib/postgresql/data
      - $db_root/secrets/postgres-password:/run/secrets/postgres-password:ro
      - $db_root/config:/etc/postgresql:ro
      - $db_root/tls:/etc/overlay-db-tls:ro
      - $db_root/init:/docker-entrypoint-initdb.d:ro
    command: ["postgres", "-c", "config_file=/etc/postgresql/postgresql.conf"]
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U postgres -d overlay"]
      interval: 10s
      timeout: 5s
      retries: 6
      start_period: 30s
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
COMPOSE
cat > /etc/systemd/system/overlay-db.service <<'UNIT'
[Unit]
Description=Overlay PostgreSQL
Requires=docker.service
After=docker.service network-online.target
RequiresMountsFor=/srv/overlay-db

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=/srv/overlay-db
ExecStart=/usr/bin/docker compose -f compose.yml up -d
ExecStop=/usr/bin/docker compose -f compose.yml stop
TimeoutStartSec=600
TimeoutStopSec=150

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
docker compose -f "$db_root/compose.yml" pull
systemctl enable --now overlay-db
docker compose -f "$db_root/compose.yml" up -d
for attempt in $(seq 1 30); do
  if [ "$(docker inspect --format '{{.State.Health.Status}}' overlay-postgres)" = healthy ]; then
    echo "Overlay PostgreSQL ready on private address $db_ip; production has not been switched."
    exit 0
  fi
  sleep 2
done
echo "PostgreSQL did not become healthy; inspect overlay-db.service and container logs."
exit 1
