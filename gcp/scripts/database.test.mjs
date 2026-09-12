import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { verifyDatabasePlan } from './verify-database-plan.mjs';

const bootstrap = readFileSync(new URL('./database-init.sh.tpl', import.meta.url), 'utf8');
const terraform = readFileSync(new URL('../database.tf', import.meta.url), 'utf8');
const fixture = () => ({ resource_changes: [
  ['google_compute_subnetwork.database_tokyo', {}],
  ['google_compute_address.database_private', {}],
  ['google_compute_firewall.database_postgres', {
    source_ranges: ['10.10.0.2/32'], target_tags: ['overlay-db'],
    allow: [{ protocol: 'tcp', ports: ['5432'] }],
  }],
  ['google_compute_firewall.database_ssh', {
    source_ranges: ['10.10.0.2/32'], target_tags: ['overlay-db'],
    allow: [{ protocol: 'tcp', ports: ['22'] }],
  }],
  ['google_compute_disk.database_data', { type: 'pd-ssd', size: 100 }],
  ['google_compute_resource_policy.database_snapshots', {
    snapshot_schedule_policy: [{ retention_policy: [{
      max_retention_days: 14, on_source_disk_delete: 'KEEP_AUTO_SNAPSHOTS',
    }] }],
  }],
  ['google_compute_disk_resource_policy_attachment.database_snapshots', {}],
  ['google_compute_instance.database', {
    deletion_protection: true, zone: 'asia-northeast1-a', machine_type: 'e2-standard-2',
    tags: ['overlay-db'], network_interface: [{ network_ip: '10.10.2.2' }],
    attached_disk: [{ device_name: 'overlay-db-data' }],
  }],
].map(([address, after]) => ({ address, change: {
  actions: ['create'], after: { project: 'nodal-formula-457017-p9', ...after },
} })) });

test('initial plan is additive and fails closed on existing-resource changes', () => {
  assert.deepEqual(verifyDatabasePlan(fixture()), { ok: true, create: 8, update: 0, destroy: 0 });
  for (const actions of [['update'], ['delete'], ['delete', 'create']]) {
    const plan = fixture();
    plan.resource_changes[0].change.actions = actions;
    assert.throws(() => verifyDatabasePlan(plan));
  }
  const plan = fixture();
  plan.resource_changes.push({ address: 'google_compute_instance.overlay', change: { actions: ['update'] } });
  assert.throws(() => verifyDatabasePlan(plan));
});

test('guard refuses public database ingress and cloud credentials on the VM', () => {
  const plan = fixture();
  plan.resource_changes[2].change.after.source_ranges = ['0.0.0.0/0'];
  assert.throws(() => verifyDatabasePlan(plan));
  const withCredentials = fixture();
  withCredentials.resource_changes[7].change.after.service_account = [{ email: 'unexpected' }];
  assert.throws(() => verifyDatabasePlan(withCredentials));
});

test('TLS mount does not nest under the read-only config mount', () => {
  assert.match(bootstrap, /config:\/etc\/postgresql:ro/);
  assert.match(bootstrap, /tls:\/etc\/overlay-db-tls:ro/);
  assert.doesNotMatch(bootstrap, /\/etc\/postgresql\/tls/);
  assert.match(bootstrap, /ssl_cert_file = '\/etc\/overlay-db-tls\/server.crt'/);
  assert.match(bootstrap, /hostssl all all \$app_ip\/32 scram-sha-256/);
});

test('custom config retains the audited AWS text-search and locale semantics', () => {
  assert.match(bootstrap, /default_text_search_config = 'pg_catalog\.english'/);
  assert.match(bootstrap, /datestyle = 'iso, mdy'/);
  assert.match(bootstrap, /\ntimezone = 'Etc\/UTC'/);
  assert.match(bootstrap, /\nlog_timezone = 'Etc\/UTC'/);
  for (const setting of ['lc_messages', 'lc_monetary', 'lc_numeric', 'lc_time']) {
    assert.ok(bootstrap.includes(`${setting} = 'en_US.utf8'`));
  }
});

test('disk is retained, mount-gated, and only an empty named disk is formatted', () => {
  assert.match(terraform, /prevent_destroy = true/);
  assert.match(terraform, /deletion_protection = true/);
  assert.match(bootstrap, /disk=\/dev\/disk\/by-id\/google-overlay-db-data/);
  assert.ok(bootstrap.indexOf('wipefs --noheadings') < bootstrap.indexOf('mkfs.ext4'));
  assert.match(bootstrap, /RequiresMountsFor=\/srv\/overlay-db/);
  assert.match(bootstrap, /Existing cluster has no credential file; refusing to reset it/);
  assert.doesNotMatch(bootstrap, /mkfs\.ext4[^\n]* -F/);
});

test('password is generated on the host and provided through a restricted file', () => {
  assert.match(bootstrap, /openssl rand -hex 32/);
  assert.match(bootstrap, /POSTGRES_PASSWORD_FILE: \/run\/secrets\/postgres-password/);
  assert.match(bootstrap, /chmod 0600 "\$db_root\/secrets\/postgres-password"/);
  assert.doesNotMatch(terraform, /random_password|database_password/);
  assert.doesNotMatch(bootstrap, /POSTGRES_PASSWORD:/);
});
