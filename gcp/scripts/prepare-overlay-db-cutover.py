#!/usr/bin/env python3
"""Stage protected app config and TLS trust; never start/stop production.

Run as root on the app host. Credentials arrive via stdin over SSH and are
never printed or embedded in the script. Activation is an explicit later step.
"""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from urllib.parse import urlencode

assert os.geteuid() == 0
os.umask(0o077)
root = Path('/var/backups/overlay-gcp-20260912-app')
root.mkdir(mode=0o700)  # Refuse to overwrite a previous staged migration.
app = Path('/home/ubuntu/overlay-web')
payload = json.load(sys.stdin)
assert re.fullmatch('[0-9a-f]{64}', payload['password'])
assert payload['ca'].startswith('-----BEGIN CERTIFICATE-----')
cert_dir = Path('/etc/overlay-db')
cert_dir.mkdir(mode=0o755, exist_ok=True)
cert_dir.chmod(0o755)  # Public CA only; non-root app containers must traverse it.
cert = cert_dir / 'server.crt'
assert not cert.exists(), 'Existing database trust must be reviewed first'
cert.write_text(payload['ca'])
cert.chmod(0o444)
subprocess.run(['openssl', 'x509', '-in', str(cert), '-checkend', '86400', '-noout'],
               check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
for name in ('.env', 'docker-compose.yml'):
    shutil.copy2(app / name, root / (name + '.before'))
    (root / (name + '.before')).chmod(0o600)
dsn = 'postgresql://postgres:' + payload['password'] + '@overlay-db:5432/overlay?' + urlencode({
    'sslmode': 'verify-full', 'sslrootcert': '/etc/overlay-db/server.crt'})
updates = {'DATABASE_URL': dsn, 'APP_DATABASE_URL': dsn,
    'APP_DATABASE_SSL': 'true', 'DB_HOST': 'overlay-db', 'DB_PORT': '5432',
    'DB_NAME': 'overlay', 'DB_USER': 'postgres', 'DB_PASSWORD': payload['password'],
    'PGSSLMODE': 'verify-full', 'PGSSLROOTCERT': '/etc/overlay-db/server.crt'}
seen = set()
lines = []
for line in (app / '.env').read_text().splitlines():
    match = re.match(r'^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=', line)
    key = match.group(1) if match else None
    if key in updates:
        if key not in seen:
            lines.append(key + '=' + updates[key])
        seen.add(key)
    else:
        lines.append(line)
lines.extend(k + '=' + v for k,v in updates.items() if k not in seen)
(root / '.env.after').write_text('\n'.join(lines) + '\n')

compose = (app / 'docker-compose.yml').read_text()
start = compose.index('\n  agent:\n')
end = compose.index('\n  overlay-web:\n', start)
agent = compose[start:end]
assert '\n    volumes:' not in agent
agent = agent.replace('\n    networks:', '\n    volumes:\n      - /etc/overlay-db:/etc/overlay-db:ro\n    networks:', 1)
anchor = '      - DB_PASSWORD=${DB_PASSWORD:?DB_PASSWORD must be set in .env}\n'
assert agent.count(anchor) == 1
agent = agent.replace(anchor, anchor + '      - PGSSLMODE=${PGSSLMODE:-verify-full}\n'
    '      - PGSSLROOTCERT=${PGSSLROOTCERT:-/etc/overlay-db/server.crt}\n')
agent = agent.replace('DB_HOST=${DB_HOST:-18.179.148.35}', 'DB_HOST=${DB_HOST:-overlay-db}')
compose = compose[:start] + agent + compose[end:]
start = compose.index('\n  overlay-web:\n')
end = compose.index('\n  traefik:\n', start)
web = compose[start:end]
assert '\n    volumes:' not in web
web = web.replace('\n    restart:', '\n    volumes:\n      - /etc/overlay-db:/etc/overlay-db:ro\n    restart:', 1)
web = web.replace('APP_DATABASE_SSL=${APP_DATABASE_SSL:-false}', 'APP_DATABASE_SSL=${APP_DATABASE_SSL:-true}')
compose = compose[:start] + web + compose[end:]
compose = compose.replace('    volumes:\n      - /etc/overlay-db:/etc/overlay-db:ro\n',
    '    extra_hosts:\n      - "overlay-db:10.10.2.2"\n'
    '    volumes:\n      - /etc/overlay-db:/etc/overlay-db:ro\n')
(root / 'docker-compose.yml.after').write_text(compose)
config = subprocess.run(['docker','compose','--project-directory',str(app),
    '--env-file',str(root / '.env.after'),'-f',str(root / 'docker-compose.yml.after'),
    'config','--format','json'], stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
resolved = json.loads(config.stdout)
images = {}
for name in ('overlay-web','agent'):
    service = resolved['services'][name]
    assert service['environment']['DATABASE_URL'] == dsn
    assert any(v.get('target') == '/etc/overlay-db' and v.get('read_only') for v in service['volumes'])
    images[name] = json.loads(subprocess.check_output(['docker','inspect',name]))[0]['Image']
    planned_image = json.loads(subprocess.check_output(['docker','image','inspect',service['image']]))[0]['Id']
    assert planned_image == images[name], 'Refusing to change application image during database migration'
(root / 'images.before.json').write_text(json.dumps(images))
print(json.dumps({'staged': True, 'production_env_unchanged': True,
    'images_unchanged': True, 'database': '10.10.2.2/overlay', 'tls': 'verify-full'}))
