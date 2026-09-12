#!/usr/bin/env python3
"""One-database snapshot copy/verification. Run on the audited AWS/GCP hosts.

Archives and manifests stay in root-only directories. This tool does not fence
writers, change application credentials, or cut over traffic. Those are separate
operator gates. It never prints data, passwords, SQL error details, or DSNs.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import time


def run(args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def docker(container, *args, interactive=False):
    return ["docker", "exec", *( ["-i"] if interactive else []), "-u", "postgres", container, *args]


def literal(value):
    return "'" + value.replace("'", "''") + "'"


def schema_digest(schema):
    # PG16 reparses this audited constant-array CHECK on restore, distributing
    # varchar[] -> text[] coercion over its elements. Normalize only these two
    # exact equivalent forms; any changed locale, condition, or other SQL fails.
    locales = ('en', 'zh-CN', 'es', 'ja', 'de', 'ru', 'ko', 'fr')
    original = '((ARRAY[' + ', '.join(literal(v) + '::character varying' for v in locales) + '])::text[])'
    restored = '(ARRAY[' + ', '.join('(' + literal(v) + '::character varying)::text' for v in locales) + '])'
    lines = []
    for line in schema.splitlines():
        if not line.strip() or line.startswith(('--', '\\restrict', '\\unrestrict')):
            continue
        if line.startswith('    CONSTRAINT user_preferences_preferred_locale_check CHECK '):
            line = line.replace(original, restored)
        lines.append(line)
    return hashlib.sha256('\n'.join(lines).encode()).hexdigest()


def sql(container, database, query, snapshot=None):
    prefix = "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;\n"
    if snapshot:
        prefix += "SET TRANSACTION SNAPSHOT " + literal(snapshot) + ";\n"
    result = run(docker(container, "psql", "-XqAt", "-v", "ON_ERROR_STOP=1", "-d", database, interactive=True),
                 input=prefix + query + "\nROLLBACK;\n", text=True,
                 stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return result.stdout.strip()


def manifest(container, database, snapshot=None):
    tables = json.loads(sql(container, database, """
        SELECT json_agg(format('%I.%I', n.nspname,c.relname) ORDER BY n.nspname,c.relname)
        FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
        WHERE n.nspname='public' AND c.relkind='r';""", snapshot) or "[]") or []
    result = {"tables": {}}
    for table in tables:
        query = f"""SELECT json_build_object('rows',count(*),'sha256',
            encode(digest(COALESCE(string_agg(row_hash,'' ORDER BY row_hash),''),'sha256'),'hex'))
            FROM (SELECT encode(digest(row_to_json(t)::text,'sha256'),'hex') AS row_hash
            FROM {table} t) hashes;"""
        result["tables"][table] = json.loads(sql(container, database, query, snapshot))
    sequence_names = json.loads(sql(container, database, """
        SELECT COALESCE(json_agg(format('%I.%I',n.nspname,c.relname) ORDER BY n.nspname,c.relname),'[]')
        FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
        WHERE n.nspname='public' AND c.relkind='S';""", snapshot))
    result["sequences"] = {name: json.loads(sql(container, database,
        f"SELECT json_build_object('last_value',last_value,'is_called',is_called) FROM {name};",
        snapshot)) for name in sequence_names}
    args = docker(container, "pg_dump", "-d", database, "--schema-only", "--lock-wait-timeout=10s")
    if snapshot:
        args += ["--snapshot=" + snapshot]
    schema = run(args, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout
    # pg_dump security nonces differ per invocation; comments include metadata.
    result["schema_sha256"] = schema_digest(schema)
    result["extensions"] = json.loads(sql(container, database,
        "SELECT json_object_agg(extname,extversion ORDER BY extname) FROM pg_extension;", snapshot))
    result["invalid_indexes"] = int(sql(container, database,
        "SELECT count(*) FROM pg_index WHERE NOT indisvalid OR NOT indisready;", snapshot))
    return result


def capture(directory):
    container, database = "stack-postgresql-1", "overlay"
    archive = directory / "overlay.dump"
    assert not archive.exists(), "Refusing to overwrite an archive"
    snapshot_connection = subprocess.Popen(docker(container, "psql", "-XqAt", "-v",
        "ON_ERROR_STOP=1", "-d", database, interactive=True), stdin=subprocess.PIPE,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        snapshot_connection.stdin.write("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY; SELECT pg_export_snapshot();\n")
        snapshot_connection.stdin.flush()
        snapshot = snapshot_connection.stdout.readline().strip()
        assert re.fullmatch(r"[0-9A-Fa-f-]+", snapshot), "Snapshot export failed"
        with archive.open("xb") as out, (directory / "capture.log").open("x") as log:
            run(docker(container, "pg_dump", "-d", database, "-Fc", "-Z1",
                "--lock-wait-timeout=10s", "--snapshot=" + snapshot), stdout=out, stderr=log)
        result = manifest(container, database, snapshot)
        result["archive_sha256"] = hashlib.file_digest(archive.open("rb"), "sha256").hexdigest()
        (directory / "manifest.json").write_text(json.dumps(result, indent=2) + "\n")
        print(json.dumps({"capture": "complete", "tables": len(result["tables"]),
            "rows": sum(t["rows"] for t in result["tables"].values()), "archive_bytes": archive.stat().st_size,
            "archive_sha256": result["archive_sha256"]}), flush=True)
    finally:
        snapshot_connection.communicate("ROLLBACK;\n\\q\n", timeout=30)


def restore(directory, database, compare_sequences):
    assert re.fullmatch(r"overlay_migrate_20260912_(rehearsal|final|backup_test)", database)
    container = "overlay-postgres"
    expected = json.loads((directory / "manifest.json").read_text())
    archive = directory / "overlay.dump"
    assert hashlib.file_digest(archive.open("rb"), "sha256").hexdigest() == expected["archive_sha256"]
    # createdb fails if the target already exists. No --clean, DROP, or overwrite.
    run(docker(container, "createdb", "-T", "template0", "-O", "postgres", database),
        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    with archive.open("rb") as data, (directory / (database + ".restore.log")).open("x") as log:
        run(docker(container, "pg_restore", "-d", database, "--exit-on-error", "--single-transaction",
            interactive=True), stdin=data, stdout=log, stderr=log)
    verify(directory, database, compare_sequences)
    run(docker(container, "vacuumdb", "-d", database, "--analyze-only"),
        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)


def verify(directory, database, compare_sequences):
    expected = json.loads((directory / "manifest.json").read_text())
    actual = manifest('overlay-postgres', database)
    keys = ["tables", "schema_sha256", "extensions", "invalid_indexes"]
    if compare_sequences:
        keys.append("sequences")
    mismatch = [key for key in keys if actual[key] != expected[key]]
    (directory / (database + ".verification.json")).write_text(json.dumps({
        "ok": not mismatch, "mismatched_sections": mismatch, "actual": actual}, indent=2) + "\n")
    assert not mismatch, "Restore mismatch in: " + ",".join(mismatch)
    print(json.dumps({"restore": "verified", "database": database,
        "tables": len(actual["tables"]), "all_table_row_counts_and_sha256_match": True,
        "schema_matches": True, "sequences_checked": compare_sequences,
        "rows": sum(t["rows"] for t in actual["tables"].values())}), flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("capture", "restore", "verify"))
    parser.add_argument("directory", type=Path)
    parser.add_argument("--database")
    parser.add_argument("--compare-sequences", action="store_true")
    args = parser.parse_args()
    assert os.geteuid() == 0, "Run as root for protected backup files"
    assert re.fullmatch(r"/(var/backups|srv/overlay-db/backups)/overlay-gcp-20260912-(rehearsal|final)", str(args.directory))
    os.umask(0o077)
    args.directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    started = time.monotonic()
    if args.action == "capture":
        capture(args.directory)
    elif args.action == 'restore':
        restore(args.directory, args.database, args.compare_sequences)
    else:
        assert re.fullmatch(r'overlay_migrate_20260912_(rehearsal|final|backup_test)', args.database)
        verify(args.directory, args.database, args.compare_sequences)
    print(json.dumps({"elapsed_seconds": round(time.monotonic() - started, 1)}), flush=True)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        raise SystemExit(f"Operation failed (exit {error.returncode}); inspect protected logs. No automatic cutover.")
