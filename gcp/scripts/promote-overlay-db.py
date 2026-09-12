#!/usr/bin/env python3
"""Promote the verified final copy without deleting the empty bootstrap DB."""
import json
import os
from pathlib import Path
import subprocess

assert os.geteuid() == 0
root = Path('/srv/overlay-db/backups/overlay-gcp-20260912-final')
proof = json.loads((root / 'overlay_migrate_20260912_final.verification.json').read_text())
expected = json.loads((root / 'manifest.json').read_text())
assert proof['ok'] and proof['actual']['sequences'] == expected['sequences']
assert proof['actual']['tables'] == expected['tables'] and len(expected['tables']) == 35
command = ['docker','exec','-u','postgres','overlay-postgres','psql','-XAt',
           '-v','ON_ERROR_STOP=1']
empty = subprocess.check_output(command + ['-d','overlay','-c',
    "SELECT count(*) FROM pg_tables WHERE schemaname='public';"], text=True).strip()
assert empty == '0', 'Existing target Overlay database is not empty; refusing to replace it'
for statement in (
    'ALTER DATABASE overlay RENAME TO overlay_empty_before_gcp_20260912;',
    'ALTER DATABASE overlay_migrate_20260912_final RENAME TO overlay;',
    'ALTER DATABASE overlay RESET default_transaction_read_only;',
):
    subprocess.run(command + ['-d','postgres','-c',statement], check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
subprocess.run(command + ['-d','overlay','-c','CREATE EXTENSION IF NOT EXISTS pg_stat_statements;'],
               check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
print(json.dumps({'promoted': 'overlay', 'tables': 35, 'old_empty_database_retained': True,
                  'observability_extension_enabled': True}))
