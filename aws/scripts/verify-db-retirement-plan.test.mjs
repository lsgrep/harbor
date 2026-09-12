import { test } from 'node:test';
import assert from 'node:assert/strict';
import { validateRetirementPlan } from './verify-db-retirement-plan.mjs';

function fixture() {
  return {
    variables: { region: { value: 'ap-northeast-1' } },
    resource_changes: [
      ['aws_lightsail_instance.this["db"]', {
        name: 'db',
        arn: 'arn:aws:lightsail:ap-northeast-1:247523262326:Instance/a76f8c72-f83e-4364-adf1-89f767cace65',
      }],
      ['aws_lightsail_instance_public_ports.this["db"]', { instance_name: 'db' }],
      ['aws_lightsail_static_ip.this["db"]', { name: 'yusup-lab-dev-db-ip', ip_address: '18.179.148.35' }],
      ['aws_lightsail_static_ip_attachment.this["db"]', {
        instance_name: 'db', static_ip_name: 'yusup-lab-dev-db-ip', ip_address: '18.179.148.35',
      }],
    ].map(([address, before]) => ({ address, change: { actions: ['delete'], before } })),
  };
}

test('accepts exactly the four audited DB deletions', () => {
  assert.equal(validateRetirementPlan(fixture()).length, 4);
});

for (const [name, mutate] of [
  ['wrong region', p => { p.variables.region.value = 'us-east-1'; }],
  ['wrong account or instance', p => { p.resource_changes[0].change.before.arn = 'another-instance'; }],
  ['wrong static IP', p => { p.resource_changes[2].change.before.ip_address = '52.68.240.214'; }],
  ['replacement', p => { p.resource_changes[0].change.actions = ['delete', 'create']; }],
  ['missing deletion', p => { p.resource_changes.pop(); }],
  ['unrelated change', p => { p.resource_changes.push({ address: 'other', change: { actions: ['update'] } }); }],
  ['errored plan', p => { p.errored = true; }],
]) {
  test(`rejects ${name}`, () => {
    const plan = fixture();
    mutate(plan);
    assert.throws(() => validateRetirementPlan(plan));
  });
}
