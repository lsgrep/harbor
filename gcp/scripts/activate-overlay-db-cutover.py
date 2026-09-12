#!/usr/bin/env python3
"""Install already-staged DB config while the app is stopped. No image changes.

Only run after the final GCP restore is verified and promoted to `overlay`.
Starts the agent; the operator verifies it before starting the web service.
"""
import json
import os
from pathlib import Path
import shutil
import subprocess

assert os.geteuid() == 0
os.umask(0o077)
root = Path('/var/backups/overlay-gcp-20260912-app')
app = Path('/home/ubuntu/overlay-web')
images = json.loads((root / 'images.before.json').read_text())
for name, image in images.items():
    state = json.loads(subprocess.check_output(['docker','inspect',name]))[0]
    assert state['State']['Status'] == 'exited', 'All application writers must be stopped'
    assert state['Image'] == image, 'Application image changed during migration'
for name in ('.env', 'docker-compose.yml'):
    assert (app / name).read_bytes() == (root / (name + '.before')).read_bytes(), 'Live config changed after staging'
    target = app / (name + '.gcp-cutover')
    shutil.copyfile(root / (name + '.after'), target)
    current = (app / name).stat()
    os.chown(target, current.st_uid, current.st_gid)
    target.chmod(0o600 if name == '.env' else current.st_mode & 0o777)
    target.replace(app / name)
subprocess.run(['docker','compose','config','--quiet'], cwd=app, check=True,
               stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
subprocess.run(['docker','compose','up','-d','--no-deps','--force-recreate','--pull','never','agent'],
               cwd=app, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
print(json.dumps({'production_config': 'GCP private verified TLS', 'agent': 'started',
                  'web': 'still stopped pending verification', 'old_config_backup': str(root)}))
