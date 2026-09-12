#!/usr/bin/env python3
"""Fence only the AWS Overlay database for final copy; keep Temporal untouched.

Run after draining/stopping the Overlay app and agent. Preserves the original
HBA in the same retained data volume. No data is deleted or database renamed.
"""
import json
import os
from pathlib import Path
import shutil
import subprocess

assert os.geteuid() == 0
os.umask(0o077)
root = Path('/var/lib/docker/volumes/stack_pgdata/_data')
assert (root / 'PG_VERSION').read_text().strip() == '16'
hba = root / 'pg_hba.conf'
backup = root / 'pg_hba.conf.before-gcp-20260912'
assert not backup.exists(), 'Existing fence must be reviewed, not overwritten'
shutil.copy2(hba, backup)
backup.chmod(0o600)
stat = hba.stat()
content = hba.read_text()
fence = ('# Overlay GCP cutover 2026-09-12: deny old remote writers; keep local backup access.\n'
         'host overlay all 0.0.0.0/0 reject\n'
         'host overlay all ::/0 reject\n')
replacement = root / 'pg_hba.conf.gcp-cutover'
replacement.write_text(fence + content)
os.chown(replacement, stat.st_uid, stat.st_gid)
replacement.chmod(stat.st_mode & 0o777)
replacement.replace(hba)
command = ['docker','exec','stack-postgresql-1','psql','-XAt','-U','postgres',
           '-v','ON_ERROR_STOP=1','-d','postgres','-c']
subprocess.run(command + ['ALTER DATABASE overlay SET default_transaction_read_only = on;'], check=True,
               stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
subprocess.run(command + ['SELECT pg_reload_conf();'], check=True,
               stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
subprocess.run(command + ["SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname='overlay';"],
               check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
errors = subprocess.check_output(command + ["SELECT count(*) FROM pg_hba_file_rules WHERE error IS NOT NULL;"], text=True).strip()
assert errors == '0'
print(json.dumps({'aws_overlay_remote_access': 'fenced', 'new_sessions_read_only': True,
                  'other_databases_untouched': True, 'hba_backup': str(backup)}))
