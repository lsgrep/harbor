#!/usr/bin/env node
// One-off scope guard for the explicitly authorized September 2026 retirement.
// terraform show can contain credentials: never log its complete output.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const expected = new Map([
  ['aws_lightsail_instance.this["db"]', {
    name: 'db',
    arn: 'arn:aws:lightsail:ap-northeast-1:247523262326:Instance/a76f8c72-f83e-4364-adf1-89f767cace65',
  }],
  ['aws_lightsail_instance_public_ports.this["db"]', { instance_name: 'db' }],
  ['aws_lightsail_static_ip.this["db"]', {
    name: 'yusup-lab-dev-db-ip', ip_address: '18.179.148.35',
  }],
  ['aws_lightsail_static_ip_attachment.this["db"]', {
    instance_name: 'db', static_ip_name: 'yusup-lab-dev-db-ip', ip_address: '18.179.148.35',
  }],
]);

export function validateRetirementPlan(plan) {
  assert.equal(plan.errored ?? false, false, 'Plan must not contain errors');
  assert.equal(plan.variables?.region?.value, 'ap-northeast-1', 'Unexpected region');
  const changes = (plan.resource_changes ?? []).filter(
    resource => JSON.stringify(resource.change.actions) !== '["no-op"]',
  );
  assert.deepEqual(changes.map(change => change.address).sort(), [...expected.keys()].sort(),
    'Plan must change exactly the four retired DB resources');
  for (const resource of changes) {
    assert.deepEqual(resource.change.actions, ['delete'], 'Only deletion is allowed');
    for (const [key, value] of Object.entries(expected.get(resource.address))) {
      assert.equal(resource.change.before?.[key], value, `Unexpected target ${resource.address}.${key}`);
    }
  }
  return changes.map(resource => ({ address: resource.address, actions: resource.change.actions }));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  assert.equal(process.argv.length, 3, 'Usage: node aws/scripts/verify-db-retirement-plan.mjs <saved.tfplan>');
  const moduleDir = fileURLToPath(new URL('../', import.meta.url));
  const plan = JSON.parse(execFileSync('terraform', [`-chdir=${moduleDir}`, 'show', '-json', resolve(process.argv[2])], {
    encoding: 'utf8', maxBuffer: 16 * 1024 * 1024,
  }));
  console.log(JSON.stringify(validateRetirementPlan(plan), null, 2));
}
