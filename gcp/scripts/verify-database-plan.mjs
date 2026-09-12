import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { resolve } from 'node:path';

const additions = new Set([
  'google_compute_subnetwork.database_tokyo',
  'google_compute_address.database_private',
  'google_compute_firewall.database_postgres',
  'google_compute_firewall.database_ssh',
  'google_compute_disk.database_data',
  'google_compute_resource_policy.database_snapshots',
  'google_compute_disk_resource_policy_attachment.database_snapshots',
  'google_compute_instance.database',
]);

export function verifyDatabasePlan(plan) {
  const changes = plan.resource_changes.filter(r => r.change.actions.join(',') !== 'no-op');
  assert.deepEqual(new Set(changes.map(r => r.address)), additions,
    'Initial database plan must contain only the eight new database resources');
  for (const resource of changes) {
    assert.deepEqual(resource.change.actions, ['create'], `Refusing mutation: ${resource.address}`);
    assert.equal(resource.change.after.project, 'nodal-formula-457017-p9');
  }
  const after = address => changes.find(r => r.address === address).change.after;
  const vm = after('google_compute_instance.database');
  assert.equal(vm.deletion_protection, true);
  assert.equal(vm.zone, 'asia-northeast1-a');
  assert.equal(vm.machine_type, 'e2-standard-2');
  assert.deepEqual(vm.tags, ['overlay-db']);
  assert.equal(vm.network_interface[0].network_ip, '10.10.2.2');
  assert.equal(vm.service_account?.length ?? 0, 0);
  for (const [name, port] of [['database_postgres', '5432'], ['database_ssh', '22']]) {
    const firewall = after(`google_compute_firewall.${name}`);
    assert.deepEqual(firewall.source_ranges, ['10.10.0.2/32']);
    assert.deepEqual(firewall.target_tags, ['overlay-db']);
    assert.deepEqual(firewall.allow, [{ protocol: 'tcp', ports: [port] }]);
  }
  const disk = after('google_compute_disk.database_data');
  assert.equal(disk.type, 'pd-ssd');
  assert.equal(disk.size, 100);
  assert.equal(vm.attached_disk[0].device_name, 'overlay-db-data');
  const snapshot = after('google_compute_resource_policy.database_snapshots').snapshot_schedule_policy[0];
  assert.equal(snapshot.retention_policy[0].max_retention_days, 14);
  assert.equal(snapshot.retention_policy[0].on_source_disk_delete, 'KEEP_AUTO_SNAPSHOTS');
  return { ok: true, create: changes.length, update: 0, destroy: 0 };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    assert.equal(process.argv.length, 3, 'Pass the saved initial Terraform plan path');
    const plan = JSON.parse(execFileSync('terraform', ['show', '-json', resolve(process.argv[2])], {
      cwd: fileURLToPath(new URL('..', import.meta.url)),
      encoding: 'utf8', maxBuffer: 10 * 1024 * 1024,
    }));
    console.log(JSON.stringify(verifyDatabasePlan(plan)));
  } catch (error) {
    console.error(error instanceof Error ? error.message : 'Database plan validation failed');
    process.exitCode = 1;
  }
}
